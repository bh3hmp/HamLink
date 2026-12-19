import { Theme } from '../common/Theme';
/**
 * 摩尔斯电码训练器（阶段 0 练手项目）
 * 输入文本 -> 转电码 -> 用手机喇叭播放侧音
 */
import { MorseSegment, textToMorse, morseToSegments } from '../common/MorseCode';
import { TonePlayer } from '../audio/TonePlayer';
import { I18n } from '../common/I18n';

@Component
export struct MorsePage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State input: string = 'CQ CQ DE HAM';
  @State morse: string = '';
  @State speedWpm: number = 10;
  @State unitMs: number = 120;
  @State playing: boolean = false;
  private player: TonePlayer = new TonePlayer();

  aboutToAppear(): void {
    this.morse = textToMorse(this.input);
  }

  private async playMorse(): Promise<void> {
    if (this.morse === '' || this.playing) {
      return;
    }
    const segs: MorseSegment[] = morseToSegments(this.morse);
    this.playing = true;
    try {
      await this.player.play(segs, this.unitMs);
    } catch (e) {
      console.error(`[HamLink] 播放失败: ${(e as Error).message}`);
    }
    this.playing = false;
  }

  build() {
    Column({ space: 12 }) {
      TextInput({ text: this.input, placeholder: I18n.t('morse.input_ph') })
        .onChange((v: string) => {
          this.input = v;
          this.morse = textToMorse(v);
        })
        .width('100%')

      Row({ space: 8 }) {
        Text(I18n.t('morse.speed')).fontSize(14).fontColor(Theme.color('text_secondary'))
        Slider({ value: this.speedWpm, min: 5, max: 25, step: 1 })
          .layoutWeight(1)
          .onChange((v: number) => {
            this.speedWpm = Math.round(v);
            this.unitMs = Math.round(1200 / this.speedWpm);
          })
        Text(`${this.speedWpm} WPM`).fontSize(14).width(64).fontColor(Theme.color('text_primary'))
      }
      .width('100%')

      Scroll() {
        Column() {
          Text(this.morse === '' ? I18n.t('morse.empty') : this.morse)
            .fontSize(18)
            .fontColor(Theme.color('accent_light2'))
            .width('100%')
            .textAlign(TextAlign.LEFT)
        }
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .edgeEffect(EdgeEffect.Spring)

      Button(this.playing ? I18n.t('morse.playing') : I18n.t('morse.play_btn'))
        .width('100%')
        .enabled(!this.playing)
        .backgroundColor(Theme.color('accent'))
        .onClick(() => {
          this.playMorse();
        })
    }
    .padding(16)
    .width('100%')
    .height('100%')
  }
}


@Builder
export function MorseBuilder() {
  NavDestination() {
    MorsePage()
  }
  .title(I18n.t('title.morse'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
