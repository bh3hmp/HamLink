import { Theme } from '../common/Theme';
import { QsoFull } from '../common/QsoAnalyzer';
import { gridToLatLng } from '../common/GridLocator';
import { BAND_COLORS } from './WorldMap';
import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * 通用 XYZ 栅格瓦片地图（Web Mercator，声明式渲染）
 * - 瓦片 URL 模板支持 {s}/{x}/{y}/{z}，{s} 从 subdomains 中轮询
 * - 内存 PixelMap 缓存（LRU 上限）+ 磁盘缓存（cacheDir/tiles），视野外预取 1 圈
 * - 瓦片与标记统一使用 vp 坐标（Stack.position），保证点位与底图严格对齐
 * - 拖动平移节流渲染，避免手势高频重排
 * - 仅用于“自定义瓦片源”场景（需用户自行确认瓦片服务授权）
 */

const TILE: number = 256;
const MIN_Z: number = 3;
const MAX_Z: number = 18;
const MEM_CAP: number = 256;
const PAN_THROTTLE_MS: number = 70;
const CONCURRENCY: number = 12;

interface TileItem {
  key: string;
  url: string;
  x: number;
  y: number;
}

interface PathItem {
  key: string;
  x: number;
  y: number;
  w: number;
  h: number;
  points: number[][];
  color: string;
}
interface MarkerItem {
  key: string;
  x: number;
  y: number;
  color: string;
  size: number;
}

@Component
export struct TileMapCanvas {
  @StorageProp('theme_ver') themeVer: number = 0;
  @Prop tileUrl: string = '';
  @Prop subdomains: string = '';
  @Prop attribution: string = '';
  @Prop @Watch('onDataChanged') qsos: QsoFull[] = [];
  @Prop showQso: boolean = true;
  @Prop homeLat: number = 0;
  @Prop homeLon: number = 0;
  @Prop homeGrid: string = '';
  @Prop interactive: boolean = true;
  @Prop initLat: number = 39.9042;
  @Prop initLon: number = 116.4074;
  @Prop initZoom: number = 5;

  @State private z: number = 5;
  @State private centerLat: number = 39.9042;
  @State private centerLon: number = 116.4074;
  @State private vw: number = 0;
  @State private vh: number = 0;
  @State private ver: number = 0;
  @State private panX: number = 0;
  @State private panY: number = 0;
  @State private scaleF: number = 1;
  private startLat: number = 0;
  private startLon: number = 0;
  private pinchStartZ: number = 5;
  private lastPanTs: number = 0;
  private lastDX: number = 0;
  private lastDY: number = 0;
  private pmCache: Map<string, image.PixelMap> = new Map();
  private pending: Set<string> = new Set();
  private appCtx: common.UIAbilityContext | null = null;
  private cachedTiles: TileItem[] = [];
  private cachedMarkers: MarkerItem[] = [];
  private cachedLines: PathItem[] = [];
  private cacheKey: string = '';

  aboutToAppear(): void {
    this.z = Math.max(MIN_Z, Math.min(MAX_Z, Math.round(this.initZoom)));
    this.centerLat = this.initLat;
    this.centerLon = this.initLon;
    this.pinchStartZ = this.z;
    try {
      this.appCtx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_e) {
      this.appCtx = null;
    }
  }

  onDataChanged(): void {
    this.ver++;
  }

