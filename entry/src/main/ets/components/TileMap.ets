import { Theme } from '../common/Theme';
import { QsoFull } from '../common/QsoAnalyzer';
import { gridToLatLng } from '../common/GridLocator';
import { BAND_COLORS } from './WorldMap';

/**
 * 通用 XYZ 栅格瓦片地图（Web Mercator，声明式渲染）
 * - 瓦片 URL 模板支持 {s}/{x}/{y}/{z}，{s} 从 subdomains 中轮询
 * - 瓦片与标记统一使用 vp 坐标（Stack.position），保证点位与底图严格对齐
 * - 支持拖动平移、双指缩放；可叠加 QSO 点位与本台位置
 * - 仅用于“自定义瓦片源”场景（需用户自行确认瓦片服务授权）
 */

const TILE: number = 256;
const MIN_Z: number = 3;
const MAX_Z: number = 18;

interface TileItem {
  key: string;
  url: string;
  x: number;
  y: number;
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
  private startLat: number = 0;
  private startLon: number = 0;
  private pinchStartZ: number = 5;

  aboutToAppear(): void {
    this.z = Math.max(MIN_Z, Math.min(MAX_Z, Math.round(this.initZoom)));
    this.centerLat = this.initLat;
    this.centerLon = this.initLon;
    this.pinchStartZ = this.z;
  }

  onDataChanged(): void {
    this.ver++;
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

  /** 当前视野内瓦片（vp 坐标） */
  private tiles(): TileItem[] {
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
    const tx0 = Math.floor(left / TILE);
    const ty0 = Math.floor(top / TILE);
    const tx1 = Math.floor((left + this.vw) / TILE);
    const ty1 = Math.floor((top + this.vh) / TILE);
    for (let tx = tx0; tx <= tx1; tx++) {
      for (let ty = ty0; ty <= ty1; ty++) {
        if (ty < 0 || ty >= maxIdx) {
          continue;
        }
        const wx = ((tx % maxIdx) + maxIdx) % maxIdx;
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

  /** 标记（QSO 点位 + 本台位置，vp 坐标） */
  private markers(): MarkerItem[] {
    const out: MarkerItem[] = [];
    if (this.vw <= 0 || this.vh <= 0) {
      return out;
    }
    const size = this.worldSize(this.z);
    const cx = this.lonToX(this.centerLon, size);
    const cy = this.latToY(this.centerLat, size);
    if (this.homeLat !== 0 || this.homeLon !== 0) {
      out.push({
        key: 'home',
        x: this.vw / 2 + (this.lonToX(this.homeLon, size) - cx) - 4,
        y: this.vh / 2 + (this.latToY(this.homeLat, size) - cy) - 4,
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
        const px = this.vw / 2 + (this.lonToX(lon, size) - cx);
        const py = this.vh / 2 + (this.latToY(lat, size) - cy);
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

      // 瓦片
      ForEach(this.tiles(), (t: TileItem) => {
        Image(t.url)
          .width(TILE)
          .height(TILE)
          .objectFit(ImageFit.Fill)
          .position({ x: t.x, y: t.y })
      }, (t: TileItem) => t.key)

      // 标记
      ForEach(this.markers(), (m: MarkerItem) => {
        Circle({ width: m.size, height: m.size })
          .fill(m.color)
          .position({ x: m.x, y: m.y })
      }, (m: MarkerItem) => m.key)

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
        this.ver++;
      }
    })
    .gesture(
      GestureGroup(GestureMode.Parallel,
        PanGesture({ fingers: 1 })
          .onActionStart(() => {
            this.startLat = this.centerLat;
            this.startLon = this.centerLon;
          })
          .onActionUpdate((e: GestureEvent) => {
            if (!this.interactive) {
              return;
            }
            this.applyPan(e.offsetX, e.offsetY);
          }),
        PinchGesture({ fingers: 2 })
          .onActionStart(() => {
            this.pinchStartZ = this.z;
          })
          .onActionUpdate((e: GestureEvent) => {
            if (!this.interactive) {
              return;
            }
            const target = Math.round(this.pinchStartZ + Math.log(e.scale) / Math.log(2));
            const nz = Math.max(MIN_Z, Math.min(MAX_Z, target));
            if (nz !== this.z) {
              this.z = nz;
            }
          })
      )
    )
  }
}
