/**
 * CW 多信号解码引擎（自动频率识别 + 多频道并行）
 * 输入：麦克风采集的 PCM S16LE 单声道 12000Hz 音频
 * 流程：
 *  1) 每 ~210ms 对最近 1024 样本做 Goertzel 频谱扫描（300~1300Hz，25Hz 步进），
 *     以中值为噪声底、局部峰值为候选，自动选出最多 4 个 CW 音调并持续跟踪频率漂移；
 *  2) 每个频道独立做 128 样本 Goertzel 包络、自适应阈值、点划定时与摩斯解码；
 *  3) UI 轮询 getChannels() 展示各频道频率/速度/电平和文本。
 */
import { morseChar } from './CwDecoder';

/** 单频道对外视图 */
export interface CwChannelInfo {
  id: number;
  freq: number;
  text: string;
  wpm: number;
  level: number;
  keyDown: boolean;
}

const SAMPLE_RATE = 12000;
/** 包络/定时块大小 */
const BLOCK_SIZE = 128;
const BLOCK_MS = BLOCK_SIZE / SAMPLE_RATE * 1000;
/** 频谱扫描窗口（≈85ms，频率分辨率 ~12Hz） */
const SCAN_WIN = 1024;
const SCAN_EVERY_BLOCKS = 20;
const SCAN_MIN = 300;
const SCAN_MAX = 1300;
const SCAN_STEP = 25;
/** UI 频谱条：扫描范围与步进（供页面绘制实时频谱） */
export const CW_SCAN_MIN = SCAN_MIN;
export const CW_SCAN_MAX = SCAN_MAX;
export const CW_SCAN_STEP = SCAN_STEP;
const MAX_CHANNELS = 4;
const MERGE_HZ = 45;
const DROP_MS = 12000;
const HISTORY_CAP = 8;

/** 单频道解码状态（与单频引擎同逻辑） */
class CwChannel {
  id: number = 0;
  freq: number = 700;
  lastSeenMs: number = 0;
  private coeff: number = 0;
  private env: number = 0;
  private noiseFloor: number = 0;
  private peakEnv: number = 0;
  private level: number = 0;
  private keyDown: boolean = false;
  private onBlocks: number = 0;
  private offBlocks: number = 0;
  private unitBlocks: number = 12;
  private elemHistory: number[] = [];
  private symbolBuf: string = '';
  private charEmitted: boolean = false;
  private wordEmitted: boolean = false;
  private textBuf: string = '';
  private warmBlocks: number = 0;
  private aboveCnt: number = 0;

  constructor(id: number, freq: number) {
    this.id = id;
    this.setFreq(freq);
  }

  setFreq(freq: number): void {
    this.freq = freq;
    const k = Math.round(BLOCK_SIZE * freq / SAMPLE_RATE);
    const w = 2 * Math.PI * k / BLOCK_SIZE;
    this.coeff = 2 * Math.cos(w);
  }

  getCoeff(): number {
    return this.coeff;
  }

  getLevel(): number {
    return this.level;
  }

  getWpm(): number {
    return Math.round(1200 / (this.unitBlocks * BLOCK_MS));
  }

  isKeyDown(): boolean {
    return this.keyDown;
  }

  getText(): string {
    return this.textBuf;
  }

  clearText(): void {
    this.textBuf = '';
    this.symbolBuf = '';
  }

  /** 处理一个 128 样本块的 Goertzel 功率 */
  processPower(p: number): void {
    // 快攻慢衰包络
    this.env = Math.max(p, this.env * 0.9);
    if (this.env < this.noiseFloor) {
      this.noiseFloor = this.noiseFloor * 0.7 + this.env * 0.3;
    } else {
      this.noiseFloor += (this.env - this.noiseFloor) * 0.0005;
    }
    if (this.env > this.peakEnv) {
      this.peakEnv = this.env;
    } else {
      this.peakEnv += (this.env - this.peakEnv) * 0.005;
    }
    // 预热：仅估计噪声底/峰值
    if (this.warmBlocks < 30) {
      this.warmBlocks++;
      this.noiseFloor = this.warmBlocks === 1 ? this.env : this.noiseFloor * 0.8 + this.env * 0.2;
      this.peakEnv = Math.max(this.peakEnv, this.env);
      return;
    }
    const snr = this.peakEnv - this.noiseFloor;
    if (snr <= 0) {
      return;
    }
    const onTh = this.noiseFloor + snr * 0.55;
    const offTh = this.noiseFloor + snr * 0.30;
    const gate = this.noiseFloor * 2.2 + 0.0005;
    this.level = Math.round(Math.max(0, Math.min(100, (this.env - this.noiseFloor) / snr * 100)));

    if (!this.keyDown) {
      this.offBlocks++;
      if (this.env > onTh && this.env > gate) {
        this.aboveCnt++;
      } else {
        this.aboveCnt = 0;
      }
      if (this.aboveCnt >= 2) {
        this.aboveCnt = 0;
        this.keyDown = true;
        this.onBlocks = 1;
        this.charEmitted = false;
        this.wordEmitted = false;
      } else {
        if (!this.charEmitted && this.symbolBuf !== '' && this.offBlocks >= this.unitBlocks * 2.6) {
          this.emitChar();
          this.charEmitted = true;
        }
        if (!this.wordEmitted && this.offBlocks >= this.unitBlocks * 7.0) {
          this.pushText(' ');
          this.wordEmitted = true;
        }
        if (this.offBlocks > 100000) {
          this.offBlocks = 100000;
        }
      }
    } else {
      this.onBlocks++;
      if (this.env < offTh) {
        this.keyDown = false;
        this.offBlocks = 1;
        this.charEmitted = false;
        this.wordEmitted = false;
        this.recordElement(this.onBlocks);
      }
    }
  }