  /** WGS-84 → GCJ-02（国内瓦片底图为火星坐标，避免标记整体偏移） */
  private wgs2gcj(lat: number, lon: number): number[] {
    const a = 6378245.0;
    const ee = 0.00669342162296594323;
    let dLat = this.transformLat(lon - 105.0, lat - 35.0);
    let dLon = this.transformLon(lon - 105.0, lat - 35.0);
    const radLat = lat / 180.0 * Math.PI;
    let magic = Math.sin(radLat);
    magic = 1 - ee * magic * magic;
    const sqrtMagic = Math.sqrt(magic);
    dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * Math.PI);
    dLon = (dLon * 180.0) / (a / sqrtMagic * Math.cos(radLat) * Math.PI);
    return [lat + dLat, lon + dLon];
  }

  private transformLat(x: number, y: number): number {
    let ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * Math.sqrt(Math.abs(x));
    ret += (20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0;
    ret += (20.0 * Math.sin(y * Math.PI) + 40.0 * Math.sin(y / 3.0 * Math.PI)) * 2.0 / 3.0;
    ret += (160.0 * Math.sin(y / 12.0 * Math.PI) + 320 * Math.sin(y * Math.PI / 30.0)) * 2.0 / 3.0;
    return ret;
  }

  private transformLon(x: number, y: number): number {
    let ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * Math.sqrt(Math.abs(x));
    ret += (20.0 * Math.sin(6.0 * x * Math.PI) + 20.0 * Math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0;
    ret += (20.0 * Math.sin(x * Math.PI) + 40.0 * Math.sin(x / 3.0 * Math.PI)) * 2.0 / 3.0;
    ret += (150.0 * Math.sin(x / 12.0 * Math.PI) + 300.0 * Math.sin(x / 30.0 * Math.PI)) * 2.0 / 3.0;
    return ret;
  }

  private worldSize(z: number): number {
    return TILE * Math.pow(2, z);
  }

  private lonToX(lon: number, size: number): number {
    return (lon + 180) / 360 * size;
  }

  private latToY(lat: number, size: number): number {
    const r = lat * Math.PI / 180;
    return (1 - Math.log(Math.tan(r) + 1 / Math.cos(r)) / Math.PI) / 2 * size;
  }

  private xToLon(x: number, size: number): number {
    return x / size * 360 - 180;
  }

  private yToLat(y: number, size: number): number {
    const n = Math.PI - 2 * Math.PI * y / size;
    return 180 / Math.PI * Math.atan(0.5 * (Math.exp(n) - Math.exp(-n)));
  }

  private buildTileUrl(z: number, x: number, y: number): string {
    let url = this.tileUrl;
    if (this.subdomains !== '') {
      const idx = (x + y) % this.subdomains.length;
      url = url.replace('{s}', this.subdomains.charAt(idx));
    } else {
      url = url.replace('{s}', '');
    }
    url = url.replace('{x}', x.toString());
    url = url.replace('{y}', y.toString());
    url = url.replace('{z}', z.toString());
    return url;
  }

  private tileCachePath(z: number, x: number, y: number): string {
    if (this.appCtx === null) {
      return '';
    }
    return this.appCtx.cacheDir + '/tiles/' + z.toString() + '/' + x.toString() + '_' + y.toString() + '.png';
  }

  private cachePut(key: string, pm: image.PixelMap): void {
    this.pmCache.set(key, pm);
    if (this.pmCache.size > MEM_CAP) {
      const oldest = this.pmCache.keys().next();
      if (!oldest.done) {
        this.pmCache.delete(oldest.value);
      }
    }
  }

  /** 磁盘优先、网络兜底加载瓦片 */
  private async loadTile(z: number, x: number, y: number): Promise<image.PixelMap | null> {
    const path = this.tileCachePath(z, x, y);
    if (path !== '') {
      try {
        if (fs.accessSync(path)) {
          const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
          const stat = fs.statSync(path);
          if (stat.size > 0) {
            const buf = new ArrayBuffer(stat.size);
            fs.readSync(file.fd, buf);
            fs.closeSync(file);
            const src = image.createImageSource(buf);
            const pm = await src.createPixelMap();
            src.release();
            return pm;
          }
          fs.closeSync(file);
        }
      } catch (_e) {
        // 缓存损坏则走网络
      }
    }
    const url = this.buildTileUrl(z, x, y);
    const client = http.createHttp();
    try {
      const resp = await client.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 12000,
        readTimeout: 15000
      });
      client.destroy();
      if (resp.responseCode >= 400 || !(resp.result instanceof ArrayBuffer)) {
        hilog.warn(0x0000, 'HamLink', '[Tile] code=%{public}d url=%{public}s', resp.responseCode, url);
        return null;
      }
      const buf = resp.result as ArrayBuffer;
      if (path !== '' && buf.byteLength > 0) {
        try {
          const dir = path.substring(0, path.lastIndexOf('/'));
          if (!fs.accessSync(dir)) {
            fs.mkdirSync(dir, true);
          }
          const f = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
          fs.writeSync(f.fd, buf);
          fs.closeSync(f);
        } catch (_e) {
          // 落盘失败不影响显示
        }
      }
      const src = image.createImageSource(buf);
      const pm = await src.createPixelMap();
      src.release();
      hilog.info(0x0000, 'HamLink', '[Tile] ok z=%{public}d x=%{public}d y=%{public}d', z, x, y);
      return pm;
    } catch (e) {
      client.destroy();
      return null;
    }
  }

  private requestTile(z: number, x: number, y: number): void {
    const key = z.toString() + '_' + x.toString() + '_' + y.toString();
    if (this.pmCache.has(key) || this.pending.has(key) || this.pending.size >= CONCURRENCY) {
      return;
    }
    this.pending.add(key);
    this.loadTile(z, x, y).then((pm: image.PixelMap | null) => {
      this.pending.delete(key);
      if (pm !== null) {
        this.cachePut(key, pm);
        this.ver++;
      }
    }).catch((_e: Error) => {
      this.pending.delete(key);
    });
  }

  /** build 用：返回（必要时重建）瓦片列表 */
  private viewTiles(): TileItem[] {
    this.ensureCaches();
    return this.cachedTiles;
  }

  /** build 用：返回（必要时重建）连线列表 */
  private viewLines(): PathItem[] {
    this.ensureCaches();
    return this.cachedLines;
  }

  /** build 用：返回（必要时重建）标记列表 */
  private viewMarkers(): MarkerItem[] {
    this.ensureCaches();
    return this.cachedMarkers;
  }

  /** 视图缓存：中心/缩放/尺寸不变时避免每帧重建瓦片与标记列表 */
  private ensureCaches(): void {
    const key = this.z.toString() + '|' + this.centerLat.toFixed(6) + '|' + this.centerLon.toFixed(6) +
      '|' + this.vw.toString() + '|' + this.vh.toString() +
      '|' + this.ver.toString() + '|' + this.qsos.length.toString() +
      '|' + this.homeLat.toFixed(6) + '|' + this.homeLon.toFixed(6) +
      '|' + (this.showQso ? '1' : '0');
    if (key === this.cacheKey) {
      return;
    }
    this.cacheKey = key;
    this.cachedTiles = this.computeTiles();
    this.cachedMarkers = this.computeMarkers();
    this.cachedLines = this.computePaths();
  }

  /** 当前视野瓦片（含 2 圈余量，拖动/缩放时覆盖边缘；同时请求加载） */
  private computeTiles(): TileItem[] {
    const out: TileItem[] = [];
    if (this.vw <= 0 || this.vh <= 0 || this.tileUrl === '') {
      return out;
    }
    const size = this.worldSize(this.z);
    const cx = this.lonToX(this.centerLon, size);
    const cy = this.latToY(this.centerLat, size);
    const left = cx - this.vw / 2;
    const top = cy - this.vh / 2;
    const maxIdx = Math.pow(2, this.z);
    const tx0 = Math.floor(left / TILE) - 2;
    const ty0 = Math.floor(top / TILE) - 2;
    const tx1 = Math.floor((left + this.vw) / TILE) + 2;
    const ty1 = Math.floor((top + this.vh) / TILE) + 2;
    for (let tx = tx0; tx <= tx1; tx++) {
      for (let ty = ty0; ty <= ty1; ty++) {
        if (ty < 0 || ty >= maxIdx) {
          continue;
        }
        const wx = ((tx % maxIdx) + maxIdx) % maxIdx;
        this.requestTile(this.z, wx, ty);
        out.push({
          key: this.z.toString() + '_' + wx.toString() + '_' + ty.toString(),
          url: this.buildTileUrl(this.z, wx, ty),
          x: tx * TILE - left,
          y: ty * TILE - top
        });
      }
    }
    return out;
  }
  /** 大圆航线采样：返回 WGS-84 中间点列表（含两端） */
  private greatCircle(lat1: number, lon1: number, lat2: number, lon2: number, n: number): number[][] {
    const r = Math.PI / 180;
    const a1 = lat1 * r;
    const o1 = lon1 * r;
    const a2 = lat2 * r;
    const o2 = lon2 * r;
    const x1 = Math.cos(a1) * Math.cos(o1);
    const y1 = Math.cos(a1) * Math.sin(o1);
    const z1 = Math.sin(a1);
    const x2 = Math.cos(a2) * Math.cos(o2);
    const y2 = Math.cos(a2) * Math.sin(o2);
    const z2 = Math.sin(a2);
    let dot = x1 * x2 + y1 * y2 + z1 * z2;
    dot = Math.max(-1, Math.min(1, dot));
    const d = Math.acos(dot);
    const out: number[][] = [];
    if (d < 0.0001) {
      out.push([lat1, lon1]);
      out.push([lat2, lon2]);
      return out;
    }
    const sinD = Math.sin(d);
    for (let i = 0; i <= n; i++) {
      const f = i / n;
      const A = Math.sin((1 - f) * d) / sinD;
      const B = Math.sin(f * d) / sinD;
      const px = A * x1 + B * x2;
      const py = A * y1 + B * y2;
      const pz = A * z1 + B * z2;
      const lat = Math.atan2(pz, Math.sqrt(px * px + py * py)) / r;
      const lon = Math.atan2(py, px) / r;
      out.push([lat, lon]);
    }
    return out;
  }

  /** QSO 大圆航线（本台 → 各 QSO，按波段配色） */
  private computePaths(): PathItem[] {
    const out: PathItem[] = [];
    if (this.vw <= 0 || this.vh <= 0 || !this.showQso) {
      return out;
    }
    if (this.homeLat === 0 && this.homeLon === 0) {
      return out;
    }
    const size = this.worldSize(this.z);
    const cx = this.lonToX(this.centerLon, size);
    const cy = this.latToY(this.centerLat, size);
    for (let i = 0; i < this.qsos.length; i++) {
      const q = this.qsos[i];
      let lat = q.lat;
      let lon = q.lon;
      if (lat === 0 && lon === 0 && q.grid !== '' && q.grid.length >= 4) {
        const ll = gridToLatLng(q.grid);
        lat = ll.lat;
        lon = ll.lon;
      }
      if (lat === 0 && lon === 0) {
        continue;
      }
      // 大圆采样（WGS-84），再逐点 GCJ-02 对齐底图
      const samples = this.greatCircle(this.homeLat, this.homeLon, lat, lon, 16);
      let minX = Number.MAX_VALUE;
      let minY = Number.MAX_VALUE;
      let maxX = -Number.MAX_VALUE;
      let maxY = -Number.MAX_VALUE;
      let prevLon = 0;
      let crossDateLine = false;
      const pts: number[][] = [];
      for (let k = 0; k < samples.length; k++) {
        const s = samples[k];
        if (k > 0 && Math.abs(s[1] - prevLon) > 180) {
          crossDateLine = true;
          break;
        }
        prevLon = s[1];
        const g = this.wgs2gcj(s[0], s[1]);
        const px = this.vw / 2 + (this.lonToX(g[1], size) - cx);
        const py = this.vh / 2 + (this.latToY(g[0], size) - cy);
        pts.push([px, py]);
        if (px < minX) minX = px;
        if (px > maxX) maxX = px;
        if (py < minY) minY = py;
        if (py > maxY) maxY = py;
      }
      if (crossDateLine || pts.length < 2) {
        continue;
      }
      if (maxX < -50 || minX > this.vw + 50 || maxY < -50 || minY > this.vh + 50) {
        continue;
      }
      const rel: number[][] = [];
      for (const pr of pts) {
        rel.push([pr[0] - minX, pr[1] - minY]);
      }
      const bc = BAND_COLORS[q.band];
      out.push({
        key: 'l' + i.toString(),
        x: minX,
        y: minY,
        w: Math.max(1, maxX - minX),
        h: Math.max(1, maxY - minY),
        points: rel,
        color: bc !== undefined ? bc : '#8b949e'
      });
    }
    return out;
  }
  /** 标记（QSO 点位 + 本台位置，vp 坐标，GCJ-02） */
  private computeMarkers(): MarkerItem[] {
    const out: MarkerItem[] = [];
    if (this.vw <= 0 || this.vh <= 0) {
      return out;
    }
    const size = this.worldSize(this.z);
    const cx = this.lonToX(this.centerLon, size);
    const cy = this.latToY(this.centerLat, size);
    if (this.homeLat !== 0 || this.homeLon !== 0) {
      const hg = this.wgs2gcj(this.homeLat, this.homeLon);
      out.push({
        key: 'home',
        x: this.vw / 2 + (this.lonToX(hg[1], size) - cx) - 4,
        y: this.vh / 2 + (this.latToY(hg[0], size) - cy) - 4,
        color: '#22c55e',
        size: 8
      });
    }
    if (this.showQso) {
      for (let i = 0; i < this.qsos.length; i++) {
        const q = this.qsos[i];
        let lat = q.lat;
        let lon = q.lon;
        if (lat === 0 && lon === 0 && q.grid !== '' && q.grid.length >= 4) {
          const ll = gridToLatLng(q.grid);
          lat = ll.lat;
          lon = ll.lon;
        }
        if (lat === 0 && lon === 0) {
          continue;
        }
        const g = this.wgs2gcj(lat, lon);
        const px = this.vw / 2 + (this.lonToX(g[1], size) - cx);
        const py = this.vh / 2 + (this.latToY(g[0], size) - cy);
        if (px < -10 || px > this.vw + 10 || py < -10 || py > this.vh + 10) {
          continue;
        }
        const bc = BAND_COLORS[q.band];
        out.push({
          key: 'q' + i.toString(),
          x: px - 3,
          y: py - 3,
          color: bc !== undefined ? bc : '#8b949e',
          size: 6
        });
      }
    }
    return out;
  }

  private applyPan(dx: number, dy: number): void {
    const size = this.worldSize(this.z);
    let cx = this.lonToX(this.startLon, size) - dx;
    let cy = this.latToY(this.startLat, size) - dy;
    cx = ((cx % size) + size) % size;
    cy = Math.max(0, Math.min(size, cy));
    this.centerLon = this.xToLon(cx, size);
    this.centerLat = this.yToLat(Math.max(1, Math.min(size - 1, cy)), size);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 背景
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Theme.color('fill_bg'))

      // 瓦片 + 标记层（拖动时整层 translate，不触发布局重排）
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.viewTiles(), (t: TileItem) => {
          if (this.ver >= 0 && this.pmCache.has(t.key)) {
            Image(this.pmCache.get(t.key))
              .width(TILE)
              .height(TILE)
              .objectFit(ImageFit.Fill)
              .position({ x: t.x, y: t.y })
          } else {
            Column()
              .width(TILE)
              .height(TILE)
              .backgroundColor(Theme.color('card_bg'))
              .position({ x: t.x, y: t.y })
          }
        }, (t: TileItem) => t.key)

        ForEach(this.viewLines(), (ln: PathItem) => {
          Polyline({ width: ln.w, height: ln.h })
            .points(ln.points)
            .stroke(ln.color)
            .strokeWidth(1)
            .fillOpacity(0)
            .opacity(0.35)
            .position({ x: ln.x, y: ln.y })
        }, (ln: PathItem) => ln.key)

        ForEach(this.viewMarkers(), (m: MarkerItem) => {
          Circle({ width: m.size, height: m.size })
            .fill(m.color)
            .position({ x: m.x, y: m.y })
        }, (m: MarkerItem) => m.key)
      }
      .width('100%')
      .height('100%')
      .translate({ x: this.panX, y: this.panY })
      .scale({ x: this.scaleF, y: this.scaleF, centerX: this.vw / 2, centerY: this.vh / 2 })

      // 版权
      if (this.attribution !== '') {
        Text('© ' + this.attribution)
          .fontSize(9)
          .fontColor('#ffffff')
          .backgroundColor('#99000000')
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
          .position({ x: 0, y: 0 })
          .offset({
            x: Math.max(0, this.vw - 90),
            y: Math.max(0, this.vh - 24)
          })
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .onAreaChange((_old, newArea) => {
      const w = newArea.width;
      const h = newArea.height;
      if (typeof w === 'number' && typeof h === 'number') {
        this.vw = w;
        this.vh = h;
        hilog.info(0x0000, 'HamLink', '[Tile] area=%{public}dx%{public}d z=%{public}d', Math.round(w), Math.round(h), this.z);
        this.ver++;
      }
    })
    .priorityGesture(
      GestureGroup(GestureMode.Parallel,
        PanGesture({ fingers: 1 })
          .onActionStart(() => {
            this.startLat = this.centerLat;
            this.startLon = this.centerLon;
            this.panX = 0;
            this.panY = 0;
          })
          .onActionUpdate((e: GestureEvent) => {
            if (!this.interactive) {
              return;
            }
            // 仅位移渲染层，60fps 平滑；松手后再提交中心
            this.lastDX = e.offsetX;
            this.lastDY = e.offsetY;
            this.panX = e.offsetX;
            this.panY = e.offsetY;
          })
          .onActionEnd((_e: GestureEvent) => {
            if (!this.interactive) {
              return;
            }
            this.applyPan(this.lastDX, this.lastDY);
            this.cacheKey = '';
            this.panX = 0;
            this.panY = 0;
            this.lastDX = 0;
            this.lastDY = 0;
            this.ver++;
            hilog.info(0x0000, 'HamLink', '[Tile] panCommit lat=%{public}s lon=%{public}s',
              this.centerLat.toFixed(4), this.centerLon.toFixed(4));
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.pinchStartZ = this.z;
          })
          .onActionUpdate((e: GestureEvent) => {
            if (!this.interactive) {
              return;
            }
            // 缩放期间仅对图层做等比缩放（不换层级、不重建瓦片），保持跟手
            let s = e.scale;
            s = Math.max(0.4, Math.min(2.6, s));
            this.scaleF = s;
          })
          .onActionEnd((_e: GestureEvent) => {
            if (!this.interactive) {
              return;
            }
            const target = Math.round(this.pinchStartZ + Math.log(this.scaleF) / Math.log(2));
            const nz = Math.max(MIN_Z, Math.min(MAX_Z, target));
            this.scaleF = 1;
            if (nz !== this.z) {
              this.z = nz;
              this.cacheKey = '';
            }
            this.ver++;
          })
      )
    )
  }
}
