import { Theme } from '../common/Theme';
/**
 * 天线计算器页（v0.7.1 新增）
 * 输入频率或选择波段，计算常见业余天线的振子尺寸：
 * 半波偶极 / 倒 V / 1-4 波垂直 GP / 5-8 波垂直 / 2 单元八木
 * 公式含 0.95 缩短因子（末端效应），结果仅供参考，实际制作需修剪调整
 */
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

/** 波段快捷项 */
class BandPreset {
  name: string;
  freq: number;

  constructor(name: string, freq: number) {
    this.name = name;
    this.freq = freq;
  }
}

/** 光速换算：C(MHz·m) = 299.792458 */
const C = 299.792458;

/** dimRow 参数对象：@Builder 按引用传参才能响应频率变化 */
interface DimData {
  label: string;
  m: number;
}

@Component
export struct AntennaPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State freqText: string = '14.05';

  private bands: BandPreset[] = [
    new BandPreset('160m', 1.8), new BandPreset('80m', 3.5), new BandPreset('40m', 7.0),
    new BandPreset('30m', 10.1), new BandPreset('20m', 14.05), new BandPreset('17m', 18.068),
    new BandPreset('15m', 21.0), new BandPreset('12m', 24.89), new BandPreset('10m', 28.5),
    new BandPreset('6m', 50.0), new BandPreset('2m', 144.0), new BandPreset('70cm', 435.0)
  ];

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 解析频率（MHz），非法时返回 0 */
  private freq(): number {
    const v = Number(this.freqText);
    if (!isFinite(v) || v < 0.1 || v > 3000) {
      return 0;
    }
    return v;
  }

  /** 当前选中波段索引（未匹配返回 -1） */
  private activeBandIdx(): number {
    const f = this.freq();
    for (let i = 0; i < this.bands.length; i++) {
      if (Math.abs(this.bands[i].freq - f) < 0.001) {
        return i;
      }
    }
    return -1;
  }

  // ==================== 尺寸计算（单位：米） ====================

  private fullWave(): number {
    return C / this.freq();
  }

  /** 半波偶极总长（0.95 末端效应） */
  private dipoleTotal(): number {
    return 143 / this.freq();
  }

  /** 倒 V 总长（约 120° 顶角，略短） */
  private invertedVTotal(): number {
    return 140 / this.freq();
  }

  /** 1/4 波垂直振子 */
  private quarterVertical(): number {
    return 71.5 / this.freq();
  }

  /** 地网单根长度（约比振子长 5%） */
  private radialLen(): number {
    return 75 / this.freq();
  }

  /** 5/8 波垂直长度 */
  private fiveEighth(): number {
    return 178 / this.freq();
  }

  /** 八木反射器（比有源振子长 5%） */
  private yagiReflector(): number {
    return 150 / this.freq();
  }

  /** 八木引向器（比有源振子短 5%） */
  private yagiDirector(): number {
    return 136 / this.freq();
  }

  /** 2 单元八木横担（约 0.15λ） */
  private yagiBoom(): number {
    return 0.15 * this.fullWave();
  }

  // ==================== 格式化 ====================

  /** 米 → 两位小数字符串 */
  private fmtM(m: number): string {
    return m.toFixed(2) + ' m';
  }

  /** 米 → 英尺+英寸 */
  private fmtEn(m: number): string {
    const totalIn = m / 0.0254;
    const ft = Math.floor(totalIn / 12);
    const inch = Math.round(totalIn % 12);
    return ft.toString() + '′' + inch.toString() + '″';
  }

  @Builder
  dimRow(data: DimData) {
    Row() {
      Text(data.label)
        .fontSize(13)
        .fontColor(Theme.color('text_secondary'))
        .layoutWeight(1)
      Text(this.fmtM(data.m))
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.color('accent'))
      Text(this.fmtEn(data.m))
        .fontSize(11)
        .fontColor(Theme.color('text_tertiary'))
        .margin({ left: 8 })
        .width(74)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }

  @Builder
  antennaCard(icon: Resource, title: string, formula: string) {
    Column({ space: 2 }) {
      Row({ space: 6 }) {
        SymbolGlyph(icon)
          .fontSize(18)
          .fontColor([Theme.color('accent')])
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.color('text_primary'))
          .layoutWeight(1)
        Text(formula)
          .fontSize(10)
          .fontColor(Theme.color('text_tertiary'))
      }
      .width('100%')
      .margin({ bottom: 2 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ===== 频率输入 =====
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            Text(I18n.t('ant.freq'))
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.color('text_primary'))
            TextInput({ text: this.freqText, placeholder: 'MHz' })
              .type(InputType.NUMBER_DECIMAL)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.color('accent'))
              .backgroundColor(Theme.color('page_bg'))
              .width(130)
              .onChange((v: string) => {
                this.freqText = v;
              })
            Text('MHz')
              .fontSize(13)
              .fontColor(Theme.color('text_secondary'))
            Blank()
            if (this.freq() > 0) {
              Text('λ ≈ ' + this.fmtM(this.fullWave()))
                .fontSize(12)
                .fontColor(Theme.color('purple'))
            }
          }
          .width('100%')

          // 波段快捷选择
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
            ForEach(this.bands, (b: BandPreset, i: number) => {
              Text(b.name)
                .fontSize(12)
                .fontColor(this.activeBandIdx() === i ? '#ffffff' : Theme.color('text_secondary'))
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(12)
                .backgroundColor(this.activeBandIdx() === i
                  ? Theme.color('accent') : Theme.color('page_bg'))
                .border({ width: 1, color: Theme.color('border') })
                .margin({ right: 6, bottom: 6, top: 2 })
                .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                .responseRegion({ x: 0, y: -7, width: '100%', height: 40 })
                .onClick(() => {
                  this.freqText = b.freq.toString();
                })
            }, (b: BandPreset) => b.name)
          }
          .width('100%')

          if (this.freq() === 0) {
            Text(I18n.t('ant.err_freq_range'))
              .fontSize(12)
              .fontColor(Theme.color('danger'))
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        if (this.freq() > 0) {
          // ===== 波长参考 =====
          Column({ space: 2 }) {
            this.antennaCard($r('sys.symbol.ruler_measure'), I18n.t('ant.wavelength_ref'), 'λ = 299.79 / f')
        this.dimRow({ label: I18n.t('ant.full_wave'), m: this.fullWave() })
        this.dimRow({ label: I18n.t('ant.half_wave'), m: this.fullWave() / 2 })
        this.dimRow({ label: I18n.t('ant.quarter_wave'), m: this.fullWave() / 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))

          // ===== 半波偶极 =====
          Column({ space: 2 }) {
            this.antennaCard($r('sys.symbol.minus'), I18n.t('ant.dipole'), 'L = 143 / f')
        this.dimRow({ label: I18n.t('ant.total_length'), m: this.dipoleTotal() })
        this.dimRow({ label: I18n.t('ant.leg_each'), m: this.dipoleTotal() / 2 })
            Text(I18n.t('ant.dipole_hint'))
              .fontSize(11)
              .fontColor(Theme.color('text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 倒 V =====
          Column({ space: 2 }) {
            this.antennaCard($r('sys.symbol.arrow_down_left'), I18n.t('ant.inverted_v'), 'L = 140 / f')
        this.dimRow({ label: I18n.t('ant.total_length'), m: this.invertedVTotal() })
        this.dimRow({ label: I18n.t('ant.leg_each'), m: this.invertedVTotal() / 2 })
            Text(I18n.t('ant.inverted_v_hint'))
              .fontSize(11)
              .fontColor(Theme.color('text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 1/4 波垂直 GP =====
          Column({ space: 2 }) {
            this.antennaCard($r('sys.symbol.beacon_tower_fill'), I18n.t('ant.quarter_gp'), 'L = 71.5 / f')
        this.dimRow({ label: I18n.t('ant.vertical_element'), m: this.quarterVertical() })
        this.dimRow({ label: I18n.t('ant.radial'), m: this.radialLen() })
            Text(I18n.t('ant.quarter_gp_hint'))
              .fontSize(11)
              .fontColor(Theme.color('text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 5/8 波垂直 =====
          Column({ space: 2 }) {
            this.antennaCard($r('sys.symbol.signal'), I18n.t('ant.five_eighth'), 'L = 178 / f')
            this.dimRow({ label: I18n.t('ant.element_length'), m: this.fiveEighth() })
            Text(I18n.t('ant.five_eighth_hint'))
              .fontSize(11)
              .fontColor(Theme.color('text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 2 单元八木 =====
          Column({ space: 2 }) {
            this.antennaCard($r('sys.symbol.arrow_up_right'), I18n.t('ant.yagi2'), I18n.t('ant.yagi2_formula'))
        this.dimRow({ label: I18n.t('ant.driven_element'), m: this.dipoleTotal() })
        this.dimRow({ label: I18n.t('ant.reflector'), m: this.yagiReflector() })
        this.dimRow({ label: I18n.t('ant.director'), m: this.yagiDirector() })
        this.dimRow({ label: I18n.t('ant.boom_length'), m: this.yagiBoom() })
            Text(I18n.t('ant.yagi2_hint'))
              .fontSize(11)
              .fontColor(Theme.color('text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 说明 =====
          Column({ space: 4 }) {
            Text(I18n.t('ant.build_tips'))
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.color('warning'))
            Text(I18n.t('ant.tip_1'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('ant.tip_2'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('ant.tip_3'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
          }
          .width('100%')
          .padding(14)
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
export function AntennaBuilder() {
  NavDestination() {
    AntennaPage()
  }
  .title(I18n.t('title.antenna'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
