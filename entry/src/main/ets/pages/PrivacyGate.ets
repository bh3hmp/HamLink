import { Theme } from '../common/Theme';
import { I18n } from '../common/I18n';
/**
 * 首启动隐私政策弹窗（上架合规）
 * 华为应用市场审核要求：应用首次启动需展示隐私政策，用户同意后方可使用
 */
@Component
export struct PrivacyGate {
  @StorageProp('theme_ver') themeVer: number = 0;
  onAgree: () => void = () => {};
  onDecline: () => void = () => {};

  build() {
    Column({ space: 16 }) {
      // ===== 标题 =====
      Column({ space: 6 }) {
        Text(I18n.t('home.app_name'))
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.color('text_primary'))
        Text('HamLink')
          .fontSize(13)
          .fontColor(Theme.color('accent'))
      }
      .margin({ top: 40 })

      Text(I18n.t('privacy.title'))
        .fontSize(15)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.color('text_primary'))
        .alignSelf(ItemAlign.Start)

      // ===== 政策正文 =====
      Scroll() {
        Column({ space: 10 }) {
          this.Section(I18n.t('privacy.loc.title'), I18n.t('privacy.loc.body'))
          this.Section(I18n.t('privacy.mic.title'), I18n.t('privacy.mic.body'))
          this.Section(I18n.t('privacy.log.title'), I18n.t('privacy.log.body'))
          this.Section(I18n.t('privacy.cred.title'), I18n.t('privacy.cred.body'))
          this.Section(I18n.t('privacy.third.title'), I18n.t('privacy.third.body'))
          this.Section(I18n.t('privacy.del.title'), I18n.t('privacy.del.body'))
          this.Section(I18n.t('privacy.terms.title'), I18n.t('privacy.terms.body'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .padding(14)
      .backgroundColor(Theme.color('card_bg'))
      .borderRadius(12)
      .align(Alignment.TopStart)
      .edgeEffect(EdgeEffect.Spring)

      // ===== 按钮 =====
      Row({ space: 12 }) {
        Button(I18n.t('privacy.decline'))
          .fontSize(14)
          .fontColor(Theme.color('text_secondary'))
          .backgroundColor(Theme.color('card_bg'))
          .layoutWeight(1)
          .onClick(() => { this.onDecline(); })
        Button(I18n.t('privacy.agree'))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .backgroundColor(Theme.color('accent'))
          .layoutWeight(1)
          .onClick(() => { this.onAgree(); })
      }
      .width('100%')
      .margin({ bottom: 24 })

      Text(I18n.t('privacy.footnote'))
        .fontSize(11)
        .fontColor(Theme.color('text_tertiary'))
        .margin({ bottom: 12 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20 })
    .backgroundColor(Theme.color('page_bg'))
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  Section(title: string, body: string) {
    Column({ space: 3 }) {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.color('text_primary'))
      Text(body)
        .fontSize(12)
        .fontColor(Theme.color('text_secondary'))
        .lineHeight(18)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
