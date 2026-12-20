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
/** 包络帧（样本数）：16 样本 ≈ 1.33ms，提供更精细的元素定时 */
const FRAME = 16;
const FRAME_MS = FRAME / SAMPLE_RATE * 1000;
/** 正交解调后单极点低通系数：噪声带宽约 36Hz，显著窄于整块 Goertzel */
const LPF_ALPHA = 0.016;
/** 预热帧数（≈0.5s），仅估计噪声底/峰值 */
const WARM_FRAMES = 450;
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

/** 单频道解码状态：正交解调 + 窄带低通 + 帧级定时 */
class CwChannel {
  id: number = 0;
  freq: number = 700;
  lastSeenMs: number = 0;
  /** 当前解调中心频率 */
  private hz: number = 0;
  /** 本振（复数旋转器） */
  private oscC: number = 1;
  private oscS: number = 0;
  private rotC: number = 1;
  private rotS: number = 0;
  private oscCnt: number = 0;
  /** I/Q 低通状态 */
  private iL: number = 0;
  private qL: number = 0;
  private frameCnt: number = 0;
  private env: number = 0;
  private noiseFloor: number = 0;
  private peakEnv: number = 0;
  private level: number = 0;
  private keyDown: boolean = false;
  private onFrames: number = 0;
  private offFrames: number = 0;
  /** 单位长度（帧）默认 96 帧 ≈ 128ms ≈ 9 WPM */
  private unitFrames: number = 96;
  private unitValid: boolean = false;
  private elemHistory: number[] = [];
  private symbolBuf: string = '';
  private charEmitted: boolean = false;
  private wordEmitted: boolean = false;
  private textBuf: string = '';
  private warmFrames: number = 0;
  private aboveCnt: number = 0;

  constructor(id: number, freq: number) {
    this.id = id;
    this.setFreq(freq);
  }

  setFreq(freq: number): void {
    this.freq = freq;
    if (Math.abs(freq - this.hz) < 0.01) {
      return;
    }
    this.hz = freq;
    const w = 2 * Math.PI * freq / SAMPLE_RATE;
    this.rotC = Math.cos(w);
    this.rotS = Math.sin(w);
  }

  getLevel(): number {
    return this.level;
  }

