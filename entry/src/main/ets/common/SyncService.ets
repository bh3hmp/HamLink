/**
 * SyncService — 四路日志云同步统一管理
 * LoTW（ARRL Logbook of the World）: .p12 签名上传 + 下载确认状态
 * QRZ Logbook: ADIF 上传 + 确认状态查询
 * ClubLog: PUT ADIF 上传
 * Wavelog: POST ADIF 上传（自建日志系统）
 *
 * 非敏感配置存 preferences: hamlink_settings；
 * 密码/API Key/.p12 证书等敏感凭据经 SecureStore 存入系统关键资产（AssetStore Kit）
 */
import { httpGet, httpPostJson, httpPut } from './HttpUtil';
import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { lotwGetCertInfo, lotwSignTq8 } from 'libft8.so';
import { SecureStore } from './SecureStore';
import { I18n } from './I18n';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 手动统计子串出现次数（大小写不敏感） */
function countSubstring(text: string, sub: string): number {
  if (sub.length === 0) return 0;
  const lowerText = text.toLowerCase();
  const lowerSub = sub.toLowerCase();
  let count = 0;
  let idx = lowerText.indexOf(lowerSub);
  while (idx >= 0) {
    count++;
    idx = lowerText.indexOf(lowerSub, idx + lowerSub.length);
  }
  return count;
}

export interface SyncConfig {
  lotwUser: string;
  lotwPass: string;
  lotwP12: string;       // .p12 文件 base64（持久化，可多次使用）
  lotwP12Pass: string;   // .p12 密码
  qrzKey: string;
  clublogEmail: string;
  clublogPass: string;
  clublogCallsign: string;
  clublogApi: string;
  wavelogUrl: string;
  wavelogKey: string;
  wavelogProfile: string;
  eqslUser: string;      // eQSL.cc 用户名（呼号）
  eqslPass: string;      // eQSL.cc 密码
  autoSyncEnabled: boolean;      // 定时自动同步
  autoSyncIntervalMin: number;   // 自动同步间隔（分钟）
  realtimeClublog: boolean;      // 保存 QSO 后实时上传 ClubLog
    realtimeWavelog: boolean;      // 保存 QSO 后实时上传 Wavelog
    enableLotw: boolean;           // 一键同步包含 LoTW
    enableQrz: boolean;            // 一键同步包含 QRZ
    enableClublog: boolean;        // 一键同步包含 ClubLog
    enableWavelog: boolean;        // 一键同步包含 Wavelog
    enableEqsl: boolean;           // 一键同步包含 eQSL
    lotwSinceYears: number;        // LoTW 下载范围（年，0 = 全部）
  }

/** Wavelog qso 接口响应 */
interface WavelogQsoResp {
  status?: string;
  reason?: string;
  adif_count?: number;
  adif_errors?: number;
  messages?: string[];
}

/** Wavelog qso 请求体 */
interface WavelogQsoReq {
  key: string;
  type: string;
  string: string;
  station_profile_id: number;
}

/** Wavelog get_contacts_adif 请求体 */
interface WavelogExportReq {
  key: string;
  station_id: number;
  fetchfromid: number;
  output_format: string;
  limit: number;
}

/** Wavelog get_contacts_adif 响应 */
interface WavelogExportResp {
  status?: string;
  reason?: string;
  lastfetchedid?: number;
  exported_qsos?: number;
  adif?: string;
}

/** LoTW 下载结果 */
export interface LotwDownloadResult {
  success: boolean;
  message: string;
  adif: string;
  count: number;
}

/** Wavelog 站点档案 */
export interface WavelogStation {
  id: number;
  name: string;
  callsign: string;
  grid: string;
}

/** Wavelog station_info 原始条目 */
interface WavelogStationRaw {
  station_id?: number | string;
  station_profile_name?: string;
  station_callsign?: string;
  station_gridsquare?: string;
}

/** Wavelog 站点列表结果 */
export interface WavelogStationsResult {
  success: boolean;
  message: string;
  stations: WavelogStation[];
}

/** Wavelog 下载结果 */
export interface WavelogDownloadResult {
  success: boolean;
  message: string;
  count: number;
  adif: string;
  lastId: number;
}

