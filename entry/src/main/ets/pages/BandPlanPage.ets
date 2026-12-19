import { Theme } from '../common/Theme';
/**
 * 频段计划表页（v0.5.0 新增）
 * IARU 业余无线电频段规划，HF/VHF/UHF/SHF 全覆盖
 * 支持按类别筛选、频率查询
 */
import { BandPlanService, Band, BandSegment, BandSegmentType, IaruRegion } from '../common/BandPlanService';
import { I18n } from '../common/I18n';

@Component
export struct BandPlanPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State bands: Band[] = [];
  @State selectedCategory: number = 0;  // 0=ALL, 1=HF, 2=VHF, 3=UHF, 4=SHF
  @State expandedBand: number = -1;
  @State queryFreq: string = '';
  @State queryResult: string = '';
  @State queryColor: ResourceColor = Theme.color('text_secondary');

  private categories: string[] = ['全部', 'HF', 'VHF', 'UHF', 'SHF'];

  aboutToAppear(): void {
    this.loadBands();
  }

  private loadBands(): void {
    if (this.selectedCategory === 0) {
      this.bands = BandPlanService.getBands();
    } else {
      this.bands = BandPlanService.getBandsByCategory(this.categories[this.selectedCategory]);
    }
  }

  build() {
    Scroll() {
      Column() {
        // 标题
        Row() {
          Blank()
          Text(I18n.t('title.bandplan'))
            .fontSize(12)
            .fontColor(Theme.color('text_secondary'))
            .margin({ left: 8 })
        }
        .width('100%')
        .padding({ left: 16, top: 12, bottom: 8 })

        // 频率查询
        Row() {
          TextInput({ text: this.queryFreq, placeholder: I18n.t('bandplan.freq_ph') })
            .type(InputType.NUMBER_DECIMAL)
            .layoutWeight(1)
            .fontSize(14)
            .backgroundColor(Theme.color('fill_bg'))
            .fontColor(Theme.color('text_primary'))
            .borderRadius(8)
            .onChange((v: string) => {
              this.queryFreq = v;
            })
          Button(I18n.t('call.search'))
            .fontSize(14)
            .backgroundColor(Theme.color('success_strong'))
            .fontColor('#ffffff')
            .margin({ left: 8 })
            .onClick(() => {
              this.doQuery();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 8 })

        if (this.queryResult !== '') {
          Text(this.queryResult)
            .fontSize(13)
            .fontColor(this.queryColor)
            .padding({ left: 16, right: 16, bottom: 8 })
        }

        // 类别选择
        Scroll() {
          Row() {
            ForEach(this.categories, (cat: string, idx: number) => {
              Text(idx === 0 ? I18n.t('bandplan.all') : cat)
                .fontSize(13)
                .fontColor(this.selectedCategory === idx ? '#ffffff' : Theme.color('text_secondary'))
                .backgroundColor(this.selectedCategory === idx ? Theme.color('success_strong') : Theme.color('fill_bg'))
                .padding({ top: 6, bottom: 6, left: 14, right: 14 })
                .borderRadius(16)
                .margin({ right: 8 })
                .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                .responseRegion({ x: 0, y: -4, width: '100%', height: 40 })
                .onClick(() => {
                  this.selectedCategory = idx;
                  this.expandedBand = -1;
                  this.loadBands();
                })
            })
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .height(38)

        // 频段列表
        Column() {
          ForEach(this.bands, (band: Band, idx: number) => {
            this.bandCard(band, idx)
          })
        }
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.color('page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  bandCard(band: Band, idx: number) {
    Column() {
      // 频段头部
      Row() {
        Column() {
          Text(band.name)
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.color('accent_light'))
          Text(BandPlanService.formatFreq(band.startFreq) + ' ~ ' + BandPlanService.formatFreq(band.endFreq))
            .fontSize(11)
            .fontColor(Theme.color('text_secondary'))
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(band.category)
          .fontSize(11)
          .fontColor(Theme.color('text_secondary'))
          .backgroundColor(Theme.color('fill_bg'))
          .padding({ top: 2, bottom: 2, left: 8, right: 8 })
          .borderRadius(4)

        Text(this.expandedBand === idx ? I18n.t('set.collapse') : I18n.t('set.expand'))
          .fontSize(12)
          .fontColor(Theme.color('accent_light'))
          .margin({ left: 12 })
          .onClick(() => {
            if (this.expandedBand === idx) {
              this.expandedBand = -1;
            } else {
              this.expandedBand = idx;
            }
          })
      }
      .width('100%')
      .padding(12)

      // 展开的频段子详情
      if (this.expandedBand === idx) {
        Column() {
          ForEach(band.segments, (seg: BandSegment, segIdx: number) => {
            this.segmentRow(seg, segIdx)
          })
        }
        .backgroundColor(Theme.color('page_bg'))
        .borderRadius(8)
        .padding({ top: 4, bottom: 8 })
      }
    }
    .width('100%')
    .backgroundColor(Theme.color('card_bg'))
    .borderRadius(10)
    .margin({ bottom: 8 })
    .borderWidth(1)
    .borderColor(Theme.color('border'))
  }

  @Builder
  segmentRow(seg: BandSegment, idx: number) {
    Column() {
      Row() {
        // 模式标签
        Text(BandPlanService.modeLabel(seg.mode))
          .fontSize(11)
          .fontColor('#ffffff')
          .backgroundColor(BandPlanService.modeColor(seg.mode))
          .padding({ top: 2, bottom: 2, left: 6, right: 6 })
          .borderRadius(4)

        Column() {
          Text(BandPlanService.formatFreq(seg.startFreq) + ' ~ ' + BandPlanService.formatFreq(seg.endFreq))
            .fontSize(12)
            .fontColor(Theme.color('text_primary'))
            .fontFamily('monospace')
          Text(BandPlanService.labelText(seg.label))
            .fontSize(11)
            .fontColor(Theme.color('text_secondary'))
            .margin({ top: 2 })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 8 })
        .layoutWeight(1)

        // 功率
        Column() {
          Text('MAX')
            .fontSize(10)
            .fontColor(Theme.color('text_tertiary'))
          Text(BandPlanService.powerLabel(seg.maxPower))
            .fontSize(11)
            .fontColor(Theme.color('warning'))
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')
      .padding({ top: 6, bottom: 4 })

      // 备注
      if (seg.note !== '') {
        Text(seg.note)
          .fontSize(11)
          .fontColor(Theme.color('text_secondary'))
          .width('100%')
          .padding({ left: 2, bottom: 4 })
      }

      // 区域
      if (seg.region !== 'all') {
        Text(I18n.t('bandplan.region_prefix') + BandPlanService.regionLabel(seg.region))
          .fontSize(10)
          .fontColor(Theme.color('danger'))
          .width('100%')
          .padding({ left: 2 })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .borderWidth(0.5)
    .borderColor(Theme.color('fill_bg'))
    .borderRadius(6)
    .margin({ bottom: 2 })
  }

  private doQuery(): void {
    const freq = parseFloat(this.queryFreq);
    if (isNaN(freq) || freq <= 0) {
      this.queryResult = I18n.t('bandplan.err_invalid_freq');
      this.queryColor = Theme.color('danger');
      return;
    }
    const result = BandPlanService.findSegment(freq);
    if (!result) {
      this.queryResult = freq.toFixed(3) + ' MHz ' + I18n.t('bandplan.not_in_band');
      this.queryColor = Theme.color('danger');
      return;
    }
    if (!result.inBand) {
      this.queryResult = freq.toFixed(3) + I18n.t('bandplan.in_band_prefix') + result.band + I18n.t('bandplan.in_band_suffix');
      this.queryColor = Theme.color('warning');
      return;
    }
    const seg = result.segment;
    this.queryResult = freq.toFixed(3) + ' MHz → ' + result.band + ' / ' + BandPlanService.modeLabel(seg.mode) +
      ' / ' + BandPlanService.labelText(seg.label) + ' / ' + I18n.t('bandplan.power_limit') + ' ' + BandPlanService.powerLabel(seg.maxPower);
    this.queryColor = BandPlanService.modeColor(seg.mode);
  }
}


@Builder
export function BandPlanBuilder() {
  NavDestination() {
    BandPlanPage()
  }
  .title(I18n.t('title.bandplan'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