  private recordElement(dur: number): void {
    const minDur = Math.max(2, this.unitBlocks * 0.35);
    const maxDur = this.unitBlocks * 5.2;
    if (dur < minDur || dur > maxDur) {
      return;
    }
    const isDit = dur < this.unitBlocks * 2;
    const ratio = dur / this.unitBlocks;
    if (isDit) {
      if (ratio < 0.55 || ratio > 1.7) {
        return;
      }
    } else {
      if (ratio < 2.3 || ratio > 4.6) {
        return;
      }
    }
    this.symbolBuf += isDit ? '.' : '-';
    if (this.symbolBuf.length > 12) {
      this.emitChar();
    }
    const estUnit = isDit ? dur : dur / 3;
    this.elemHistory.push(estUnit);
    if (this.elemHistory.length > HISTORY_CAP) {
      this.elemHistory.shift();
    }
    const sorted = this.elemHistory.slice().sort((a: number, b: number): number => a - b);
    const mid = Math.floor(sorted.length / 2);
    let unit: number;
    if (sorted.length % 2 === 0) {
      unit = (sorted[mid - 1] + sorted[mid]) / 2;
    } else {
      unit = sorted[mid];
    }
    this.unitBlocks = Math.max(2, Math.min(35, unit));
  }

  private emitChar(): void {
    const code = this.symbolBuf;
    this.symbolBuf = '';
    if (code === '') {
      return;
    }
    this.pushText(morseChar(code));
  }

  private pushText(delta: string): void {
    this.textBuf += delta;
    if (this.textBuf.length > 600) {
      this.textBuf = this.textBuf.slice(this.textBuf.length - 400);
    }
  }
}

export class CwMultiDecoderEngine {
  private carry: number[] = [];
  private scanBuf: number[] = [];
  private channels: CwChannel[] = [];
  private nextId: number = 1;
  private blockCount: number = 0;
  private scanFreqs: number[] = [];
  private scanCoeffs: number[] = [];
  private hann: Float32Array = new Float32Array(0);
  /** 最新频谱（各扫描频点相对噪声底的 dB，0~100），供 UI 实时绘制 */
  private spectrum: number[] = [];

  constructor() {
    for (let f = SCAN_MIN; f <= SCAN_MAX; f += SCAN_STEP) {
      this.scanFreqs.push(f);
      const k = Math.round(SCAN_WIN * f / SAMPLE_RATE);
      const w = 2 * Math.PI * k / SCAN_WIN;
      this.scanCoeffs.push(2 * Math.cos(w));
    }
    this.hann = new Float32Array(SCAN_WIN);
    for (let i = 0; i < SCAN_WIN; i++) {
      this.hann[i] = 0.5 - 0.5 * Math.cos(2 * Math.PI * i / (SCAN_WIN - 1));
    }
  }

  /** 喂入 PCM S16LE 音频数据（12kHz 单声道） */
  feed(buf: ArrayBuffer): void {
    const int16 = new Int16Array(buf);
    for (let i = 0; i < int16.length; i++) {
      const v = int16[i] / 32768;
      this.carry.push(v);
      this.scanBuf.push(v);
    }
    let off = 0;
    while (this.carry.length - off >= BLOCK_SIZE) {
      const block = new Float32Array(BLOCK_SIZE);
      for (let i = 0; i < BLOCK_SIZE; i++) {
        block[i] = this.carry[off + i];
      }
      off += BLOCK_SIZE;
      this.processBlock(block);
    }
    if (off > 0) {
      this.carry = this.carry.slice(off);
    }
    if (this.scanBuf.length > SCAN_WIN * 2) {
      this.scanBuf.splice(0, this.scanBuf.length - SCAN_WIN);
    }
    if (this.carry.length > BLOCK_SIZE * 32) {
      this.carry.splice(0, this.carry.length - BLOCK_SIZE);
    }
  }

