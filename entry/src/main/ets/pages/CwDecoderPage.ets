/**
 * CW 音频解码页（v0.9.0 新增）
 * 用手机麦克风采集音频，实时解码摩尔斯电码（CW）
 * Goertzel 700Hz（可调）带通提取侧音，自适应阈值与 WPM（5~40 WPM）
 * 使用方式：靠近电台扬声器，或对着播放 CW 侧音的音源
 */
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { CwDecoderEngine } from '../common/CwDecoder';
import { I18n } from '../common/I18n';
import { QuickQsoSheet } from '../components/QuickQsoSheet';

@Component
export struct CwDecoderPage {
  @State running: boolean = false;
  @State statusText: string = '未开始';
  @State decoded: string = '';
  @State freq: number = 700;
  @State level: number = 0;
  @State wpm: number = 0;
  @State keyDown: boolean = false;
  private engine: CwDecoderEngine | null = null;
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
      this.statusText = '未获得麦克风权限';
      return;
    }
    this.engine = new CwDecoderEngine(this.freq);
    this.engine.onText((delta: string) => {
      this.decoded += delta;
      if (this.decoded.length > 1500) {
        this.decoded = this.decoded.slice(this.decoded.length - 1000);
      }
    });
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
        this.statusText = '麦克风启动失败: ' + (e48k as Error).message;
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
      this.statusText = '麦克风启动失败: ' + (eStart as Error).message;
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
    this.statusText = this.downsample48 ? '监听中 · 麦克风（48k↓12k）' : '监听中…';
    this.uiTimer = setInterval(() => {
      if (this.engine !== null) {
        this.level = this.engine.getLevel();
        this.wpm = this.engine.getWpm();
        this.keyDown = this.engine.isKeyDown();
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
        this.statusText = '监听中 · 麦克风（48k↓12k）';
      }).catch((e: Error) => {
        this.statusText = '麦克风启动失败: ' + e.message;
      });
    }).catch((e: Error) => {
      this.statusText = '麦克风启动失败: ' + e.message;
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
    this.downsample48 = false;
    this.heardChunks = 0;
    this.micFallbackDone = false;
    this.statusText = '已停止';
  }

  private copyDecoded(): void {
    if (this.decoded === '') {
      this.toast('暂无解码内容');
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.decoded);
    pasteboard.getSystemPasteboard().setData(data).then(() => {
      this.toast('已复制到剪贴板');
    }).catch(() => {
      this.toast('复制失败');
    });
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
              .fontColor(this.running ? $r('app.color.success') : $r('app.color.text_tertiary'))
            Text(this.statusText)
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
              .layoutWeight(1)
            Text(this.wpm > 0 ? this.wpm.toString() + ' WPM' : '-- WPM')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.accent'))
          }
          .width('100%')

          // 电平条
          Row({ space: 8 }) {
            Text('信号')
              .fontSize(11).fontColor($r('app.color.text_tertiary'))
            Progress({ value: this.level, total: 100, type: ProgressType.Linear })
              .layoutWeight(1)
              .color(this.keyDown ? $r('app.color.success') : $r('app.color.accent'))
            Text(this.level.toString() + '%')
              .fontSize(11).fontColor($r('app.color.text_tertiary'))
              .width(38)
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 侧音频率 =====
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text('侧音频率')
              .fontSize(13).fontColor($r('app.color.text_secondary'))
            Text(this.freq.toString() + ' Hz')
              .fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
            Blank()
            Text('与电台差拍音调一致')
              .fontSize(10).fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          Slider({ value: this.freq, min: 400, max: 1000, step: 25 })
            .width('100%')
            .onChange((v: number) => {
              this.freq = Math.round(v / 25) * 25;
              if (this.engine !== null) {
                this.engine.setFreq(this.freq);
              }
            })
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 解码文本 =====
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text('📻 解码内容')
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
            Text('复制')
              .fontSize(12).fontColor($r('app.color.accent'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.accent') })
              .onClick(() => { this.copyDecoded(); })
            Text('清空')
              .fontSize(12).fontColor($r('app.color.danger'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .border({ width: 1, color: $r('app.color.danger') })
              .onClick(() => { this.decoded = ''; })
          }
          .width('100%')
          Scroll() {
            Column() {
              Text(this.decoded === '' ? '（等待信号…）' : this.decoded)
                .fontSize(18)
                .fontFamily('monospace')
                .fontColor(this.decoded === ''
                  ? $r('app.color.text_tertiary') : $r('app.color.accent_light2'))
                .width('100%')
                .textAlign(TextAlign.LEFT)
            }
          }
          .height(180)
          .width('100%')
          .align(Alignment.TopStart)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 开始/停止 =====
        if (this.running) {
          Button('⏹ 停止解码')
            .width('100%')
            .backgroundColor($r('app.color.danger'))
            .onClick(() => { this.stopDecode(); })
        } else {
          Button('🎙 开始解码')
            .width('100%')
            .backgroundColor($r('app.color.accent'))
            .onClick(() => { this.startDecode(); })
        }

        // ===== 使用说明 =====
        Column({ space: 6 }) {
          Text('💡 使用提示')
            .fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_secondary'))
          Text('· 将手机靠近电台扬声器，或用另一设备播放 CW 音频')
            .fontSize(11).fontColor($r('app.color.text_disabled'))
          Text('· 调整侧音频率使其与差拍音调一致，电平条出现明显起伏即已对准')
            .fontSize(11).fontColor($r('app.color.text_disabled'))
          Text('· 速度自适应（5~40 WPM），无需手动设定')
            .fontSize(11).fontColor($r('app.color.text_disabled'))
          Text('· 支持标准字符与 AR/KN/SK 等通信用语；无法识别的序列以 <..-> 显示')
            .fontSize(11).fontColor($r('app.color.text_disabled'))
          Text('· 可配合「摩斯电码训练器」页生成的音频进行练习')
            .fontSize(11).fontColor($r('app.color.text_disabled'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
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
  .title(I18n.t('title.cwdecoder'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
