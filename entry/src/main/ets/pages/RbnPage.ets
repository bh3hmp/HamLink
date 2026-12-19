import { Theme } from '../common/Theme';
/**
 * RBN 信号监测页（v0.7.3 新增）
 * 实时接收 Reverse Beacon Network 的 CW/RTTY Skimmer spot
 * 查看自己的信号被哪些侦听台抄收：数量、SNR、发报速度
 * 支持频段筛选、只看自己呼号
 */
import { RbnService, RbnSpot, RbnServer } from '../common/RbnService';
import { LocationService } from '../common/LocationService';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

const BANDS: string[] = ['ALL', '160m', '80m', '40m', '30m', '20m', '17m', '15m', '12m', '10m', '6m'];

@Component
export struct RbnPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State modeIdx: number = 0;
  @State callsign: string = '';
  @State connected: boolean = false;
  @State statusMsg: string = I18n.t('rbn.disconnected');
  @State spots: RbnSpot[] = [];
  @State filterBand: string = 'ALL';
  @State onlyMine: boolean = false;
  @State mineCount: number = 0;
  @State mineAvgSnr: number = 0;
  @State mineBestSnr: number = 0;
  private svc: RbnService = RbnService.getInstance();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeCallsign(ctx).then((cs: string) => {
      if (cs !== '') {
        this.callsign = cs;
      }
    });
    this.svc.onSpot((s: RbnSpot[]) => {
      this.spots = s;
      this.refreshMineStats();
    });
    this.svc.onStatus((c: boolean, m: string) => {
      this.connected = c;
      this.statusMsg = m;
    });
  }

  aboutToDisappear(): void {
    this.svc.disconnect();
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 自己被抄收的 spot */
  private mySpots(): RbnSpot[] {
    const cs = this.callsign.trim().toUpperCase();
    if (cs === '') {
      return [];
    }
    return this.spots.filter((s: RbnSpot) => s.dxCall === cs);
  }

  private refreshMineStats(): void {
    const stats = RbnService.statsFor(this.spots, this.callsign.trim(), 10);
    this.mineCount = stats['count'];
    this.mineAvgSnr = stats['avgSnr'];
    this.mineBestSnr = stats['bestSnr'];
  }

  /** 筛选后的列表 */
  private getFilteredSpots(): RbnSpot[] {
    let result = this.spots;
    if (this.onlyMine) {
      result = this.mySpots();
    }
    if (this.filterBand !== 'ALL') {
      result = result.filter((s: RbnSpot) => s.band === this.filterBand);
    }
    return result;
  }

  /** 连接 */
  private async doConnect(): Promise<void> {
    const cs = this.callsign.trim().toUpperCase();
    if (cs === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('rbn.err_callsign') });
      return;
    }
    const ctx = this.ctx();
    await LocationService.saveHomeCallsign(ctx, cs);
    const sIdx = Math.min(this.modeIdx, RbnService.SERVERS.length - 1);
    const server = RbnService.SERVERS[sIdx];
    this.statusMsg = I18n.t('rbn.connecting');
    await this.svc.connect(server.host, server.port, cs);
  }

  /** 断开 */
  private async doDisconnect(): Promise<void> {
    await this.svc.disconnect();
  }

  private bandColor(band: string): ResourceColor {
    const map: Record<string, string> = {
      '160m': '#f85149', '80m': '#d29922', '40m': '#3fb950', '30m': '#2f81f7',
      '20m': '#a371f7', '17m': '#f0883e', '15m': '#79c0ff', '12m': '#56d364',
      '10m': '#ff7b72', '6m': '#7ee787', 'Other': '#8b949e'
    };
    const v = map[band];
    return v !== undefined ? v : Theme.color('text_secondary');
  }

  /** SNR 颜色 */
  private snrColor(snr: number): ResourceColor {
    if (snr >= 20) return Theme.color('success');
    if (snr >= 10) return Theme.color('accent_light2');
    if (snr >= 0) return Theme.color('warning');
    return Theme.color('danger');
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ===== 连接配置 =====
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(I18n.t('rbn.mode'))
              .fontSize(13).fontColor(Theme.color('text_secondary'))
            ForEach(RbnService.SERVERS, (srv: RbnServer, idx: number) => {
              Text(srv.name)
                .fontSize(12)
                .fontColor(this.modeIdx === idx ? '#ffffff' : Theme.color('text_secondary'))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor(this.modeIdx === idx ? Theme.color('accent') : Theme.color('page_bg'))
                .border({ width: 1, color: Theme.color('border') })
                .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                .responseRegion({ x: 0, y: -6, width: '100%', height: 40 })
                .onClick(() => {
                  if (this.connected) {
                    this.getUIContext().getPromptAction().showToast({ message: I18n.t('rbn.err_disconnect_first') });
                    return;
                  }
                  this.modeIdx = idx;
                })
            }, (srv: RbnServer) => srv.name)
            Blank()
            Text(this.statusMsg)
              .fontSize(11)
              .fontColor(this.connected ? Theme.color('success') : Theme.color('text_tertiary'))
          }
          .width('100%')

          Row({ space: 8 }) {
            TextInput({ text: this.callsign, placeholder: I18n.t('rbn.your_call') })
              .onChange((v: string) => {
                this.callsign = v.toUpperCase();
                this.refreshMineStats();
              })
              .layoutWeight(1)
            if (this.connected) {
              Button(I18n.t('common.disconnect'))
                .backgroundColor(Theme.color('danger'))
                .onClick(() => { this.doDisconnect(); })
            } else {
              Button(I18n.t('common.connect'))
                .backgroundColor(Theme.color('success_strong'))
                .onClick(() => { this.doConnect(); })
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 我的信号统计 =====
        if (this.callsign.trim() !== '') {
          Column({ space: 6 }) {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.dot_radiowaves_left_and_right'))
                .fontSize(15)
                .fontColor([Theme.color('accent')])
              Text(this.callsign + I18n.t('rbn.spotted_last10'))
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
                .layoutWeight(1)
            }
            .width('100%')
            Row({ space: 10 }) {
              Column() {
                Text(this.mineCount.toString())
                  .fontSize(22).fontWeight(FontWeight.Bold).fontColor(Theme.color('accent'))
                Text(I18n.t('rbn.skimmers'))
                  .fontSize(10).fontColor(Theme.color('text_secondary'))
              }
              .layoutWeight(1)
              Column() {
                Text(this.mineCount > 0 ? this.mineAvgSnr.toString() + ' dB' : '-')
                  .fontSize(22).fontWeight(FontWeight.Bold).fontColor(this.snrColor(this.mineAvgSnr))
                Text(I18n.t('rbn.avg_snr'))
                  .fontSize(10).fontColor(Theme.color('text_secondary'))
              }
              .layoutWeight(1)
              Column() {
                Text(this.mineBestSnr > -99 ? this.mineBestSnr.toString() + ' dB' : '-')
                  .fontSize(22).fontWeight(FontWeight.Bold).fontColor(Theme.color('success'))
                Text(I18n.t('rbn.best_snr'))
                  .fontSize(10).fontColor(Theme.color('text_secondary'))
              }
              .layoutWeight(1)
            }
            .width('100%')
            if (this.mineCount === 0 && this.connected) {
              Text(I18n.t('rbn.not_spotted_hint'))
                .fontSize(11).fontColor(Theme.color('text_tertiary'))
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Center)
        }

        // ===== 筛选 =====
        Row({ space: 6 }) {
          Text(I18n.t('rbn.only_mine'))
            .fontSize(12)
            .fontColor(this.onlyMine ? '#ffffff' : Theme.color('text_secondary'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(12)
            .backgroundColor(this.onlyMine ? Theme.color('accent') : Theme.color('card_bg'))
            .border({ width: 1, color: Theme.color('border') })
            .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
            .responseRegion({ x: 0, y: -7, width: '100%', height: 40 })
            .onClick(() => { this.onlyMine = !this.onlyMine; })
          Scroll() {
            Row({ space: 6 }) {
              ForEach(BANDS, (b: string) => {
                Text(b === 'ALL' ? I18n.t('rbn.all') : b)
                  .fontSize(12)
                  .fontColor(this.filterBand === b ? '#ffffff' : Theme.color('text_secondary'))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(12)
                  .backgroundColor(this.filterBand === b ? Theme.color('accent') : Theme.color('card_bg'))
                  .border({ width: 1, color: Theme.color('border') })
                  .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                  .responseRegion({ x: 0, y: -7, width: '100%', height: 40 })
                  .onClick(() => { this.filterBand = b; })
              }, (b: string) => b)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .layoutWeight(1)
        }
        .width('100%')

        // ===== Spot 列表 =====
        if (this.getFilteredSpots().length > 0) {
          Column({ space: 6 }) {
            ForEach(this.getFilteredSpots().slice(0, 100), (s: RbnSpot) => {
              Column({ space: 3 }) {
                Row({ space: 8 }) {
                  // 被抄收呼号（自己是高亮）
                  Text(s.dxCall)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(s.dxCall === this.callsign.trim().toUpperCase()
                      ? Theme.color('accent') : Theme.color('text_primary'))
                    .layoutWeight(1)
                  Text(s.snrDb.toString() + ' dB')
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.snrColor(s.snrDb))
                  Text(s.time)
                    .fontSize(10)
                    .fontColor(Theme.color('text_tertiary'))
                    .fontFamily('monospace')
                }
                .width('100%')

                Row({ space: 8 }) {
                  Text(s.band)
                    .fontSize(10)
                    .fontColor('#ffffff')
                    .backgroundColor(this.bandColor(s.band))
                    .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                    .borderRadius(4)
                  Text((s.frequency / 1000).toFixed(1) + ' MHz')
                    .fontSize(11)
                    .fontColor(Theme.color('text_secondary'))
                    .fontFamily('monospace')
                  Text(I18n.t('rbn.by') + s.spotter)
                    .fontSize(11)
                    .fontColor(Theme.color('purple'))
                  if (s.spotterCountry !== '') {
                    Text(s.spotterCountry)
                      .fontSize(10)
                      .fontColor(Theme.color('text_tertiary'))
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  } else {
                    Blank()
                  }
                  if (s.wpm > 0) {
                    Text(s.wpm.toString() + ' WPM')
                      .fontSize(10)
                      .fontColor(Theme.color('text_tertiary'))
                  }
                  if (s.message !== '') {
                    Text(s.message)
                      .fontSize(10)
                      .fontColor(Theme.color('warning'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .width('100%')
              }
              .width('100%')
              .padding(10)
              .borderRadius(8)
              .backgroundColor(s.dxCall === this.callsign.trim().toUpperCase()
                ? Theme.color('accent_soft') : Theme.color('card_bg'))
              .border({ width: 1, color: Theme.color('border') })
            }, (s: RbnSpot) => s.timestamp.toString() + s.dxCall)
          }
          .width('100%')
        } else {
          Column({ space: 6 }) {
            Text(I18n.t('rbn.intro_title'))
              .fontSize(14).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('rbn.intro_1'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            Text(I18n.t('rbn.intro_2'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            Text(I18n.t('rbn.intro_3'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            Text(I18n.t('rbn.intro_4'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            if (!this.connected) {
              Button(I18n.t('rbn.connect_rbn'))
                .backgroundColor(Theme.color('accent'))
                .margin({ top: 6 })
                .onClick(() => { this.doConnect(); })
            }
          }
          .width('100%')
          .padding(20)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}

@Builder
export function RbnBuilder() {
  NavDestination() {
    RbnPage()
  }
  .title(I18n.t('title.rbn'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
