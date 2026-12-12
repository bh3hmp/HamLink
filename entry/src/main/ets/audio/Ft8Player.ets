/**
 * FT8 音频播放器：以流式方式播放原生层生成的 PCM 波形（S16LE / 单声道）
 * 默认 12kHz；若设备不支持 12kHz 渲染，则自动回退到 48kHz（4 倍上采样）
 * 支持 abort() 中断当前播放（用于「停止发射」立即停声）
 */
import { audio } from '@kit.AudioKit';

const RATE_LOW: number = 12000;
const RATE_HIGH: number = 48000;

export class Ft8Player {
  private renderer: audio.AudioRenderer | null = null;
  private busy: boolean = false;
  private aborted: boolean = false;
  private rate: number = RATE_LOW;

  private async createRenderer(rate: number): Promise<audio.AudioRenderer> {
    const opts: audio.AudioRendererOptions = {
      streamInfo: {
        samplingRate: rate,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      rendererInfo: {
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      }
    };
    return await audio.createAudioRenderer(opts);
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }

  /** 12kHz s16le → 48kHz：4 倍零阶保持上采样 */
  private expand4(pcm: ArrayBuffer): ArrayBuffer {
    const src = new Int16Array(pcm);
    const out = new Int16Array(src.length * 4);
    for (let i = 0; i < src.length; i++) {
      const v = src[i];
      const b = i * 4;
      out[b] = v;
      out[b + 1] = v;
      out[b + 2] = v;
      out[b + 3] = v;
    }
    return out.buffer;
  }

  /** 创建并启动渲染器，返回实际采样率与（可能重采样后的）PCM */
  private async openRenderer(pcm: ArrayBuffer): Promise<void> {
    // 优先 12kHz 原生播放
    let r: audio.AudioRenderer | null = null;
    try {
      r = await this.createRenderer(RATE_LOW);
      this.renderer = r;
      this.rate = RATE_LOW;
      await r.start();
      return;
    } catch (_e12k) {
      if (r !== null) {
        try {
          await r.release();
        } catch (_eRel) {
          // 忽略释放错误
        }
      }
      this.renderer = null;
    }
    // 回退 48kHz + 4 倍上采样
    const r48 = await this.createRenderer(RATE_HIGH);
    this.renderer = r48;
    this.rate = RATE_HIGH;
    await r48.start();
  }

  /** 播放一段完整的 FT8 波形（s16le / 单声道 / 12kHz 源） */
  async play(pcm: ArrayBuffer): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.aborted = false;
    let data: ArrayBuffer = pcm;
    try {
      try {
        await this.openRenderer(pcm);
        if (this.rate === RATE_HIGH) {
          data = this.expand4(pcm);
        }
      } catch (e) {
        throw e as Error;
      }
      const r = this.renderer as audio.AudioRenderer;
      const total = data.byteLength;
      let offset: number = 0;
      // 拉模式：渲染器请求数据时按序填充 PCM，剩余空间填 0（静音）
      r.on('writeData', (buf: ArrayBuffer) => {
        const dst = new Uint8Array(buf);
        const avail: number = total - offset;
        const copy: number = Math.min(dst.length, avail);
        if (copy > 0) {
          dst.set(new Uint8Array(data, offset, copy));
        }
        for (let i = copy; i < dst.length; i++) {
          dst[i] = 0;
        }
        offset += copy;
        return audio.AudioDataCallbackResult.VALID;
      });
      const durationMs = total / 2 / this.rate * 1000;
      const startAt = Date.now();
      // 等待缓冲区播完（可被 abort 打断）
      while (true) {
        const elapsed = Date.now() - startAt;
        const remain = durationMs - elapsed + 300;
        if (this.aborted || remain <= 0) {
          break;
        }
        await this.sleep(Math.min(100, remain));
      }
      try {
        await r.stop();
      } catch (_eStop) {
        // 已停止时忽略
      }
      r.off('writeData');
    } finally {
      this.busy = false;
    }
  }

  /** 中断当前播放（play 的等待循环退出并立即停声） */
  async abort(): Promise<void> {
    this.aborted = true;
    if (this.renderer !== null) {
      try {
        await this.renderer.stop();
      } catch (e) {
        // 未在播放时忽略
      }
    }
  }

  async release(): Promise<void> {
    if (this.renderer !== null) {
      await this.renderer.release();
      this.renderer = null;
    }
  }
}