export interface SyncResult {
  success: boolean;
  message: string;
  count: number;
}

export interface SyncCertInfo {
  valid: boolean;
  callsign: string;
  validTo: string;
  error: string;
}

interface SyncCertInfoRaw {
  valid: boolean;
  callsign: string;
  validFrom: string;
  validTo: string;
  error?: string;
}

export interface SyncStationInfo {
  callsign: string;
  dxcc: number;
  grid: string;
  ituZone: number;
  cqZone: number;
}

export interface SyncQsoItem {
  call: string;
  band: string;
  mode: string;
  freq: string;
  date: string;
  time: string;
}

export class SyncService {

  /** 加载全部同步配置（敏感凭据走 SecureStore/关键资产，非敏感项留 Preferences） */
  static async loadConfig(ctx: common.UIAbilityContext): Promise<SyncConfig> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    return {
      lotwUser: p.getSync('lotw_user', '') as string,
      lotwPass: await SecureStore.get(ctx, 'lotw_pass'),
      lotwP12: await SecureStore.get(ctx, 'lotw_p12'),
      lotwP12Pass: await SecureStore.get(ctx, 'lotw_p12_pass'),
      qrzKey: await SecureStore.get(ctx, 'qrz_key'),
      clublogEmail: p.getSync('clublog_email', '') as string,
      clublogPass: await SecureStore.get(ctx, 'clublog_pass'),
      clublogCallsign: p.getSync('clublog_callsign', '') as string,
      clublogApi: await SecureStore.get(ctx, 'clublog_api'),
      wavelogUrl: p.getSync('wavelog_url', '') as string,
      wavelogKey: await SecureStore.get(ctx, 'wavelog_key'),
      wavelogProfile: p.getSync('wavelog_profile', '') as string,
      eqslUser: p.getSync('eqsl_user', '') as string,
      eqslPass: await SecureStore.get(ctx, 'eqsl_pass'),
        autoSyncEnabled: p.getSync('auto_sync_enabled', false) as boolean,
        autoSyncIntervalMin: p.getSync('auto_sync_interval_min', 60) as number,
        realtimeClublog: p.getSync('realtime_clublog', false) as boolean,
        realtimeWavelog: p.getSync('realtime_wavelog', false) as boolean,
        enableLotw: p.getSync('enable_lotw', true) as boolean,
        enableQrz: p.getSync('enable_qrz', true) as boolean,
        enableClublog: p.getSync('enable_clublog', true) as boolean,
        enableWavelog: p.getSync('enable_wavelog', true) as boolean,
        enableEqsl: p.getSync('enable_eqsl', true) as boolean,
        lotwSinceYears: p.getSync('lotw_since_years', 0) as number,
    };
  }

  /** 保存全部同步配置（敏感凭据写入关键资产，成功后清除明文） */
  static async saveConfig(ctx: common.UIAbilityContext, cfg: SyncConfig): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('lotw_user', cfg.lotwUser);
    await p.put('clublog_email', cfg.clublogEmail);
    await p.put('clublog_callsign', cfg.clublogCallsign);
    await p.put('wavelog_url', cfg.wavelogUrl);
    await p.put('wavelog_profile', cfg.wavelogProfile);
    await p.put('eqsl_user', cfg.eqslUser);
    await p.put('auto_sync_enabled', cfg.autoSyncEnabled);
    await p.put('auto_sync_interval_min', cfg.autoSyncIntervalMin);
    await p.put('realtime_clublog', cfg.realtimeClublog);
       await p.put('realtime_wavelog', cfg.realtimeWavelog);
       await p.put('enable_lotw', cfg.enableLotw);
       await p.put('enable_qrz', cfg.enableQrz);
       await p.put('enable_clublog', cfg.enableClublog);
       await p.put('enable_wavelog', cfg.enableWavelog);
       await p.put('enable_eqsl', cfg.enableEqsl);
       await p.put('lotw_since_years', cfg.lotwSinceYears);
    await p.flush();
    await SecureStore.put(ctx, 'lotw_pass', cfg.lotwPass);
    await SecureStore.put(ctx, 'lotw_p12', cfg.lotwP12);
    await SecureStore.put(ctx, 'lotw_p12_pass', cfg.lotwP12Pass);
    await SecureStore.put(ctx, 'qrz_key', cfg.qrzKey);
    await SecureStore.put(ctx, 'clublog_pass', cfg.clublogPass);
    await SecureStore.put(ctx, 'clublog_api', cfg.clublogApi);
    await SecureStore.put(ctx, 'wavelog_key', cfg.wavelogKey);
    await SecureStore.put(ctx, 'eqsl_pass', cfg.eqslPass);
  }

  /**
   * LoTW — 下载 QSL 确认数据
   * 返回 ADIF 格式的确认记录，可在本地比对 QSL 状态
   */
  static async lotwDownloadConfirmations(user: string, pass: string): Promise<SyncResult> {
    if (user === '' || pass === '') {
      return { success: false, message: I18n.t('sync.lotw_credentials_missing'), count: 0 };
    }
    const url = `https://lotw.arrl.org/lotwuser/lotwreport.adi?login=${encodeURIComponent(user)}` +
      `&password=${encodeURIComponent(pass)}&qso_query=1&qso_qsl=yes&qso_qslsince=2000-01-01`;
    try {
      const resp = await httpGet(url, 30000);
      const count = countSubstring(resp, '<eor>');
      return { success: true, message: I18n.t('sync.lotw_confirm_prefix') + count + I18n.t('sync.lotw_confirm_suffix'), count };
    } catch (e) {
      return { success: false, message: I18n.t('sync.lotw_download_fail') + (e as Error).message, count: 0 };
    }
  }

  /**
   * LoTW — 验证 .p12 证书信息
   * 返回呼号和有效期，用于在 UI 上确认证书已导入
   */
  static lotwVerifyCert(p12Base64: string, password: string): SyncCertInfo {
    if (p12Base64 === '') {
      return { valid: false, callsign: '', validTo: '', error: I18n.t('sync.p12_missing') };
    }
    try {
      const json = lotwGetCertInfo(p12Base64, password);
      const info = JSON.parse(json) as SyncCertInfoRaw;
      return {
        valid: info.valid,
        callsign: info.callsign || '',
        validTo: info.validTo || '',
        error: info.valid ? '' : (info.error || I18n.t('sync.parse_fail'))
      };
    } catch (e) {
      return { valid: false, callsign: '', validTo: '', error: (e as Error).message };
    }
  }

  /**
   * LoTW — 签名并上传 QSO
   * 使用 .p12 证书对每条 QSO 进行 RSA SHA-1 签名，
   * 生成 TQ8 文件，gzip 压缩后 multipart 上传到 lotw.arrl.org
   */
  static async lotwSignAndUpload(
    p12Base64: string,
    password: string,
    station: SyncStationInfo,
    qsos: SyncQsoItem[]
  ): Promise<SyncResult> {
    if (p12Base64 === '') {
      return { success: false, message: I18n.t('sync.p12_cert_missing'), count: 0 };
    }
    if (qsos.length === 0) {
      return { success: false, message: I18n.t('sync.no_qsos'), count: 0 };
    }

    // 1. 调用原生层签名生成 TQ8
    const stationJson = JSON.stringify(station);
    const qsosJson = JSON.stringify(qsos);
    let tq8Base64: string;
    try {
      tq8Base64 = lotwSignTq8(p12Base64, password, stationJson, qsosJson);
    } catch (e) {
      return { success: false, message: I18n.t('sync.sign_fail') + (e as Error).message, count: 0 };
    }
    if (tq8Base64 === '') {
      return { success: false, message: I18n.t('sync.sign_fail_p12_pass'), count: 0 };
    }

    // 2. Base64 解码为二进制
    const tq8Bytes = SyncService.base64ToBytes(tq8Base64);

    // 3. 构造 multipart/form-data 上传
    const boundary = '----HamLinkBoundary' + Date.now().toString();
    const headerPart = `--${boundary}\r\n` +
      `Content-Disposition: form-data; name="upfile"; filename="hamlink.tq8"\r\n` +
      `Content-Type: application/octet-stream\r\n\r\n`;
    const footerPart = `\r\n--${boundary}--\r\n`;

    const headerBytes = new Uint8Array(SyncService.stringToBytes(headerPart));
    const footerBytes = new Uint8Array(SyncService.stringToBytes(footerPart));
    const bodyBytes = new Uint8Array(headerBytes.length + tq8Bytes.length + footerBytes.length);
    bodyBytes.set(headerBytes, 0);
    bodyBytes.set(tq8Bytes, headerBytes.length);
    bodyBytes.set(footerBytes, headerBytes.length + tq8Bytes.length);

    // 4. POST 上传到 LoTW
    try {
      const resp = await new Promise<string>((resolve, reject) => {
        const client = http.createHttp();
        client.request('https://lotw.arrl.org/lotw/upload', {
          method: http.RequestMethod.POST,
          header: { 'Content-Type': `multipart/form-data; boundary=${boundary}` },
          extraData: bodyBytes.buffer as ArrayBuffer,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 30000,
          readTimeout: 60000
        }).then((r: http.HttpResponse) => {
          client.destroy();
          resolve(typeof r.result === 'string' ? r.result : r.responseCode.toString());
        }).catch((err: object) => {
          client.destroy();
          reject(new Error((err as Error).message));
        });
      });

      if (resp.includes('Upload successful') || resp.includes('success') || resp.includes('uploaded')) {
        return { success: true, message: I18n.t('sync.lotw_upload_ok_prefix') + qsos.length + I18n.t('sync.lotw_upload_ok_suffix'), count: qsos.length };
      }
      // LoTW 有时会返回 HTML 页面，检查是否包含错误信息
      if (resp.includes('error') || resp.includes('Error')) {
        return { success: false, message: I18n.t('sync.lotw_error_resp') + resp.substring(0, 200), count: 0 };
      }
      return { success: true, message: 'LoTW' + I18n.t('sync.upload_done_mid') + qsos.length + I18n.t('sync.lotw_done_mid') + resp.substring(0, 100), count: qsos.length };
    } catch (e) {
      return { success: false, message: I18n.t('sync.lotw_upload_fail') + (e as Error).message, count: 0 };
    }
  }

  /** Base64 字符串 → Uint8Array */
  private static base64ToBytes(b64: string): Uint8Array {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    const lookup: number[] = new Array(128).fill(-1);
    for (let i = 0; i < chars.length; i++) {
      lookup[chars.charCodeAt(i)] = i;
    }
    // 去除空白和 padding
    const clean = b64.replace(/[^A-Za-z0-9+/]/g, '');
    const len = Math.floor(clean.length * 3 / 4);
    const bytes = new Uint8Array(len);
    let idx = 0;
    for (let i = 0; i < clean.length; i += 4) {
      const c0 = lookup[clean.charCodeAt(i)] || 0;
      const c1 = lookup[clean.charCodeAt(i + 1)] || 0;
      const c2 = lookup[clean.charCodeAt(i + 2)] || 0;
      const c3 = lookup[clean.charCodeAt(i + 3)] || 0;
      bytes[idx++] = (c0 << 2) | (c1 >> 4);
      if (idx < len) bytes[idx++] = ((c1 & 15) << 4) | (c2 >> 2);
      if (idx < len) bytes[idx++] = ((c2 & 3) << 6) | c3;
    }
    return bytes;
  }

  /** 字符串 → Uint8Array（UTF-8） */
  private static stringToBytes(str: string): number[] {
    const bytes: number[] = [];
    for (let i = 0; i < str.length; i++) {
      const c = str.charCodeAt(i);
      if (c < 128) {
        bytes.push(c);
      } else if (c < 2048) {
        bytes.push(192 | (c >> 6));
        bytes.push(128 | (c & 63));
      } else {
        bytes.push(224 | (c >> 12));
        bytes.push(128 | ((c >> 6) & 63));
        bytes.push(128 | (c & 63));
      }
    }
    return bytes;
  }

  /**
   * QRZ Logbook — 上传 ADIF
   * API: https://logbook.qrz.com/api.php
   * POST: KEY=api_key&ACTION=INSERT&ADIF=adif_data
   */
  static async qrzUpload(apiKey: string, adif: string): Promise<SyncResult> {
    if (apiKey === '') {
      return { success: false, message: I18n.t('sync.qrz_key_missing'), count: 0 };
    }
    const body = JSON.stringify({
      KEY: apiKey,
      ACTION: 'INSERT',
      ADIF: adif
    });
    try {
      const resp = await httpPostJson('https://logbook.qrz.com/api.php', body);
      if (resp.includes('RESULT=OK') || resp.includes('OK')) {
        const count = countSubstring(adif, '<eor>');
        return { success: true, message: 'QRZ' + I18n.t('sync.upload_ok_mid') + count + I18n.t('sync.upload_ok_suffix'), count };
      }
      return { success: false, message: I18n.t('sync.qrz_resp') + resp.substring(0, 200), count: 0 };
    } catch (e) {
      return { success: false, message: I18n.t('sync.qrz_upload_fail') + (e as Error).message, count: 0 };
    }
  }

  /**
   * ClubLog — PUT ADIF 上传
   * PUT https://clublog.org/putlogs.php?email=xxx&password=xxx&callsign=xxx&api=xxx
   * Body: ADIF 文本
   */
  static async clublogUpload(email: string, pass: string, callsign: string, api: string, adif: string): Promise<SyncResult> {
    if (email === '' || callsign === '') {
      return { success: false, message: I18n.t('sync.clublog_credentials_missing'), count: 0 };
    }
    const url = `https://clublog.org/putlogs.php?email=${encodeURIComponent(email)}` +
      `&password=${encodeURIComponent(pass)}` +
      `&callsign=${encodeURIComponent(callsign)}` +
      `&api=${encodeURIComponent(api)}`;
    try {
      const resp = await httpPut(url, adif);
      if (resp.includes('OK') || resp.includes('ok') || resp.includes('logged')) {
        const count = countSubstring(adif, '<eor>');
        return { success: true, message: 'ClubLog' + I18n.t('sync.upload_ok_mid') + count + I18n.t('sync.upload_ok_suffix'), count };
      }
      return { success: false, message: I18n.t('sync.clublog_resp') + resp.substring(0, 200), count: 0 };
    } catch (e) {
      return { success: false, message: I18n.t('sync.clublog_upload_fail') + (e as Error).message, count: 0 };
    }
  }

  /**
   * Wavelog — POST ADIF 上传
   * POST {base_url}/index.php/api/qso
   * Body JSON: { key, type: "adif", string: adif_data, station_profile_id? }
   */
  static async wavelogUpload(url: string, key: string, profile: string, adif: string): Promise<SyncResult> {
    const baseUrl = url.trim().replace(/\/+$/, '');
    if (baseUrl === '' || key === '') {
      return { success: false, message: I18n.t('sync.wavelog_credentials_missing'), count: 0 };
    }
    // Wavelog 官方 API 要求 station_profile_id 必填（须属于该 API Key 用户）
    const profileId = profile.trim();
    if (profileId === '' || isNaN(parseInt(profileId, 10))) {
      return { success: false, message: I18n.t('sync.wavelog_profile_required'), count: 0 };
    }
    // 安全校验：API Key 随请求体传输，禁止明文 HTTP，避免凭据被窃听
    if (!baseUrl.toLowerCase().startsWith('https://')) {
      return { success: false, message: I18n.t('sync.wavelog_https_required'), count: 0 };
    }
    const body: WavelogQsoReq = {
      key: key,
      type: 'adif',
      string: adif,
      station_profile_id: parseInt(profileId, 10)
    };
    const fallbackCount = countSubstring(adif, '<eor>');
    try {
      const resp = await httpPostJson(baseUrl + '/index.php/api/qso', JSON.stringify(body), 60000);
      let status = '';
      let adifCount = fallbackCount;
      let adifErrors = 0;
      try {
        const j = JSON.parse(resp) as WavelogQsoResp;
        if (typeof j.status === 'string') {
          status = j.status;
        }
        if (typeof j.adif_count === 'number') {
          adifCount = j.adif_count;
        }
        if (typeof j.adif_errors === 'number') {
          adifErrors = j.adif_errors;
        }
        if (status === 'failed') {
          const reason = typeof j.reason === 'string' ? j.reason : 'failed';
          return { success: false, message: I18n.t('sync.wavelog_upload_fail') + reason, count: 0 };
        }
        if (status === 'abort') {
          const msgs = Array.isArray(j.messages) ? j.messages : [];
          const detail = msgs.length > 0 ? msgs[msgs.length - 1] : 'abort';
          return { success: false, message: I18n.t('sync.wavelog_upload_fail') + detail, count: 0 };
        }
      } catch (_e) {
        // 非 JSON 响应按成功处理（兼容旧版本）
      }
      const warn = adifErrors > 0 ? ' (' + I18n.t('sync.wavelog_errors_prefix') + adifErrors + ')' : '';
      return { success: true, message: 'Wavelog' + I18n.t('sync.upload_ok_mid') + adifCount + I18n.t('sync.upload_ok_suffix') + warn, count: adifCount };
    } catch (e) {
      return { success: false, message: I18n.t('sync.wavelog_upload_fail') + (e as Error).message, count: 0 };
    }
  }

  /**
   * LoTW — 下载确认记录（ADIF 原文，供分块导入）
   * 参数 since 为 qso_qslsince（默认 2000-01-01）
   */
  static async lotwDownloadAdif(user: string, pass: string, since: string = '2000-01-01'): Promise<LotwDownloadResult> {
    if (user === '' || pass === '') {
      return { success: false, message: I18n.t('sync.lotw_credentials_missing'), adif: '', count: 0 };
    }
    const url = 'https://lotw.arrl.org/lotwuser/lotwreport.adi?login=' + encodeURIComponent(user) +
      '&password=' + encodeURIComponent(pass) + '&qso_query=1&qso_qsl=yes&qso_qsldetail=yes' +
      '&qso_qslsince=' + encodeURIComponent(since);
    try {
      const resp = await httpGet(url, 60000);
      const count = countSubstring(resp, '<eor>');
      return { success: true, message: I18n.t('sync.lotw_confirm_prefix') + count + I18n.t('sync.lotw_confirm_suffix'), adif: resp, count };
    } catch (e) {
      return { success: false, message: I18n.t('sync.lotw_download_fail') + (e as Error).message, adif: '', count: 0 };
    }
  }
  /**
   * Wavelog — 获取 API Key 下的站点档案（官方 GET api/station_info/<key>）
   * 用于设置页测试连接后下拉选择 station_profile_id
   */
  static async wavelogStations(url: string, key: string): Promise<WavelogStationsResult> {
    const baseUrl = url.trim().replace(/\/+$/, '');
    if (baseUrl === '' || key.trim() === '') {
      return { success: false, message: I18n.t('sync.wavelog_credentials_missing'), stations: [] };
    }
    if (!baseUrl.toLowerCase().startsWith('https://')) {
      return { success: false, message: I18n.t('sync.wavelog_https_required'), stations: [] };
    }
    try {
      const resp = await httpGet(baseUrl + '/index.php/api/station_info/' + encodeURIComponent(key.trim()), 30000);
      hilog.info(0x0000, 'HamLink', '[Wavelog] station_info resp len=%{public}d', resp.length);
      const raw = JSON.parse(resp) as WavelogStationRaw[];
      const out: WavelogStation[] = [];
      if (Array.isArray(raw)) {
        for (const r of raw) {
          if (r.station_id === undefined || r.station_id === null) {
            continue;
          }
          const idNum = typeof r.station_id === 'number' ? r.station_id : parseInt(String(r.station_id), 10);
          if (isNaN(idNum)) {
            continue;
          }
          out.push({
            id: idNum,
            name: typeof r.station_profile_name === 'string' ? r.station_profile_name : '',
            callsign: typeof r.station_callsign === 'string' ? r.station_callsign : '',
            grid: typeof r.station_gridsquare === 'string' ? r.station_gridsquare : ''
          });
        }
      } else {
        hilog.warn(0x0000, 'HamLink', '[Wavelog] station_info not array: %{public}s', resp.substring(0, Math.min(200, resp.length)));
      }
      hilog.info(0x0000, 'HamLink', '[Wavelog] station_info parsed=%{public}d', out.length);
      return { success: true, message: 'Wavelog', stations: out };
    } catch (e) {
      return { success: false, message: I18n.t('sync.wavelog_test_fail') + (e as Error).message, stations: [] };
    }
  }

  /**
   * Wavelog — 按官方 get_contacts_adif API 增量下载 ADIF
   * POST {base}/index.php/api/get_contacts_adif  { key, station_id, fetchfromid, output_format: 'adif' }
   * 返回 lastfetchedid 供下次增量拉取
   */
  static async wavelogDownload(url: string, key: string, stationId: string, fromId: number): Promise<WavelogDownloadResult> {
    const baseUrl = url.trim().replace(/\/+$/, '');
    if (baseUrl === '' || key === '') {
      return { success: false, message: I18n.t('sync.wavelog_credentials_missing'), count: 0, adif: '', lastId: fromId };
    }
    const sid = parseInt(stationId.trim(), 10);
    if (stationId.trim() === '' || isNaN(sid)) {
      return { success: false, message: I18n.t('sync.wavelog_profile_required'), count: 0, adif: '', lastId: fromId };
    }
    if (!baseUrl.toLowerCase().startsWith('https://')) {
      return { success: false, message: I18n.t('sync.wavelog_https_required'), count: 0, adif: '', lastId: fromId };
    }
    const body: WavelogExportReq = {
      key: key,
      station_id: sid,
      fetchfromid: fromId,
      output_format: 'adif',
      limit: 5000
    };
    try {
      const resp = await httpPostJson(baseUrl + '/index.php/api/get_contacts_adif', JSON.stringify(body), 60000);
      const j = JSON.parse(resp) as WavelogExportResp;
      if (typeof j.status === 'string' && j.status !== 'successful') {
        const reason = typeof j.reason === 'string' ? j.reason : j.status;
        return { success: false, message: I18n.t('sync.wavelog_dl_fail') + reason, count: 0, adif: '', lastId: fromId };
      }
      const adif = typeof j.adif === 'string' ? j.adif : '';
      const exported = typeof j.exported_qsos === 'number' ? j.exported_qsos : 0;
      const lastId = typeof j.lastfetchedid === 'number' ? j.lastfetchedid : fromId;
      if (exported <= 0 || adif === '') {
        return { success: true, message: I18n.t('sync.wavelog_dl_none'), count: 0, adif: '', lastId: lastId };
      }
      return { success: true, message: 'Wavelog' + I18n.t('sync.wavelog_dl_ok_mid') + exported, count: exported, adif: adif, lastId: lastId };
    } catch (e) {
      return { success: false, message: I18n.t('sync.wavelog_dl_fail') + (e as Error).message, count: 0, adif: '', lastId: fromId };
    }
  }
  /**
   * eQSL.cc — 下载收件箱中的 eQSL 确认记录
   * 返回 ADIF 格式的已确认 QSL
   */
  static async eqslDownloadInbox(user: string, pass: string): Promise<SyncResult> {
    if (user === '' || pass === '') {
      return { success: false, message: I18n.t('sync.eqsl_credentials_missing'), count: 0 };
    }
    const url = 'https://www.eQSL.cc/qslcard/DownloadInBox.cfm?UserName=' + encodeURIComponent(user) +
      '&Password=' + encodeURIComponent(pass) + '&RcvdSince=2000-01-01';
    try {
      const resp = await httpGet(url, 30000);
      const count = countSubstring(resp, '<eor>');
      return { success: true, message: I18n.t('sync.eqsl_inbox_prefix') + count + I18n.t('sync.eqsl_inbox_suffix'), count };
    } catch (e) {
      return { success: false, message: I18n.t('sync.eqsl_download_fail') + (e as Error).message, count: 0 };
    }
  }

  /**
   * eQSL.cc — 上传 QSO 到 Outbox（批量上传 ADIF）
   * 使用 HTTP POST 表单上传
   */
  static async eqslUploadOutbox(user: string, pass: string, adif: string): Promise<SyncResult> {
    if (user === '' || pass === '') {
      return { success: false, message: I18n.t('sync.eqsl_credentials_missing'), count: 0 };
    }
    const url = 'https://www.eQSL.cc/qslcard/UploadADIF.cfm';
    try {
      // eQSL UploadADIF 需要 multipart/form-data
      // 构造表单数据
      const boundary = '----HamLink' + Date.now().toString();
      const body = '--' + boundary + '\r\n' +
        'Content-Disposition: form-data; name="LoginName"\r\n\r\n' +
        user + '\r\n' +
        '--' + boundary + '\r\n' +
        'Content-Disposition: form-data; name="LoginPassword"\r\n\r\n' +
        pass + '\r\n' +
        '--' + boundary + '\r\n' +
        'Content-Disposition: form-data; name="ADIFData"\r\n\r\n' +
        adif + '\r\n' +
        '--' + boundary + '--\r\n';

      // 使用 http.createHttp 发送 POST
      const httpRequest = http.createHttp();
      const resp = await httpRequest.request(url, {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': 'multipart/form-data; boundary=' + boundary },
        extraData: body,
        connectTimeout: 30000,
        readTimeout: 30000
      });
      httpRequest.destroy();

      const respStr = typeof resp.result === 'string' ? resp.result : '';
      const count = countSubstring(adif, '<eor>');
      // eQSL 返回 "Result: 123 records were processed"
      if (respStr.indexOf('Result:') >= 0 || respStr.indexOf('records') >= 0) {
        return { success: true, message: 'eQSL' + I18n.t('sync.upload_ok_mid') + count + I18n.t('sync.upload_ok_suffix'), count };
      }
      return { success: true, message: 'eQSL' + I18n.t('sync.upload_done_mid') + count + I18n.t('sync.upload_ok_suffix'), count };
    } catch (e) {
      return { success: false, message: I18n.t('sync.eqsl_upload_fail') + (e as Error).message, count: 0 };
    }
  }

  /**
   * 一键全部同步 — 按顺序上传到所有已配置的平台
   * LoTW：有 .p12 时签名上传，否则只下载确认
   * eQSL：上传 ADIF 到 Outbox + 下载 Inbox 确认
   */
  static async syncAll(cfg: SyncConfig, adif: string, qsos?: SyncQsoItem[], station?: SyncStationInfo): Promise<SyncResult[]> {
    const results: SyncResult[] = [];
      // QRZ（受开关控制）
      if (cfg.enableQrz && cfg.qrzKey !== '') {
        results.push(await SyncService.qrzUpload(cfg.qrzKey, adif));
      }
      // ClubLog（受开关控制）
      if (cfg.enableClublog && cfg.clublogEmail !== '' && cfg.clublogCallsign !== '') {
        results.push(await SyncService.clublogUpload(cfg.clublogEmail, cfg.clublogPass, cfg.clublogCallsign, cfg.clublogApi, adif));
      }
      // Wavelog（受开关控制）
      if (cfg.enableWavelog && cfg.wavelogUrl !== '' && cfg.wavelogKey !== '') {
        results.push(await SyncService.wavelogUpload(cfg.wavelogUrl, cfg.wavelogKey, cfg.wavelogProfile, adif));
      }
      // eQSL（受开关控制）— 上传 + 下载确认
      if (cfg.enableEqsl && cfg.eqslUser !== '' && cfg.eqslPass !== '') {
        results.push(await SyncService.eqslUploadOutbox(cfg.eqslUser, cfg.eqslPass, adif));
        results.push(await SyncService.eqslDownloadInbox(cfg.eqslUser, cfg.eqslPass));
      }
      // LoTW（受开关控制）— 有 .p12 证书时签名上传，否则仅下载确认
      if (cfg.enableLotw && cfg.lotwP12 !== '' && qsos !== undefined && qsos.length > 0 && station !== undefined) {
        results.push(await SyncService.lotwSignAndUpload(cfg.lotwP12, cfg.lotwP12Pass, station, qsos));
      } else if (cfg.enableLotw && cfg.lotwUser !== '' && cfg.lotwPass !== '') {
        results.push(await SyncService.lotwDownloadConfirmations(cfg.lotwUser, cfg.lotwPass));
      }
    return results;
  }
}