  getWpm(): number {
    return Math.round(1200 / (this.unitFrames * FRAME_MS));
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

  /** 处理一段原始样本：正交解调 → 窄带低通 → 1.33ms 帧级包络 */
  processBlock(block: Float32Array): void {
    for (let i = 0; i < block.length; i++) {
      const x = block[i];
      // 混频到基带（正交下变频）
      const mixI = x * this.oscC;
      const mixQ = x * this.oscS;
      this.iL += (mixI - this.iL) * LPF_ALPHA;
      this.qL += (mixQ - this.qL) * LPF_ALPHA;
      // 本振旋转
      const nc = this.oscC * this.rotC - this.oscS * this.rotS;
      const ns = this.oscS * this.rotC + this.oscC * this.rotS;
      this.oscC = nc;
      this.oscS = ns;
      this.oscCnt++;
      if (this.oscCnt >= 8192) {
        this.oscCnt = 0;
        const mag = Math.sqrt(this.oscC * this.oscC + this.oscS * this.oscS);
        if (mag > 0) {
          this.oscC /= mag;
          this.oscS /= mag;
        }
      }
      this.frameCnt++;
      if (this.frameCnt >= FRAME) {
        this.frameCnt = 0;
        this.processFrame(Math.sqrt(this.iL * this.iL + this.qL * this.qL));
      }
    }
  }

  /** 处理一个包络帧（1.33ms） */
  private processFrame(p: number): void {
    // 快攻慢衰包络（帧率 750Hz，时间常数约 20ms）
    this.env = Math.max(p, this.env * 0.87);
    if (this.env < this.noiseFloor) {
      this.noiseFloor = this.noiseFloor * 0.97 + this.env * 0.03;
    } else {
      this.noiseFloor += (this.env - this.noiseFloor) * 0.00008;
    }
    if (this.env > this.peakEnv) {
      this.peakEnv = this.env;
    } else {
      // 缓慢回落，适应 QSB 衰落
      this.peakEnv = this.peakEnv * 0.9997 + this.env * 0.0003;
    }
    // 预热：仅估计噪声底/峰值
    if (this.warmFrames < WARM_FRAMES) {
      this.warmFrames++;
      this.noiseFloor = this.warmFrames === 1 ? this.env : this.noiseFloor * 0.995 + this.env * 0.005;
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
      this.offFrames++;
      if (this.env > onTh && this.env > gate) {
        this.aboveCnt++;
      } else {
        this.aboveCnt = 0;
      }
      // 2 帧确认（≈2.7ms）抑制脉冲噪声
      if (this.aboveCnt >= 2) {
        this.aboveCnt = 0;
        this.keyDown = true;
        this.onFrames = 1;
        this.charEmitted = false;
        this.wordEmitted = false;
      } else {
        if (!this.charEmitted && this.symbolBuf !== '' && this.offFrames >= this.unitFrames * 2.2) {
          this.emitChar();
          this.charEmitted = true;
        }
        if (!this.wordEmitted && this.offFrames >= this.unitFrames * 5.5) {
          this.pushText(' ');
          this.wordEmitted = true;
        }
        if (this.offFrames > 100000) {
          this.offFrames = 100000;
        }
      }
    } else {
      this.onFrames++;
      if (this.env < offTh) {
        this.keyDown = false;
        this.offFrames = 1;
        this.charEmitted = false;
        this.wordEmitted = false;
        this.recordElement(this.onFrames);
      }
    }
  }

  private recordElement(dur: number): void {
    // 粗过滤：4ms 以下脉冲/超过 930ms 的异常
    if (dur < 3 || dur > 700) {
      return;
    }
    this.elemHistory.push(dur);
    if (this.elemHistory.length > 12) {
      this.elemHistory.shift();
    }
    // 自举：先用最近 4 个元素中最短簇确定单位长度（跳过此段，避免单位未收敛时误判）
    if (this.elemHistory.length < 4) {
      return;
    }
    const sorted = this.elemHistory.slice().sort((a: number, b: number): number => a - b);
    const k = Math.min(3, sorted.length);
    const shortMed = sorted[Math.floor((k - 1) / 2)];
    if (!this.unitValid) {
      this.unitFrames = shortMed;
      this.unitValid = true;
    } else {
      this.unitFrames = this.unitFrames * 0.7 + shortMed * 0.3;
    }
    this.unitFrames = Math.max(8, Math.min(240, this.unitFrames));
    // 判定点划（点 = 1 单位，划 = 3 单位，宽窗口抗噪声）
    const ratio = dur / this.unitFrames;
    const isDit = ratio < 1.95;
    if (isDit) {
      if (ratio < 0.35 || ratio > 1.85) {
        return;
      }
    } else {
      if (ratio < 2.2 || ratio > 4.6) {
        return;
      }
    }
    this.symbolBuf += isDit ? '.' : '-';
    if (this.symbolBuf.length > 12) {
      this.emitChar();
    }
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
      ch.processBlock(block);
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
    // 局部峰值候选（阈值放宽到噪声底 +6dB，提升弱信号发现能力）
    const cand: number[] = [];
    for (let i = 1; i < n - 1; i++) {
      if (db[i] > db[i - 1] && db[i] >= db[i + 1] && db[i] > noise + 6) {
        cand.push(i);
      }
    }
    // 按 ±1 频点能量和排序：真实音调比单点毛刺更"胖"
    const energy = new Map<number, number>();
    for (const i of cand) {
      const l = i > 0 ? db[i - 1] : db[i];
      const r = i < n - 1 ? db[i + 1] : db[i];
      energy.set(i, db[i] + (l + r) * 0.5);
    }
    cand.sort((a: number, b: number): number => (energy.get(b) ?? 0) - (energy.get(a) ?? 0));
    const picked: number[] = [];
    for (const idx of cand) {
      if (picked.length >= MAX_CHANNELS) {
        break;
      }
      // 抛物线插值细化峰值频率（±半步以内）
      const dl = db[idx - 1];
      const dr = db[idx + 1];
      const den = dl - 2 * db[idx] + dr;
      let delta = 0;
      if (Math.abs(den) > 1e-6) {
        delta = Math.max(-0.5, Math.min(0.5, 0.5 * (dl - dr) / den));
      }
      const f = Math.round(this.scanFreqs[idx] + delta * SCAN_STEP);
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
        // 平滑跟踪，避免 25Hz 步进抖动
        hit.setFreq(Math.round(hit.freq * 0.5 + f * 0.5));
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
