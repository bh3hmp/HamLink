import { Theme } from '../common/Theme';
/**
 * CW 音频解码页（v0.9.0 新增，v1.1.2 多信号版）
 * 用手机麦克风采集音频，自动识别 CW 音调频率，同时解码多个不同频率的 CW 信号
 * 自适应阈值与 WPM（5~40 WPM）
 * 使用方式：靠近电台扬声器，或对着播放 CW 侧音的音源
 */
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { CwMultiDecoderEngine, CwChannelInfo, CW_SCAN_MIN, CW_SCAN_MAX, CW_SCAN_STEP } from '../common/CwMultiDecoder';
import { I18n } from '../common/I18n';
import { QuickQsoSheet } from '../components/QuickQsoSheet';

/** 实时频谱条：频谱峰值中选中的频道高亮显示 */
@Component
struct CwSpectrum {
  @Prop bars: number[] = [];
  @Prop chFreqs: number[] = [];
  @Prop running: boolean = false;
  @StorageProp('theme_ver') themeVer: number = 0;

  private freqAt(idx: number): number {
    return CW_SCAN_MIN + idx * CW_SCAN_STEP;
  }

  private isChannelBar(idx: number): boolean {
    const f = this.freqAt(idx);
    for (const cf of this.chFreqs) {
      if (Math.abs(cf - f) <= CW_SCAN_STEP) {
        return true;
      }
    }
    return false;
  }

  private barHeight(v: number): number {
    return Math.max(2, Math.min(100, v * 3));
  }

  build() {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(I18n.t('cwd.spectrum_title'))
          .fontSize(13).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_secondary'))
          .layoutWeight(1)
        Text(CW_SCAN_MIN.toString() + '–' + CW_SCAN_MAX.toString() + ' Hz')
          .fontSize(10).fontFamily('monospace').fontColor(Theme.color('text_tertiary'))
      }
      .width('100%')

      Row({ space: 1 }) {
        ForEach(this.bars, (v: number, idx: number) => {
          Stack({ alignContent: Alignment.Bottom }) {
            Column()
              .width('100%')
              .height(`${this.barHeight(v)}%`)
              .borderRadius(1)
              .backgroundColor(this.isChannelBar(idx)
                ? Theme.color('success')
                : Theme.color('accent_light2'))
              .opacity(this.isChannelBar(idx) ? 1 : 0.55)
          }
          .layoutWeight(1)
          .height('100%')
        }, (v: number, idx: number) => idx.toString() + ':' + Math.round(v).toString())
      }
      .width('100%')
      .height(110)
      .alignItems(VerticalAlign.Bottom)
      .backgroundColor(Theme.color('fill_bg'))
      .borderRadius(6)
      .padding({ left: 3, right: 3, top: 4, bottom: 4 })

      Row() {
        Text(this.running ? I18n.t('cwd.spectrum_live') : I18n.t('cwd.spectrum_idle'))
          .fontSize(10).fontColor(Theme.color('text_tertiary'))
          .layoutWeight(1)
        if (this.chFreqs.length > 0) {
          Text(I18n.t('cwd.spectrum_picked') + this.chFreqs.length.toString() + I18n.t('cwd.sig_suf'))
            .fontSize(10).fontColor(Theme.color('success'))
        }
      }
      .width('100%')
    }
    .width('100%')
  }
}

