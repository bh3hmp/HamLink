import { Theme } from '../common/Theme';
/**
 * HamLink 首页仪表盘（v0.7）
 * Hero（含 UTC）→ 通联地图卡（wavelog 风格，WorldMapCanvas）→ 分组功能磁贴
 * 通过 Navigation 路由表（router_map.json）按名称推入各功能页
 */
import { common, bundleManager } from '@kit.AbilityKit';
import { UtcClock } from '../common/UtcClock';
import { QsoFull } from '../common/QsoAnalyzer';
import { LocationService } from '../common/LocationService';
import { DbService } from '../common/DbService';
import { latLngToGrid } from '../common/GridLocator';
import { SpaceWeatherService } from '../common/SpaceWeatherService';
import { SolarData } from '../common/SpaceWeatherService';
import { WorldMapCanvas } from '../components/WorldMap';
import { TileMapCanvas } from '../components/TileMap';
import { preferences } from '@kit.ArkData';
import { I18n } from '../common/I18n';
import { lookupDxcc, countryColorFor } from '../common/DxccDatabase';
import { FeatureItem, buildQuickItems } from '../common/FeatureCatalog';

@Component
export struct HomePage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @Consume('index') stack: NavPathStack;
  @State qsos: QsoFull[] = [];
  @State homeLat: number = 0;
  @State homeLon: number = 0;
  @State homeGrid: string = '';
  @State gridCount: number = 0;
  /** DXCC 实体数（非空去重） */
  @State dxccCount: number = 0;
  /** 首页最近通联（最多 5 条） */
  @State recentQsos: QsoFull[] = [];
  /** 传播条件（SFI/K/A） */
  @State solar: SolarData = new SolarData();
  @State quickItems: FeatureItem[] = [];
  /** 应用版本号（bundleManager 动态读取，避免硬编码漏更） */
  @State appVersion: string = '';
  @State mapCustomOn: boolean = false;
  @State tileUrl: string = '';
  @State tileSubs: string = '';
  @State tileAttr: string = '';
  /** 跟随 AppStorage('app_lang')，语言切换时重建分组标签 */
  @StorageProp('app_lang') @Watch('onLangChanged') appLang: string = 'zh';

  /** 首页快捷入口（完整功能见底部标签） */
  private buildQuick(): void {
    this.quickItems = buildQuickItems();
  }

  private onLangChanged(): void {
    this.buildQuick();
  }

  aboutToAppear(): void {
    this.buildQuick();
    this.appVersion = 'v' + bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;
    this.loadMapData();
    // 传播条件：先读缓存立即显示，再静默刷新
    const ctxSW = this.getUIContext().getHostContext() as common.UIAbilityContext;
    SpaceWeatherService.getCache(ctxSW).then((d: SolarData) => {
      this.solar = d;
    }).catch(() => {
      // 忽略
    });
    // 静默刷新空间天气：缓存供桌面卡片读取，K ≥ 5 地磁暴时本地通知（6 小时节流）
    SpaceWeatherService.refreshSolarData(ctxSW).then(() => {
      SpaceWeatherService.getCache(ctxSW).then((d: SolarData) => {
        this.solar = d;
      }).catch(() => {
        // 忽略
      });
    }).catch(() => {
      // 忽略
    });
  }

  /** K 指数着色 */
  private kColor(): ResourceColor {
    const k = Number(this.solar.k);
    if (Number.isNaN(k)) {
      return Theme.color('text_secondary');
    }
    if (k >= 5) {
      return Theme.color('danger');
    }
    if (k >= 4) {
      return Theme.color('warning');
    }
    return Theme.color('success');
  }

  /** 传播状态一句话评估 */
  private solarMood(): string {
    const k = Number(this.solar.k);
    const sfi = Number(this.solar.sfi);
    if (Number.isNaN(k)) {
      return '--';
    }
    if (k >= 5) {
      return I18n.t('home.mood.disturbed');
    }
    if (!Number.isNaN(sfi) && sfi >= 150) {
      return I18n.t('home.mood.excellent');
    }
    if (!Number.isNaN(sfi) && sfi >= 100) {
      return I18n.t('home.mood.good');
    }
    if (k >= 4) {
      return I18n.t('home.mood.fair');
    }
    return I18n.t('home.mood.weak');
  }

  /** 手动刷新传播数据（网络不可用时提示） */
  private async refreshSolar(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const d = await SpaceWeatherService.fetchAndCache(ctx);
    if (d === null) {
      try {
        this.getUIContext().getPromptAction().showToast({ message: I18n.t('home.refresh_fail') });
      } catch (_e) {
        // 提示失败不影响页面状态
      }
      return;
    }
    this.solar = d;
  }

  /** 呼号 → DXCC 国旗 emoji */
  private flagOf(call: string): string {
    const e = lookupDxcc(call);
    return e !== null ? e.flag : '';
  }

  /** 显示用国家名（记录缺失时按呼号反查） */
  private displayCountry(q: QsoFull): string {
    // 优先用 DXCC 库标准名（统一大小写），库未命中再用记录值
    const e = lookupDxcc(q.callsign);
    if (e !== null) {
      return e.name;
    }
    return q.country;
  }

  private async loadMapData(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const home = await LocationService.getHomeLatLng(ctx);
      this.homeLat = home.lat;
      this.homeLon = home.lon;
      this.homeGrid = await LocationService.getHomeGrid(ctx);
      this.qsos = await DbService.loadAllQsos(ctx);
    } catch (_e) {
      this.qsos = [];
    }
    const grids = new Set<string>();
    for (const q of this.qsos) {
      let g = q.grid;
      if (g.length < 4 && !(q.lat === 0 && q.lon === 0)) {
        g = latLngToGrid(q.lat, q.lon, 4);
      }
      if (g.length >= 4) {
        grids.add(g.toUpperCase().substring(0, 4));
      }
    }
    this.gridCount = grids.size;
    // DXCC 实体去重统计 + 最近通联（已按 id 倒序）
    const dxccSet = new Set<string>();
    for (const q of this.qsos) {
      if (q.dxcc !== '') {
        dxccSet.add(q.dxcc);
      }
    }
    this.dxccCount = dxccSet.size;
    this.recentQsos = this.qsos.slice(0, 5);
  }

  build() {
    Scroll() {
      Column() {
        // 顶部 Hero（自适应：标题优先收缩省略，时钟固定右侧不被挤出）
        Row({ space: 8 }) {
          Row({ space: 8 }) {
            Text(I18n.t('home.app_name'))
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .fontColor(Theme.color('text_primary'))
            Text(this.appVersion)
              .fontSize(11)
              .fontColor(Theme.color('accent'))
              .backgroundColor(Theme.color('accent_soft'))
              .borderRadius(10)
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(0)
          }
          .layoutWeight(1)
          .constraintSize({ minWidth: 0 })

          HomeUtcClock()
        }
        .width('100%')
        .margin({ bottom: 14 })

        // 通联地图卡（wavelog 首页风格）
        Column({ space: 10 }) {
          Row() {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.map'))
                .fontSize(16)
                .fontColor([Theme.color('accent')])
              Text(I18n.t('home.map_card'))
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.color('text_primary'))
            }
            Blank()
            Text(this.qsos.length.toString() + I18n.t('home.qso_unit')
              + this.gridCount.toString() + I18n.t('home.grid_unit'))
              .fontSize(11)
              .fontColor(Theme.color('text_secondary'))
          }
          .width('100%')

          WorldMapCanvas({
            qsos: this.qsos,
            showQso: true,
            showDx: false,
            showSat: false,
            showGridLabels: true,
            showWorkedGrids: true,
            showLegend: false,
            homeLat: this.homeLat,
            homeLon: this.homeLon,
            homeGrid: this.homeGrid,
            interactive: false
          })
            .width('100%')
            .borderRadius(10)

          Text(I18n.t('map.attribution'))
            .fontSize(10)
            .fontColor(Theme.color('text_tertiary'))
            .width('100%')
            .textAlign(TextAlign.Center)

          Text(I18n.t('home.expand_map'))
            .fontSize(12)
            .fontColor(Theme.color('accent'))
            .alignSelf(ItemAlign.End)
            .onClick(() => {
              this.stack.pushPathByName('map', null);
            })
        }
        .width('100%')
        .padding(12)
        .borderRadius(16)
        .backgroundColor(Theme.color('card_bg'))
        .border({ width: 1, color: Theme.color('border') })
        .constraintSize({ maxWidth: 720 })
        .alignSelf(ItemAlign.Center)
        .margin({ bottom: 20 })

        // 快捷入口（完整功能见底部标签）
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.quickItems, (it: FeatureItem) => {
            Column({ space: 6 }) {
              SymbolGlyph(it.icon)
                .fontSize(26)
                .fontColor([Theme.color('accent')])
              Text(it.name)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.color('text_primary'))
              Text(it.desc)
                .fontSize(10)
                .fontColor(Theme.color('text_tertiary'))
            }
            .width('48.5%')
            .padding({ top: 14, bottom: 12, left: 8, right: 8 })
            .borderRadius(14)
            .backgroundColor(Theme.color('card_bg'))
            .border({ width: 1, color: Theme.color('border') })
            .alignItems(HorizontalAlign.Center)
            .margin({ bottom: 10 })
            .stateStyles({ pressed: { .opacity(0.85) .scale({ x: 0.98, y: 0.98 }) } })
            .onClick(() => {
              this.stack.pushPathByName(it.route, null);
            })
          }, (it: FeatureItem) => it.route + '_' + it.name)
        }
        .width('100%')
        .constraintSize({ maxWidth: 720 })
        .alignSelf(ItemAlign.Center)
        .margin({ bottom: 8 })

        // ===== 传播条件（wavelog 风格窗口） =====
        Column({ space: 8 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.sun_max'))
              .fontSize(16)
              .fontColor([Theme.color('warning')])
            Text(I18n.t('home.propagation'))
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.color('text_primary'))
            Blank()
            Text('⟳')
              .fontSize(13)
              .fontColor(Theme.color('text_secondary'))
              .padding({ left: 6, right: 6 })
              .stateStyles({ pressed: { .opacity(0.6) } })
              .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
              .onClick(() => {
                this.refreshSolar();
              })
            Text(I18n.t('home.detail'))
              .fontSize(11)
              .fontColor(Theme.color('accent'))
              .stateStyles({ pressed: { .opacity(0.6) } })
              .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
              .onClick(() => {
                this.stack.pushPathByName('propagation', null);
              })
          }
          .width('100%')

          // 数值直读 @State（不用 @Builder 传参，避免快照不刷新）
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text('SFI')
                .fontSize(10)
                .fontColor(Theme.color('text_tertiary'))
              Text(this.solar.sfi)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.color('accent'))
                .fontFamily('monospace')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column({ space: 2 }) {
              Text(I18n.t('home.k_index'))
                .fontSize(10)
                .fontColor(Theme.color('text_tertiary'))
              Text(this.solar.k)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.kColor())
                .fontFamily('monospace')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column({ space: 2 }) {
              Text(I18n.t('home.a_index'))
                .fontSize(10)
                .fontColor(Theme.color('text_tertiary'))
              Text(this.solar.a)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.color('text_secondary'))
                .fontFamily('monospace')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column({ space: 2 }) {
              Text(I18n.t('home.status'))
                .fontSize(10)
                .fontColor(Theme.color('text_tertiary'))
              Text(this.solarMood())
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.kColor())
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)
          }
          .width('100%')
        }
        .width('100%')
        .padding(12)
        .borderRadius(16)
        .backgroundColor(Theme.color('card_bg'))
        .border({ width: 1, color: Theme.color('border') })
        .constraintSize({ maxWidth: 720 })
        .alignSelf(ItemAlign.Center)
        .margin({ bottom: 14 })

        // ===== 最近通联（wavelog 风格） =====
        Column({ space: 8 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.book'))
              .fontSize(16)
              .fontColor([Theme.color('accent')])
            Text(I18n.t('home.recent'))
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.color('text_primary'))
            Blank()
            Text(this.qsos.length.toString() + I18n.t('home.summary')
              + this.gridCount.toString() + I18n.t('home.summary_grid')
              + this.dxccCount.toString() + I18n.t('home.summary_dxcc'))
              .fontSize(10)
              .fontColor(Theme.color('text_secondary'))
            Text(I18n.t('home.view_all'))
              .fontSize(11)
              .fontColor(Theme.color('accent'))
              .margin({ left: 8 })
              .onClick(() => {
                this.stack.pushPathByName('log', null);
              })
          }
          .width('100%')

          if (this.recentQsos.length === 0) {
            Text(I18n.t('home.no_qso'))
              .fontSize(12)
              .fontColor(Theme.color('text_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 10, bottom: 10 })
          } else {
            ForEach(this.recentQsos, (q: QsoFull) => {
              Row({ space: 8 }) {
                Text(this.flagOf(q.callsign))
                  .fontSize(14)
                Column({ space: 1 }) {
                  Text(q.callsign)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(Theme.color('text_primary'))
                    .fontFamily('monospace')
                  if (this.displayCountry(q) !== '') {
                    Text(this.displayCountry(q))
                      .fontSize(10)
                      .fontColor(countryColorFor(this.displayCountry(q)))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .width(120)
                .alignItems(HorizontalAlign.Start)
                Text(q.band)
                  .fontSize(11)
                  .fontColor(Theme.color('accent'))
                  .width(44)
                Text(q.mode)
                  .fontSize(11)
                  .fontColor(Theme.color('text_secondary'))
                  .width(52)
                Text(q.grid)
                  .fontSize(10)
                  .fontColor(Theme.color('text_tertiary'))
                  .fontFamily('monospace')
                  .layoutWeight(1)
                Text(q.qsoDate)
                  .fontSize(10)
                  .fontColor(Theme.color('text_tertiary'))
                  .fontFamily('monospace')
              }
              .width('100%')
              .padding({ top: 5, bottom: 5 })
              .border({ width: { bottom: 1 }, color: Theme.color('border') })
              .onClick(() => {
                this.stack.pushPathByName('log', null);
              })
            }, (q: QsoFull) => q.id.toString())
          }
        }
        .width('100%')
        .padding(12)
        .borderRadius(16)
        .backgroundColor(Theme.color('card_bg'))
        .border({ width: 1, color: Theme.color('border') })
        .constraintSize({ maxWidth: 720 })
        .alignSelf(ItemAlign.Center)
        .margin({ bottom: 14 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.color('page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.TopStart)
    .onVisibleAreaChange([0.0, 1.0], (visible: boolean, _ratio: number) => {
      // 切回首页标签时刷新统计/最近通联（其他页面新增 QSO 后能立即看到）
      if (visible) {
        this.loadMapData();
      }
    })
  }
}

/** 顶部 UTC 时钟（独立组件：每秒刷新只重建自身两行文本，不牵连首页整页） */
@Component
struct HomeUtcClock {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State utcTime: string = '';
  @State utcDate: string = '';
  private timerId: number = -1;

  aboutToAppear(): void {
    this.updateClock();
    this.timerId = setInterval(() => {
      this.updateClock();
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private updateClock(): void {
    const now = new Date();
    this.utcTime = UtcClock.formatUtc(now);
    this.utcDate = UtcClock.formatUtcDate(now);
  }

  build() {
    Column({ space: 2 }) {
      Text('UTC ' + this.utcDate)
        .fontSize(10)
        .fontColor(Theme.color('text_tertiary'))
        .fontFamily('monospace')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.utcTime)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.color('text_primary'))
        .fontFamily('monospace')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.End)
    .flexShrink(0)
  }
}
