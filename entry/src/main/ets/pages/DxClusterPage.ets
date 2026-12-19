import { Theme } from '../common/Theme';
/**
 * DX Cluster 页面（v0.4.5 新增）
 * 实时接收全球稀有台 spot，支持频段筛选、搜索、CAT 联动设频率
 */
import { DxClusterService, DxSpot, ClusterServer } from '../common/DxClusterService';
import { RadioManager } from '../common/RadioManager';
import { LocationService } from '../common/LocationService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng, distanceKm, bearingDeg, bearingText } from '../common/GridLocator';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

const BANDS: string[] = ['ALL', '160m', '80m', '40m', '30m', '20m', '17m', '15m', '12m', '10m', '6m', '2m'];

@Component
export struct DxClusterPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State serverIdx: number = 0;
  @State callsign: string = '';
  @State connected: boolean = false;
  @State statusMsg: string = I18n.t('dx.status_disconnected');
  @State spots: DxSpot[] = [];
  @State filterBand: string = 'ALL';
  @State searchQuery: string = '';
  @State showFiltered: boolean = true;
  @State radioConnected: boolean = false;
  @State homeGrid: string = '';
  /** CAT 为实验功能，需在设置中开启 */
  @StorageProp('exp_cat_enabled') expCat: boolean = false;
  private svc: DxClusterService = DxClusterService.getInstance();
  private mgr: RadioManager = new RadioManager();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeGrid(ctx).then((g: string) => { this.homeGrid = g; });
    this.svc.onSpot((s: DxSpot[]) => {
      this.spots = s;
    });
    this.svc.onStatus((c: boolean, m: string) => {
      this.connected = c;
      this.statusMsg = m;
    });
    this.radioConnected = this.mgr.isConnected();
  }

  /** 获取筛选后的 spot 列表 */
  private getFilteredSpots(): DxSpot[] {
    let result = this.spots;
    if (this.filterBand !== 'ALL') {
      result = result.filter((s: DxSpot) => s.band === this.filterBand);
    }
    if (this.searchQuery.trim() !== '') {
      const q = this.searchQuery.trim().toUpperCase();
      result = result.filter((s: DxSpot) =>
        s.dxCall.includes(q) || s.spotter.includes(q) || s.country.toUpperCase().includes(q));
    }
    return result;
  }

  /** 连接 DX Cluster */
  private async doConnect(): Promise<void> {
    const cs = this.callsign.trim().toUpperCase();
    if (cs === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('dx.callsign_required') });
      return;
    }
    const server: ClusterServer = DxClusterService.SERVERS[this.serverIdx];
    this.statusMsg = I18n.t('dx.connecting');
    await this.svc.connect(server.host, server.port, cs);
  }

  /** 断开 */
  private async doDisconnect(): Promise<void> {
    await this.svc.disconnect();
  }

  /** 点击 spot — 设电台频率或查看详情 */
  private async onSpotClick(spot: DxSpot): Promise<void> {
    if (this.expCat && this.radioConnected) {
      // CAT 联动：设置电台频率
      const freqHz = Math.round(spot.frequency * 1000); // kHz → Hz
      const ok = await this.mgr.setFrequency(freqHz);
      if (ok) {
        this.getUIContext().getPromptAction().showToast({ message: I18n.t('dx.freq_set_prefix') + (spot.frequency / 1000).toFixed(3) + ' MHz' });
      } else {
        this.getUIContext().getPromptAction().showToast({ message: I18n.t('dx.freq_set_fail') });
      }
    } else {
      // 显示详情
      const distInfo = this.calcDistance(spot);
      this.getUIContext().getPromptAction().showToast({ message: `${spot.dxCall} · ${spot.country}\n${spot.frequency} kHz · ${spot.comment}\n${distInfo}` });
    }
  }

  /** 计算距离 */
  private calcDistance(spot: DxSpot): string {
    if (this.homeGrid === '') return '';
    const ent = lookupDxcc(spot.dxCall);
    if (ent === null) return '';
    // 简化：用 DXCC 国家的大致坐标（这里用 CQ 分区估算方向）
    return `${spot.country} · ${spot.continent} · CQ${spot.cqZone}`;
  }

  /** 获取频段颜色 */
  private bandColor(band: string): ResourceColor {
    const map: Record<string, string> = {
      '160m': '#f85149', '80m': '#d29922', '40m': '#3fb950', '30m': '#2f81f7',
      '20m': '#a371f7', '17m': '#f0883e', '15m': '#79c0ff', '12m': '#56d364',
      '10m': '#ff7b72', '6m': '#7ee787', '2m': '#ffa657', 'Other': '#8b949e'
    };
    const v = map[band];
    return v !== undefined ? v : Theme.color('text_secondary');
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ===== 连接配置 =====
        Column({ space: 8 }) {
          Text(I18n.t('dx.server'))
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Select(DxClusterService.SERVERS.map((s: ClusterServer): SelectOption => {
            return { value: s.name };
          }))
            .selected(this.serverIdx)
            .value(DxClusterService.SERVERS[this.serverIdx].name)
            .onSelect((idx: number) => { this.serverIdx = idx; })
            .width('100%')

          TextInput({ text: this.callsign, placeholder: I18n.t('dx.callsign_ph') })
            .onChange((v: string) => { this.callsign = v; })
            .width('100%')

          Row({ space: 10 }) {
            if (this.connected) {
              Button(I18n.t('common.disconnect'))
                .layoutWeight(1)
                .backgroundColor(Theme.color('danger'))
                .onClick(() => { this.doDisconnect(); })
            } else {
              Button(I18n.t('common.connect'))
                .layoutWeight(1)
                .backgroundColor(Theme.color('success_strong'))
                .onClick(() => { this.doConnect(); })
            }
          }
          .width('100%')

          Text(this.statusMsg)
            .fontSize(12).fontColor(this.connected ? Theme.color('success') : Theme.color('text_secondary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 筛选和搜索 =====
        if (this.connected) {
          Column({ space: 8 }) {
            TextInput({ text: this.searchQuery, placeholder: I18n.t('dx.search_ph') })
              .onChange((v: string) => { this.searchQuery = v; })
              .width('100%')

            // 频段筛选
            Row() {
              ForEach(BANDS, (band: string) => {
                Text(band === 'ALL' ? I18n.t('dx.all_bands') : band)
                  .fontSize(11)
                  .fontColor(this.filterBand === band ? '#ffffff' : Theme.color('text_secondary'))
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(6)
                  .backgroundColor(this.filterBand === band ? Theme.color('accent') : Theme.color('fill_bg'))
                  .margin({ right: 4 })
                  .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                  .responseRegion({ x: 0, y: -9, width: '100%', height: 40 })
                  .onClick(() => { this.filterBand = band; })
              }, (band: string) => band)
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor(Theme.color('card_bg'))
          .borderRadius(10)

          // ===== Spot 列表 =====
          if (this.getFilteredSpots().length === 0) {
            Text(I18n.t('dx.no_spots'))
              .fontSize(13).fontColor(Theme.color('text_secondary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(20)
          } else {
            Text(I18n.t('dx.total_prefix') + this.getFilteredSpots().length.toString() + I18n.t('dx.spots_suffix'))
              .fontSize(12).fontColor(Theme.color('text_secondary'))

            ForEach(this.getFilteredSpots(), (spot: DxSpot) => {
              Row({ space: 8 }) {
                // 频率
                Column() {
                  Text((spot.frequency / 1000).toFixed(3))
                    .fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.bandColor(spot.band))
                  Text(spot.band)
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                }
                .width(70)
                .alignItems(HorizontalAlign.Center)

                // 呼号和国家
                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(spot.dxCall)
                      .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
                    if (spot.continent !== '') {
                      Text(spot.continent)
                        .fontSize(10).fontColor(Theme.color('purple'))
                    }
                  }
                  if (spot.country !== '') {
                    Text(spot.country)
                      .fontSize(11).fontColor(Theme.color('text_secondary'))
                  }
                  if (spot.comment !== '') {
                    Text(spot.comment)
                      .fontSize(10).fontColor(Theme.color('text_disabled'))
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                // 时间和操作
                Column() {
                  Text(spot.time)
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                  if (this.radioConnected) {
                    Text(I18n.t('dx.set_freq'))
                      .fontSize(10).fontColor(Theme.color('accent'))
                  }
                }
                .width(50)
                .alignItems(HorizontalAlign.End)
              }
              .width('100%')
              .padding(10)
              .borderRadius(8)
              .backgroundColor(Theme.color('page_bg'))
              .onClick(() => { this.onSpotClick(spot); })
            }, (spot: DxSpot) => spot.dxCall + spot.frequency.toString() + spot.timestamp.toString())
          }
        }

        // ===== 说明 =====
        if (!this.connected) {
          Column({ space: 6 }) {
            Text(I18n.t('dx.guide_title'))
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
            Text(I18n.t('dx.guide_step1'))
              .fontSize(12).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('dx.guide_step2'))
              .fontSize(12).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('dx.guide_step3'))
              .fontSize(12).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('dx.guide_step4'))
              .fontSize(12).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('dx.guide_step5'))
              .fontSize(12).fontColor(Theme.color('text_secondary'))
          }
          .width('100%')
          .padding(16)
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
export function DxClusterBuilder() {
  NavDestination() {
    DxClusterPage()
  }
  .title(I18n.t('title.dxcluster'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
