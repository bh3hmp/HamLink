import { Theme } from '../common/Theme';
/**
 * 统计分析页（v0.4.2 优化版）
 * 使用 DbService 统一数据库服务
 * 通联数据全景仪表盘：最远距离/DXCC/VUCC/Band-Mode 矩阵/大洲分布/CQ 分区
 */
import { common } from '@kit.AbilityKit';
import { QsoAnalyzer, QsoFull, QsoStats, QsoAnDxccCount, QsoAnGridCount } from '../common/QsoAnalyzer';
import { LocationService } from '../common/LocationService';
import { DxccEntity } from '../common/DxccDatabase';
import { DbService } from '../common/DbService';
import { I18n } from '../common/I18n';

@Component
export struct StatsPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State stats: QsoStats | null = null;
  @State homeGrid: string = '';
  @State loading: boolean = true;

  aboutToAppear(): void {
    this.init();
  }

  private firstShow: boolean = true;

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    await this.loadStats();
  }

  onPageShow(): void {
    // 首次进入时 init 已加载统计，避免重复全量分析
    if (this.firstShow) {
      this.firstShow = false;
      return;
    }
    this.loadStats();
  }

  private async loadStats(): Promise<void> {
    this.loading = true;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const all = await DbService.loadAllQsos(ctx);
      if (all.length > 0) {
        this.stats = QsoAnalyzer.analyze(all, this.homeGrid);
      } else {
        this.stats = null;
      }
    } catch (e) {
      this.stats = null;
    }
    this.loading = false;
  }

  @Builder
  StatCard(title: string, value: string, sub: string, color: ResourceColor) {
    Column() {
      Text(value)
        .fontSize(28).fontWeight(FontWeight.Bold).fontColor(color)
      Text(title).fontSize(12).fontColor(Theme.color('text_secondary')).margin({ top: 4 })
      if (sub !== '') {
        Text(sub).fontSize(10).fontColor(Theme.color('text_secondary')).margin({ top: 2 })
      }
    }
    .layoutWeight(1)
    .padding(16)
    .backgroundColor(Theme.color('card_bg'))
    .borderRadius(12)
    .alignItems(HorizontalAlign.Center)
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  private sortedModes(): string[] {
    if (this.stats === null) {
      return [];
    }
    return Array.from(this.stats.modeStats.keys()).sort();
  }

  private bandModeCount(band: string, mode: string): number {
    if (this.stats === null) {
      return 0;
    }
    const modeMap = this.stats.bandModeMatrix.get(band);
    if (modeMap === undefined) {
      return 0;
    }
    const cnt = modeMap.get(mode);
    return cnt !== undefined ? cnt : 0;
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Blank()
          Button(I18n.t('common.refresh'))
            .height(32)
            .onClick(() => { this.loadStats(); })
        }
        .width('100%')

        if (this.loading) {
          Text(I18n.t('common.loading')).fontSize(14).fontColor(Theme.color('text_secondary')).margin({ top: 40 })
        } else if (this.stats === null) {
          Column({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.envelope_open'))
              .fontSize(48)
              .fontColor([Theme.color('text_disabled')])
            Text(I18n.t('stats.no_data')).fontSize(16).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('stats.no_data_hint')).fontSize(12).fontColor(Theme.color('text_secondary'))
          }
          .width('100%')
          .margin({ top: 60 })
          .alignItems(HorizontalAlign.Center)
        } else {
          // 核心指标卡片
          Row({ space: 10 }) {
            this.StatCard(I18n.t('stats.total_qso'), this.stats.totalQso.toString(), '', Theme.color('accent'))
            this.StatCard(I18n.t('stats.dxcc_count'), this.stats.uniqueDxccCount.toString(), '/' + this.stats.uniqueCountries.length + I18n.t('stats.countries_suffix'), Theme.color('purple'))
          }
          .width('100%')

          Row({ space: 10 }) {
            this.StatCard(I18n.t('stats.vucc_grids4'), this.stats.uniqueGrids4.toString(), '', Theme.color('success'))
            this.StatCard(I18n.t('stats.grids6'), this.stats.uniqueGrids6.toString(), '', Theme.color('warning'))
          }
          .width('100%')

          // 最远通联
          if (this.stats.maxDistance !== null) {
            Column({ space: 6 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.star_trophy'))
                  .fontSize(16)
                  .fontColor([Theme.color('warning')])
                Text(I18n.t('stats.max_distance'))
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              }
              .width('100%')
              Text(this.stats.maxDistance.callsign)
                .fontSize(20).fontWeight(FontWeight.Bold).fontColor(Theme.color('success'))
              Row({ space: 8 }) {
                Text(`${this.stats.maxDistance.distanceKm} km`)
                  .fontSize(18).fontWeight(FontWeight.Bold).fontColor(Theme.color('warning'))
                Text(`${this.stats.maxDistance.bearing}° ${this.stats.maxDistance.bearingText}`)
                  .fontSize(14).fontColor(Theme.color('text_secondary'))
              }
              if (this.stats.maxDistance.grid !== '') {
                Row({ space: 4 }) {
                  SymbolGlyph($r('sys.symbol.location_up'))
                    .fontSize(12)
                    .fontColor([Theme.color('text_secondary')])
                  Text(this.stats.maxDistance.grid + ' · ' + this.stats.maxDistance.country)
                    .fontSize(12).fontColor(Theme.color('text_secondary'))
                }
              }
              Text(`${this.stats.maxDistance.band} · ${this.stats.maxDistance.mode} · ${this.stats.maxDistance.date}`)
                .fontSize(12).fontColor(Theme.color('text_secondary'))
            }
            .width('100%')
            .padding(16)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // 大洲分布
          if (this.stats.continentStats.size > 0) {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.compass'))
                  .fontSize(16)
                  .fontColor([Theme.color('accent')])
                Text(I18n.t('stats.continents'))
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              }
              .width('100%')
              ForEach(Array.from(this.stats.continentStats.entries()).sort((a, b) => b[1] - a[1]),
                (item: [string, number]) => {
                  Row() {
                    Text(this.continentLabel(item[0]))
                      .fontSize(13).fontColor(Theme.color('text_primary')).layoutWeight(1)
                    Text(item[1].toString())
                      .fontSize(13).fontColor(Theme.color('text_secondary'))
                  }
                  .width('100%')
                }, (item: [string, number]) => item[0])
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // Band × Mode 矩阵
          if (this.stats.bandModeMatrix.size > 0) {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.rectangle_grid_2x1'))
                  .fontSize(16)
                  .fontColor([Theme.color('accent')])
                Text(I18n.t('stats.band_mode_matrix'))
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              }
              .width('100%')
              Row() {
                Text(I18n.t('stats.band_header')).fontSize(10).fontColor(Theme.color('text_secondary')).width('20%')
                ForEach(this.sortedModes(), (m: string) => {
                  Text(m).fontSize(10).fontColor(Theme.color('text_secondary')).layoutWeight(1).textAlign(TextAlign.Center)
                }, (m: string) => m)
                Text(I18n.t('stats.total_col')).fontSize(10).fontColor(Theme.color('text_secondary')).width('15%').textAlign(TextAlign.Center)
              }
              .width('100%')
              ForEach(Array.from(this.stats.bandStats.keys()).sort(), (band: string) => {
                Row() {
                  Text(band).fontSize(11).fontColor(Theme.color('text_primary')).width('20%')
                  ForEach(this.sortedModes(), (m: string) => {
                    Text(this.bandModeCount(band, m) > 0 ? this.bandModeCount(band, m).toString() : '-')
                      .fontSize(11)
                      .fontColor(this.bandModeCount(band, m) > 0 ? Theme.color('success') : Theme.color('text_tertiary'))
                      .layoutWeight(1)
                      .textAlign(TextAlign.Center)
                  }, (m: string) => m)
                  Text(this.stats!.bandStats.get(band)!.toString())
                    .fontSize(11).fontColor(Theme.color('warning')).width('15%').textAlign(TextAlign.Center)
                }
                .width('100%')
                .padding({ top: 4, bottom: 4 })
              }, (band: string) => band)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // Top DXCC
          if (this.stats.topDxcc.length > 0) {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.star_trophy'))
                  .fontSize(16)
                  .fontColor([Theme.color('warning')])
                Text(I18n.t('stats.dxcc_top10'))
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              }
              .width('100%')
              ForEach(this.stats.topDxcc, (item: QsoAnDxccCount, idx: number) => {
                Row() {
                  Text(`${(idx + 1).toString()}. ${item.entity.flag} ${item.entity.name}`)
                    .fontSize(13).fontColor(Theme.color('text_primary')).layoutWeight(1)
                  Text(item.count + I18n.t('stats.times_suffix')).fontSize(13).fontColor(Theme.color('purple'))
                }
                .width('100%')
              }, (item: QsoAnDxccCount) => item.entity.name)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // Top 网格
          if (this.stats.topGrids.length > 0) {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.location_up'))
                  .fontSize(16)
                  .fontColor([Theme.color('success')])
                Text(I18n.t('stats.grids_top10'))
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              }
              .width('100%')
              ForEach(this.stats.topGrids, (item: QsoAnGridCount, idx: number) => {
                Row() {
                  Text(`${(idx + 1).toString()}. ${item.grid}`)
                    .fontSize(13).fontColor(Theme.color('text_primary')).layoutWeight(1)
                  Text(item.count + I18n.t('stats.times_suffix')).fontSize(13).fontColor(Theme.color('success'))
                }
                .width('100%')
              }, (item: QsoAnGridCount) => item.grid)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // CQ 分区
          if (this.stats.cqZoneStats.size > 0) {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                SymbolGlyph($r('sys.symbol.map'))
                  .fontSize(16)
                  .fontColor([Theme.color('purple')])
                Text(I18n.t('stats.cq_zones'))
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              }
              .width('100%')
              ForEach(Array.from(this.stats.cqZoneStats.entries()).sort((a, b) => a[0] - b[0]),
                (item: [number, number]) => {
                  Row() {
                    Text(`CQ ${this.pad2(item[0])}`)
                      .fontSize(13).fontColor(Theme.color('text_primary')).layoutWeight(1)
                    Text(item[1] + I18n.t('stats.times_suffix')).fontSize(13).fontColor(Theme.color('text_secondary'))
                  }
                  .width('100%')
                }, (item: [number, number]) => item[0].toString())
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }

  private continentLabel(code: string): string {
    const map: Record<string, string> = {
      'AS': I18n.t('stats.continent_as'),
      'EU': I18n.t('stats.continent_eu'),
      'NA': I18n.t('stats.continent_na'),
      'SA': I18n.t('stats.continent_sa'),
      'AF': I18n.t('stats.continent_af'),
      'OC': I18n.t('stats.continent_oc')
    };
    return map[code] || code;
  }
}


@Builder
export function StatsBuilder() {
  NavDestination() {
    StatsPage()
  }
  .title(I18n.t('title.stats'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