@Component
export struct CwDecoderPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State running: boolean = false;
  @State statusText: string = I18n.t('cwd.status_idle');
  @State channels: CwChannelInfo[] = [];
  @State spectrum: number[] = [];
  private engine: CwMultiDecoderEngine | null = null;
  private capturer: audio.AudioCapturer | null = null;
  private uiTimer: number = -1;
  /** 48kHz 采集回退（软件 4:1 降采样到 12kHz） */
  private downsample48: boolean = false;
  private heardChunks: number = 0;
  private micStartedMs: number = 0;
  private micFallbackDone: boolean = false;

  aboutToDisappear(): void {
    this.stopDecode();
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  private async requestMicPermission(): Promise<boolean> {
    try {
      const perms: Array<Permissions> = ['ohos.permission.MICROPHONE'];
      const atManager = abilityAccessCtrl.createAtManager();
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const res = await atManager.requestPermissionsFromUser(ctx, perms);
      return res.authResults.length > 0 && res.authResults[0] === 0;
    } catch (e) {
      return false;
    }
  }

  private async startDecode(): Promise<void> {
    if (this.running) {
      return;
    }
    const ok = await this.requestMicPermission();
    if (!ok) {
      this.statusText = I18n.t('cwd.mic_denied');
      return;
    }
    this.engine = new CwMultiDecoderEngine();
    this.channels = [];
    this.spectrum = [];
    const opts: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_12000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      }
    };
    // 优先 12kHz 原生采集；部分设备（平板等）不支持 12kHz 时回退 48kHz + 软件降采样
    this.downsample48 = false;
    try {
      this.capturer = await audio.createAudioCapturer(opts);
    } catch (_e12k) {
      try {
        this.capturer = await audio.createAudioCapturer(this.micOptions48k());
        this.downsample48 = true;
      } catch (e48k) {
        this.statusText = I18n.t('cwd.mic_fail') + (e48k as Error).message;
        this.capturer = null;
        this.engine = null;
        return;
      }
    }
    // 官方推荐顺序：先注册 readData 监听，再 start
    this.capturer.on('readData', (buffer: ArrayBuffer) => {
      this.onAudioData(buffer);
    });
    try {
      await this.capturer.start();
    } catch (eStart) {
      this.statusText = I18n.t('cwd.mic_fail') + (eStart as Error).message;
      try {
        this.capturer.off('readData');
        await this.capturer.release();
      } catch (_eRel) {
        // 忽略释放错误
      }
      this.capturer = null;
      this.engine = null;
      return;
    }
    this.running = true;
    this.heardChunks = 0;
    this.micStartedMs = Date.now();
    this.micFallbackDone = this.downsample48;
    this.statusText = this.downsample48 ? I18n.t('cwd.listen_mic_48k') : I18n.t('cwd.listening');
    this.uiTimer = setInterval(() => {
      if (this.engine !== null) {
        this.channels = this.engine.getChannels();
        this.spectrum = this.engine.getSpectrum();
        if (this.running && this.channels.length > 0 && this.statusText === I18n.t('cwd.listening')) {
          this.statusText = I18n.t('cwd.listen_mic') + (this.downsample48 ? I18n.t('cwd.tag_48k') : '');
        }
      }
      // 12kHz 采集 4 秒零回调 → 自动回退 48kHz + 降采样
      if (!this.downsample48 && !this.micFallbackDone && this.heardChunks === 0 &&
        Date.now() - this.micStartedMs > 4000) {
        this.micFallbackDone = true;
        this.restartMicAt48k();
      }
    }, 200);
  }

  /** 48kHz 单声道采集参数（12k 不可用时的回退） */
  private micOptions48k(): audio.AudioCapturerOptions {
    const opts: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_48000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      }
    };
    return opts;
  }

  private onAudioData(buf: ArrayBuffer): void {
    this.heardChunks++;
    if (this.engine === null) {
      return;
    }
    if (this.downsample48) {
      this.engine.feed(this.downsample4(new Uint8Array(buf)));
    } else {
      this.engine.feed(buf);
    }
  }

  /** 48kHz s16le → 12kHz：4:1 盒式平均降采样（自带低通效果） */
  private downsample4(src: Uint8Array): ArrayBuffer {
    const copy = new Uint8Array(src.length);
    copy.set(src);
    const evenLen = copy.length - (copy.length % 2);
    const samples = new Int16Array(copy.buffer, 0, Math.floor(evenLen / 2));
    const outLen = Math.floor(samples.length / 4);
    const out = new Int16Array(outLen);
    for (let i = 0; i < outLen; i++) {
      const b = i * 4;
      out[i] = Math.round((samples[b] + samples[b + 1] + samples[b + 2] + samples[b + 3]) / 4);
    }
    return out.buffer;
  }

  /** 12k 采集能创建但无数据流时，切换到 48k + 降采样 */
  private restartMicAt48k(): void {
    if (this.capturer === null) {
      return;
    }
    const old = this.capturer;
    this.capturer = null;
    old.off('readData');
    old.stop().then(() => {
      old.release().catch((_e: Error): void => {
        // 忽略释放错误
      });
    }).catch((_e: Error): void => {
      old.release().catch((_e2: Error): void => {
        // 忽略释放错误
      });
    });
    audio.createAudioCapturer(this.micOptions48k()).then((cap: audio.AudioCapturer) => {
      if (!this.running) {
        cap.release();
        return;
      }
      this.capturer = cap;
      this.downsample48 = true;
      cap.on('readData', (buffer: ArrayBuffer) => {
        this.onAudioData(buffer);
      });
      cap.start().then(() => {
        this.heardChunks = 0;
        this.micStartedMs = Date.now();
        this.statusText = I18n.t('cwd.listen_mic_48k');
      }).catch((e: Error) => {
        this.statusText = I18n.t('cwd.mic_fail') + e.message;
      });
    }).catch((e: Error) => {
      this.statusText = I18n.t('cwd.mic_fail') + e.message;
    });
  }

  private async stopDecode(): Promise<void> {
    this.running = false;
    if (this.uiTimer >= 0) {
      clearInterval(this.uiTimer);
      this.uiTimer = -1;
    }
    if (this.capturer !== null) {
      try {
        this.capturer.off('readData');
        await this.capturer.stop();
        await this.capturer.release();
      } catch (e) {
        // 忽略释放错误
      }
      this.capturer = null;
    }
    this.engine = null;
    this.channels = [];
    this.spectrum = [];
    this.downsample48 = false;
    this.heardChunks = 0;
    this.micFallbackDone = false;
    this.statusText = I18n.t('cwd.stopped');
  }

  private copyDecoded(): void {
    let all = '';
    for (const ch of this.channels) {
      if (ch.text !== '') {
        all += `[${ch.freq.toString()}Hz] ${ch.text}\n`;
      }
    }
    if (all === '') {
      this.toast(I18n.t('cwd.nothing'));
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, all);
    pasteboard.getSystemPasteboard().setData(data).then(() => {
      this.toast(I18n.t('cwd.copied'));
    }).catch(() => {
      this.toast(I18n.t('cwd.copy_fail'));
    });
  }

  private clearAll(): void {
    if (this.engine !== null) {
      this.engine.clearTexts();
    }
    this.channels = [];
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Scroll() {
      Column({ space: 10 }) {
        // ===== 状态卡 =====
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(this.running ? '●' : '○')
              .fontSize(14)
              .fontColor(this.running ? Theme.color('success') : Theme.color('text_tertiary'))
            Text(this.statusText)
              .fontSize(14)
              .fontColor(Theme.color('text_secondary'))
              .layoutWeight(1)
            Text(I18n.t('cwd.auto_pre') + this.channels.length.toString() + I18n.t('cwd.sig_suf'))
              .fontSize(12)
              .fontColor(Theme.color('accent'))
          }
          .width('100%')

          Text(I18n.t('cwd.freq_hint'))
            .fontSize(11)
            .fontColor(Theme.color('text_tertiary'))
            .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 实时频谱 =====
        Column() {
          CwSpectrum({
            bars: this.spectrum,
            chFreqs: this.channels.map((ch: CwChannelInfo): number => ch.freq),
            running: this.running
          })
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))

        // ===== 多频道解码 =====
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text(I18n.t('cwd.multi_title'))
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
            Text(I18n.t('cwd.copy'))
              .fontSize(12).fontColor(Theme.color('accent'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .border({ width: 1, color: Theme.color('accent') })
              .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
              .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
              .onClick(() => { this.copyDecoded(); })
            Text(I18n.t('cwd.clear'))
              .fontSize(12).fontColor(Theme.color('danger'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .border({ width: 1, color: Theme.color('danger') })
              .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
              .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
              .onClick(() => { this.clearAll(); })
          }
          .width('100%')

          if (this.channels.length === 0) {
            Text(this.running ? I18n.t('cwd.waiting') : I18n.t('cwd.not_started'))
              .fontSize(15)
              .fontColor(Theme.color('text_tertiary'))
              .width('100%')
              .padding({ top: 10, bottom: 10 })
          } else {
            Scroll() {
              Column({ space: 8 }) {
                ForEach(this.channels, (ch: CwChannelInfo) => {
                  Column({ space: 5 }) {
                    Row({ space: 8 }) {
                      Text(ch.freq.toString() + ' Hz')
                        .fontSize(13)
                        .fontWeight(FontWeight.Bold)
                        .fontFamily('monospace')
                        .fontColor(Theme.color('accent'))
                      Text(ch.wpm.toString() + ' WPM')
                        .fontSize(11)
                        .fontColor(Theme.color('text_secondary'))
                      Blank()
                      Text(ch.level.toString() + '%')
                        .fontSize(11)
                        .fontColor(Theme.color('text_tertiary'))
                    }
                    .width('100%')

                    Progress({ value: ch.level, total: 100, type: ProgressType.Linear })
                      .width('100%')
                      .color(ch.keyDown ? Theme.color('success') : Theme.color('accent'))

                    Text(ch.text === '' ? I18n.t('cwd.decoding') : ch.text)
                      .fontSize(16)
                      .fontFamily('monospace')
                      .fontColor(ch.text === '' ? Theme.color('text_tertiary')
                        : Theme.color('accent_light2'))
                      .width('100%')
                      .textAlign(TextAlign.LEFT)
                  }
                  .width('100%')
                  .padding(10)
                  .borderRadius(10)
                  .backgroundColor(Theme.color('fill_bg'))
                  .alignItems(HorizontalAlign.Start)
                }, (ch: CwChannelInfo) => ch.id.toString())
              }
              .width('100%')
            }
            .height(280)
            .width('100%')
            .align(Alignment.TopStart)
            .scrollBar(BarState.Auto)
            .edgeEffect(EdgeEffect.Spring)
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 开始/停止 =====
        if (this.running) {
          Button(I18n.t('cwd.stop_btn'))
            .width('100%')
            .backgroundColor(Theme.color('danger'))
            .onClick(() => { this.stopDecode(); })
        } else {
          Button(I18n.t('cwd.start_btn'))
            .width('100%')
            .backgroundColor(Theme.color('accent'))
            .onClick(() => { this.startDecode(); })
        }

        // ===== 使用说明 =====
        Column({ space: 6 }) {
          Text(I18n.t('cwd.tips_title'))
            .fontSize(13).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_secondary'))
          Text(I18n.t('cwd.tip1'))
            .fontSize(11).fontColor(Theme.color('text_disabled'))
          Text(I18n.t('cwd.tip2'))
            .fontSize(11).fontColor(Theme.color('text_disabled'))
          Text(I18n.t('cwd.tip3'))
            .fontSize(11).fontColor(Theme.color('text_disabled'))
          Text(I18n.t('cwd.tip4'))
            .fontSize(11).fontColor(Theme.color('text_disabled'))
          Text(I18n.t('cwd.tip5'))
            .fontSize(11).fontColor(Theme.color('text_disabled'))
          Text(I18n.t('cwd.tip6'))
            .fontSize(11).fontColor(Theme.color('text_disabled'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')

      // CW 抄收中快速记录 QSO
      QuickQsoSheet({
        presetMode: 'CW',
        presetComment: 'CW 解码',
        accentColor: '#34d399'
      })
        .margin({ right: 18, bottom: 24 })
    }
  }
}

@Builder
export function CwDecoderBuilder() {
  NavDestination() {
    CwDecoderPage()
  }
  .title(I18n.t('title.cwdecoder'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
