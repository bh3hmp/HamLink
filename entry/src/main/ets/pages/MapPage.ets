import { Theme } from '../common/Theme';
/**
 * 地图通联页（薄壳）
 * 绘制逻辑全部在 components/WorldMapCanvas（components/WorldMap.ets）
 * 本页只保留交互：图层开关 / 卫星选择 / 频段图例 / 点击详情 / 刷新
 */
import { common } from '@kit.AbilityKit';
import { QsoFull } from '../common/QsoAnalyzer';
import { LocationService } from '../common/LocationService';
import { DbService } from '../common/DbService';
import { DxClusterService, DxSpot } from '../common/DxClusterService';
import { SatelliteService } from '../common/SatelliteService';
import { WorldMapCanvas, MapPoint, BAND_COLORS } from '../components/WorldMap';
import { TileMapCanvas } from '../components/TileMap';
import { preferences } from '@kit.ArkData';
import { I18n } from '../common/I18n';

/** 卫星下拉选项（与 SatelliteService 列表顺序一致） */
const SAT_NAMES: string[] = SatelliteService.getSatellites().map((s): string => s.name);

@Component
export struct MapPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State qsos: QsoFull[] = [];
  @State dxSpots: DxSpot[] = [];
  @State homeLat: number = 39.9042;
  @State homeLon: number = 116.4074;
  @State homeGrid: string = '';
  @State selectedPoint: MapPoint | null = null;
  @State loading: boolean = true;

  // 图层开关
  @State showQso: boolean = true;
  @State showDx: boolean = true;
  @State showSat: boolean = true;
  @State showGrids: boolean = true;
  @State showGreatCircle: boolean = true;
  @State showTerminator: boolean = true;
  @State selectedSat: number = 0;
  @State resetKey: number = 0;
  /** 地图最大高度（随视口高度自适应，保证底部控件避让导航条 ≥ 28vp） */
  @State mapMaxH: number = 420;
  @State mapCustomOn: boolean = false;
  @State tileUrl: string = '';
  @State tileSubs: string = '';
  @State tileAttr: string = '';

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    this.loading = true;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const pref = await preferences.getPreferences(ctx, 'hamlink_settings');
      this.mapCustomOn = (pref.getSync('map_custom_enabled', false) as boolean);
      this.tileUrl = (pref.getSync('map_tile_url', '') as string);
      this.tileSubs = (pref.getSync('map_tile_subs', '') as string);
      this.tileAttr = (pref.getSync('map_tile_attr', '') as string);
      const home = await LocationService.getHomeLatLng(ctx);
      this.homeLat = home.lat;
      this.homeLon = home.lon;
      this.homeGrid = await LocationService.getHomeGrid(ctx);
      this.qsos = await DbService.loadAllQsos(ctx);
    } catch (_e) {
      this.qsos = [];
    }
    this.dxSpots = DxClusterService.getInstance().getSpots();
    this.loading = false;
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Blank()
          Button(I18n.t('map.reset_view'))
            .height(32)
            .margin({ right: 8 })
            .onClick(() => { this.resetKey++; })
          Button(I18n.t('common.refresh'))
            .height(32)
            .onClick(() => { this.init(); })
        }
        .width('100%')

      // 图层切换（窄窗口横向滚动，避免溢出）
      Scroll() {
        Row({ space: 10 }) {
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showQso })
            .selectedColor(Theme.color('accent'))
            .onChange((on: boolean) => { this.showQso = on; })
          Text(I18n.t('map.layer_qso')).fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showDx })
            .selectedColor('#ff6b35')
            .onChange((on: boolean) => { this.showDx = on; })
          Text(I18n.t('map.layer_dx')).fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showSat })
            .selectedColor(Theme.color('success'))
            .onChange((on: boolean) => { this.showSat = on; })
          Text(I18n.t('map.layer_sat')).fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showGrids })
            .selectedColor(Theme.color('success'))
            .onChange((on: boolean) => { this.showGrids = on; })
          Text(I18n.t('call.grid')).fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showGreatCircle })
            .selectedColor(Theme.color('accent'))
            .onChange((on: boolean) => { this.showGreatCircle = on; })
          Text(I18n.t('map.great_circle')).fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showTerminator })
            .selectedColor('#f5c542')
            .onChange((on: boolean) => { this.showTerminator = on; })
          Text(I18n.t('map.terminator')).fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        }
        .constraintSize({ minWidth: '100%' })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      // 卫星选择
      if (this.showSat) {
        Row({ space: 8 }) {
          Text(I18n.t('map.satellite')).fontSize(12).fontColor(Theme.color('text_secondary'))
          Select(SAT_NAMES.map((n: string): SelectOption => {
            return { value: n };
          }))
            .selected(this.selectedSat)
            .value(this.selectedSat >= 0 && this.selectedSat < SAT_NAMES.length ? SAT_NAMES[this.selectedSat] : '')
            .onSelect((idx: number) => { this.selectedSat = idx; })
            .layoutWeight(1)
            .height(32)
        }
        .width('100%')
      }

      if (this.loading) {
        Text(I18n.t('common.loading'))
          .fontSize(14)
          .fontColor(Theme.color('text_secondary'))
          .padding(40)
      } else {
        // 世界通联地图（自定义瓦片开启时使用瓦片底图）
        if (this.mapCustomOn && this.tileUrl !== '') {
          TileMapCanvas({
            tileUrl: this.tileUrl,
            subdomains: this.tileSubs,
            attribution: this.tileAttr,
            qsos: this.qsos,
            showQso: this.showQso,
            homeLat: this.homeLat,
            homeLon: this.homeLon,
            homeGrid: this.homeGrid,
            interactive: true,
            initLat: this.homeLat,
            initLon: this.homeLon,
            initZoom: 6
          })
            .width('100%')
            .constraintSize({ maxWidth: 900, maxHeight: this.mapMaxH })
            .alignSelf(ItemAlign.Center)
            .borderRadius(12)
            .clip(true)
        } else {
          WorldMapCanvas({
            qsos: this.qsos,
            dxSpots: this.dxSpots,
            showQso: this.showQso,
            showDx: this.showDx,
            showSat: this.showSat,
            showGridLabels: true,
            showWorkedGrids: this.showGrids,
            showLegend: true,
            showGreatCircle: this.showGreatCircle,
            showTerminator: this.showTerminator,
            selLat: this.selectedPoint === null ? 999 : this.selectedPoint.lat,
            selLon: this.selectedPoint === null ? 999 : this.selectedPoint.lon,
            resetKey: this.resetKey,
            selectedSat: this.selectedSat,
            homeLat: this.homeLat,
            homeLon: this.homeLon,
            homeGrid: this.homeGrid,
            onPointTap: (p: MapPoint | null) => {
              this.selectedPoint = p;
            }
          })
            .width('100%')
            .constraintSize({ maxWidth: 900, maxHeight: this.mapMaxH })
            .alignSelf(ItemAlign.Center)
            .borderRadius(12)
            .clip(true)
        }

        Text(I18n.t('map.gesture_hint'))
          .fontSize(10)
          .fontColor(Theme.color('text_tertiary'))
          .width('100%')
          .textAlign(TextAlign.Center)

        Text(this.mapCustomOn && this.tileAttr !== '' ? '© ' + this.tileAttr : I18n.t('map.attribution'))
          .fontSize(10)
          .fontColor(Theme.color('text_tertiary'))
          .width('100%')
          .textAlign(TextAlign.Center)

        // 频段图例
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(Object.keys(BAND_COLORS).slice(0, 8), (band: string) => {
            Row({ space: 4 }) {
              Circle({ width: 8, height: 8 })
                .fill(BAND_COLORS[band])
              Text(band).fontSize(10).fontColor(Theme.color('text_secondary'))
            }
            .margin({ right: 8, bottom: 4 })
          }, (band: string) => band)
        }
        .width('100%')

        // 选中点详情
        if (this.selectedPoint !== null) {
          Column({ space: 4 }) {
            Row({ space: 8 }) {
              Circle({ width: 10, height: 10 }).fill(this.selectedPoint.color)
              Text(this.selectedPoint.label)
                .fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.selectedPoint.color)
            }
            Text(this.selectedPoint.detail).fontSize(12).fontColor(Theme.color('text_primary'))
            Text(I18n.t('clock.coords') + ': ' + this.selectedPoint.lat.toFixed(2) + '°, ' + this.selectedPoint.lon.toFixed(2) + '°')
              .fontSize(11).fontColor(Theme.color('text_secondary'))
          }
          .width('100%')
          .padding(12)
          .backgroundColor(Theme.color('card_bg'))
          .borderRadius(10)
          .alignItems(HorizontalAlign.Start)
        }
      }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 32 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.TopStart)
    .edgeEffect(EdgeEffect.Spring)
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const vh = newArea.height;
      if (typeof vh === 'number' && vh > 0) {
        // 视口高度 - 顶部控件区(≈146vp) - 最小避让(44vp)，保证 Canvas 底边距导航条 ≥ 28vp
        // 底部提示/图例允许落入折叠线下方，由 Scroll 承载
        this.mapMaxH = Math.max(120, vh - 190);
      }
    })
  }
}


@Builder
export function MapBuilder() {
  NavDestination() {
    MapPage()
  }
  .title(I18n.t('title.map'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
