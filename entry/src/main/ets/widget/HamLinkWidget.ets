import { Theme } from '../common/Theme';
/**
 * HamLinkCard 桌面服务卡片 UI（v0.8.0 新增，2x2）
 * 显示太阳通量 SFI、K 指数、A 指数、地磁场状态
 * 数据由 HamLinkWidgetAbility / 主应用通过 formBindingData 推送
 * 点击卡片打开 HamLink
 */
let storage = new LocalStorage();

@Entry(storage)
@Component
struct HamLinkCard {
  @LocalStorageProp('sfi') sfi: string = '--';
  @LocalStorageProp('kIndex') kIndex: string = '-';
  @LocalStorageProp('aIndex') aIndex: string = '-';
  @LocalStorageProp('sunspots') sunspots: string = '--';
  @LocalStorageProp('geoField') geoField: string = '';
  @LocalStorageProp('updated') updated: string = '--:--';
  /** 以下标签文案由 WidgetAbility / 主应用按语言推送 */
  @LocalStorageProp('title') title: string = '';
  @LocalStorageProp('sfiLabel') sfiLabel: string = '';
  @LocalStorageProp('kLabelTxt') kLabelTxt: string = '';
  @LocalStorageProp('aLabelTxt') aLabelTxt: string = '';
  @LocalStorageProp('geoLabel') geoLabel: string = '';
  @LocalStorageProp('sunspotsTxt') sunspotsTxt: string = '';

  /** K 指数对应颜色 */
  private kColor(): string {
    const v = parseFloat(this.kIndex);
    if (Number.isNaN(v)) {
      return '#8b949e';
    }
    if (v >= 5) {
      return '#f85149';
    }
    if (v >= 4) {
      return '#d29922';
    }
    return '#3fb950';
  }

  build() {
    Column({ space: 6 }) {
      // 标题行
      Row() {
        Text(this.title)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.color('text_primary'))
        Blank()
        Text(this.updated)
          .fontSize(10)
          .fontColor(Theme.color('text_tertiary'))
          .fontFamily('monospace')
      }
      .width('100%')

      // 三大指数
      Row({ space: 4 }) {
        Column({ space: 2 }) {
          Text(this.sfi)
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.color('accent'))
            .maxLines(1)
          Text(this.sfiLabel)
            .fontSize(10)
            .fontColor(Theme.color('text_secondary'))
        }
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text(this.kIndex)
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.kColor())
            .maxLines(1)
          Text(this.kLabelTxt)
            .fontSize(10)
            .fontColor(Theme.color('text_secondary'))
        }
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text(this.aIndex)
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.color('text_secondary'))
            .maxLines(1)
          Text(this.aLabelTxt)
            .fontSize(10)
            .fontColor(Theme.color('text_secondary'))
        }
        .layoutWeight(1)
      }
      .width('100%')

      // 底部状态
      Row() {
        Text(this.geoLabel)
          .fontSize(10)
          .fontColor(this.kColor())
        if (this.geoField !== '') {
          Text('· ' + this.geoField)
            .fontSize(10)
            .fontColor(Theme.color('text_tertiary'))
        }
        Blank()
        Text(this.sunspotsTxt)
          .fontSize(10)
          .fontColor(Theme.color('text_tertiary'))
      }
      .width('100%')
    }
    .padding(12)
    .width('100%')
    .height('100%')
    .borderRadius(16)
    .backgroundColor(Theme.color('card_bg'))
    .onClick(() => {
      postCardAction(this, {
        'action': 'router',
        'abilityName': 'EntryAbility',
        'params': {}
      });
    })
  }
}
