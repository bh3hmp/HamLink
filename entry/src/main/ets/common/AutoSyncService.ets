/**
 * AutoSyncService — 应用内定时云同步调度器
 *
 * 受系统后台任务限制，本调度器在应用进程存活期间按设定间隔执行同步：
 * 每分钟检查一次是否到达同步间隔；到点后将全部本地 QSO 上传到
 * LoTW / QRZ / ClubLog / Wavelog / eQSL 中已配置的平台。
 *
 * 间隔与开关保存在 Preferences（hamlink_settings）：
 *   auto_sync_enabled / auto_sync_interval_min / last_auto_sync
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DbService } from './DbService';
import { SyncService, SyncResult, SyncQsoItem, SyncStationInfo } from './SyncService';
import { QsoAnalyzer, QsoFull } from './QsoAnalyzer';
import { LocationService } from './LocationService';
import { lookupDxcc } from './DxccDatabase';


export class AutoSyncService {
  private static timerId: number = -1;
  private static ctx: common.UIAbilityContext | null = null;
  private static running: boolean = false;

  /** 应用启动时调用 */
  static async start(ctx: common.UIAbilityContext): Promise<void> {
    AutoSyncService.ctx = ctx;
    await AutoSyncService.refresh(ctx);
  }

  /** 停止计时器（应用销毁时调用） */
  static stop(): void {
    if (AutoSyncService.timerId >= 0) {
      clearInterval(AutoSyncService.timerId);
      AutoSyncService.timerId = -1;
    }
  }

  /** 配置变更后重启计时器 */
  static async refresh(ctx?: common.UIAbilityContext): Promise<void> {
    if (ctx !== undefined) {
      AutoSyncService.ctx = ctx;
    }
    AutoSyncService.stop();
    const c = AutoSyncService.ctx;
    if (c === null) {
      return;
    }
    try {
      const cfg = await SyncService.loadConfig(c);
      if (!cfg.autoSyncEnabled) {
        return;
      }
      AutoSyncService.timerId = setInterval(() => {
        AutoSyncService.tick();
      }, 60000);
      await AutoSyncService.tick();
    } catch (_e) {
      // 读取配置失败时不启动定时同步
    }
  }

  /** 本地 QSO → LoTW 签名上传条目 */
  private static buildLotwQsos(all: QsoFull[]): SyncQsoItem[] {
    const qsos: SyncQsoItem[] = [];
    for (const q of all) {
      let date = q.qsoDate;
      if (q.qsoDate.length === 8) {
        date = q.qsoDate.substring(0, 4) + '-' + q.qsoDate.substring(4, 6) + '-' + q.qsoDate.substring(6, 8);
      }
      let time = q.timeOn;
      if (q.timeOn.length === 6) {
        time = q.timeOn.substring(0, 2) + ':' + q.timeOn.substring(2, 4) + ':' + q.timeOn.substring(4, 6);
      }
      qsos.push({
        call: q.callsign,
        band: q.band || 'Other',
        mode: q.mode,
        freq: q.freq.toFixed(3),
        date: date,
        time: time
      });
    }
    return qsos;
  }

  /** 每分钟检查一次是否到达同步时间 */
  private static async tick(): Promise<void> {
    const c = AutoSyncService.ctx;
    if (c === null || AutoSyncService.running) {
      return;
    }
    try {
      const cfg = await SyncService.loadConfig(c);
      if (!cfg.autoSyncEnabled) {
        return;
      }
      const p = await preferences.getPreferences(c, 'hamlink_settings');
      const last = p.getSync('last_auto_sync', 0) as number;
      const intervalMin = cfg.autoSyncIntervalMin > 0 ? cfg.autoSyncIntervalMin : 60;
      if (Date.now() - last < intervalMin * 60000) {
        return;
      }
      AutoSyncService.running = true;
      const all = await DbService.loadAllQsos(c);
      if (all.length > 0) {
        const adif = QsoAnalyzer.buildAdifEnhanced(all);
        // LoTW 有证书时签名上传（与手动同步一致）；否则仅下载确认
        let qsos: SyncQsoItem[] | undefined = undefined;
        let station: SyncStationInfo | undefined = undefined;
        if (cfg.lotwP12 !== '') {
          try {
            const homeGrid = await LocationService.getHomeGrid(c);
            const userCall = cfg.lotwUser.trim().toUpperCase();
            const callSign = userCall !== '' ? userCall : 'MYCALL';
            const ent = lookupDxcc(callSign);
            station = {
              callsign: callSign,
              dxcc: ent !== null ? ent.cqZone : 0,
              grid: homeGrid,
              ituZone: ent !== null ? ent.ituZone : 0,
              cqZone: ent !== null ? ent.cqZone : 0
            };
            qsos = AutoSyncService.buildLotwQsos(all);
          } catch (_eQ) {
            qsos = undefined;
            station = undefined;
          }
        }
        const results = await SyncService.syncAll(cfg, adif, qsos, station);
        if (results.some((r: SyncResult) => r.success)) {
          await DbService.clearPendingSync(c);
        }
      }
      await p.put('last_auto_sync', Date.now());
      await p.flush();
    } catch (_e) {
      // 自动同步失败保持静默，下次间隔继续尝试
    } finally {
      AutoSyncService.running = false;
    }
  }
}