  private processBlock(block: Float32Array): void {
    const now = Date.now();
    for (const ch of this.channels) {
      ch.processPower(this.goertzelPower(block, ch.getCoeff()));
    }
    this.blockCount++;
    if (this.blockCount % SCAN_EVERY_BLOCKS === 1) {
      this.scanSpectrum(now);
    }
  }

  /** 自动识别当前存在的 CW 音调并维护频道表 */
  private scanSpectrum(now: number): void {
    if (this.scanBuf.length < SCAN_WIN) {
      return;
    }
    const off = this.scanBuf.length - SCAN_WIN;
    const n = this.scanFreqs.length;
    const db: number[] = [];
    for (let f = 0; f < n; f++) {
      let s1 = 0;
      let s2 = 0;
      const coeff = this.scanCoeffs[f];
      for (let i = 0; i < SCAN_WIN; i++) {
        const x = this.scanBuf[off + i] * this.hann[i];
        const s0 = x + coeff * s1 - s2;
        s2 = s1;
        s1 = s0;
      }
      const p = s1 * s1 + s2 * s2 - coeff * s1 * s2;
      db.push(10 * Math.log10(p + 1e-9));
    }
    // 噪声底 = 中值
    const sortedDb = db.slice().sort((a: number, b: number): number => a - b);
    const noise = sortedDb[Math.floor(sortedDb.length / 2)];
    // 相对噪声底的频谱（dB→0~100），与上一帧平滑避免闪烁
    const spec: number[] = [];
    for (let i = 0; i < n; i++) {
      const v = Math.max(0, Math.min(100, db[i] - noise));
      const prev = this.spectrum.length === n ? this.spectrum[i] : v;
      spec.push(prev * 0.55 + v * 0.45);
    }
    this.spectrum = spec;
    // 局部峰值候选
    const cand: number[] = [];
    for (let i = 1; i < n - 1; i++) {
      if (db[i] > db[i - 1] && db[i] >= db[i + 1] && db[i] > noise + 9) {
        cand.push(i);
      }
    }
    cand.sort((a: number, b: number): number => db[b] - db[a]);
    const picked: number[] = [];
    for (const idx of cand) {
      if (picked.length >= MAX_CHANNELS) {
        break;
      }
      const f = this.scanFreqs[idx];
      let ok = true;
      for (const pf of picked) {
        if (Math.abs(pf - f) < 100) {
          ok = false;
          break;
        }
      }
      if (ok) {
        picked.push(f);
      }
    }
    // 合并到已有频道（±45Hz 视为同一信号，跟踪频率漂移）
    for (const f of picked) {
      let hit: CwChannel | null = null;
      for (const ch of this.channels) {
        if (Math.abs(ch.freq - f) <= MERGE_HZ) {
          hit = ch;
          break;
        }
      }
      if (hit !== null) {
        hit.setFreq(f);
        hit.lastSeenMs = now;
      } else if (this.channels.length < MAX_CHANNELS) {
        const ch = new CwChannel(this.nextId, f);
        ch.lastSeenMs = now;
        this.nextId++;
        this.channels.push(ch);
      } else {
        // 频道已满：替换最久未出现的频道
        let oldest: CwChannel | null = null;
        for (const ch of this.channels) {
          if (oldest === null || ch.lastSeenMs < oldest.lastSeenMs) {
            oldest = ch;
          }
        }
        if (oldest !== null && now - oldest.lastSeenMs > 3000) {
          oldest.setFreq(f);
          oldest.lastSeenMs = now;
        }
      }
    }
    // 移除长时间无信号频道（文本随频道一起释放）
    this.channels = this.channels.filter((ch: CwChannel): boolean => {
      return now - ch.lastSeenMs <= DROP_MS;
    });
  }

  private goertzelPower(block: Float32Array, coeff: number): number {
    let s1 = 0;
    let s2 = 0;
    for (let i = 0; i < block.length; i++) {
      const s0 = block[i] + coeff * s1 - s2;
      s2 = s1;
      s1 = s0;
    }
    return s1 * s1 + s2 * s2 - coeff * s1 * s2;
  }

  /** 当前各频道（按频率升序） */
  getChannels(): CwChannelInfo[] {
    const list: CwChannelInfo[] = [];
    const sorted = this.channels.slice().sort((a: CwChannel, b: CwChannel): number => a.freq - b.freq);
    for (const ch of sorted) {
      const info: CwChannelInfo = {
        id: ch.id,
        freq: ch.freq,
        text: ch.getText(),
        wpm: ch.getWpm(),
        level: ch.getLevel(),
        keyDown: ch.isKeyDown()
      };
      list.push(info);
    }
    return list;
  }

  /** 清空所有频道的解码文本 */
  clearTexts(): void {
    for (const ch of this.channels) {
      ch.clearText();
    }
  }

  /** 最新实时频谱（相对噪声底 0~100，约每 210ms 更新） */
  getSpectrum(): number[] {
    return this.spectrum;
  }
}
