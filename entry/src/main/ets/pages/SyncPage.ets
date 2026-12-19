import { Theme } from '../common/Theme';
/**
 * 五路云同步页（v0.5.1 增强）
 * LoTW / QRZ Logbook / ClubLog / Wavelog / eQSL 统一配置与同步
 * 配置持久化存储，支持单独同步和一键全部同步
 */
import { SyncService, SyncConfig, SyncResult, SyncQsoItem, SyncStationInfo, WavelogDownloadResult, WavelogStation } from '../common/SyncService';
import { AdifImporter } from '../common/AdifImporter';
import { preferences } from '@kit.ArkData';
import { QsoAnalyzer } from '../common/QsoAnalyzer';
import { DbService } from '../common/DbService';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LocationService } from '../common/LocationService';
import { lookupDxcc } from '../common/DxccDatabase';
import { I18n } from '../common/I18n';

@Component
export struct SyncPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State cfg: SyncConfig = {
    lotwUser: '', lotwPass: '', lotwP12: '', lotwP12Pass: '',
    qrzKey: '',
    clublogEmail: '', clublogPass: '', clublogCallsign: '', clublogApi: '',
    wavelogUrl: '', wavelogKey: '', wavelogProfile: '',
    eqslUser: '', eqslPass: '',
    autoSyncEnabled: false, autoSyncIntervalMin: 60,
    realtimeClublog: false, realtimeWavelog: false,
    enableLotw: true, enableQrz: true, enableClublog: true, enableWavelog: true, enableEqsl: true,
    lotwSinceYears: 0
  };
  @State syncing: boolean = false;
  @State results: SyncResult[] = [];
  @State totalQso: number = 0;
  @State showLotw: boolean = false;
  @State showQrz: boolean = false;
  @State showClublog: boolean = false;
  @State showWavelog: boolean = false;
  @State wlStations: WavelogStation[] = [];
  @State wlTesting: boolean = false;
  @State wlTested: boolean = false;
  @State showEqsl: boolean = false;
  @State certInfo: string = '';
  @State p12Loaded: boolean = false;

  aboutToAppear(): void {
    this.loadConfig();
    this.countQsos();
  }

  private async loadConfig(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.cfg = await SyncService.loadConfig(ctx);
    this.p12Loaded = this.cfg.lotwP12 !== '';
    if (this.p12Loaded && this.cfg.lotwP12Pass !== '') {
      this.verifyCert();
    }
  }

  private async saveConfig(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('sync.config_saved') });
  }

  private async countQsos(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const all = await DbService.loadAllQsos(ctx);
      this.totalQso = all.length;
    } catch (_e) {
      this.totalQso = 0;
    }
  }

  /** 从数据库加载全部 QSO 并生成 ADIF */
  /** LoTW 下载范围 → 选项索引 */
  private lotwRangeIndex(): number {
    const y = this.cfg.lotwSinceYears;
    if (y === 1) return 1;
    if (y === 3) return 2;
    if (y === 5) return 3;
    return 0;
  }

  /** LoTW 下载范围显示文案 */
  private lotwRangeLabel(): string {
    const opts = [I18n.t('sync.range_all'), I18n.t('sync.range_1y'), I18n.t('sync.range_3y'), I18n.t('sync.range_5y')];
    return opts[this.lotwRangeIndex()];
  }

  /** LoTW qso_qslsince 起始日期（YYYY-MM-DD） */
  private lotwSinceDate(): string {
    const yrs = this.cfg.lotwSinceYears;
    if (yrs <= 0) {
      return '2000-01-01';
    }
    const d = new Date();
    d.setFullYear(d.getFullYear() - yrs);
    const mm = (d.getMonth() + 1) < 10 ? '0' + (d.getMonth() + 1).toString() : (d.getMonth() + 1).toString();
    const dd = d.getDate() < 10 ? '0' + d.getDate().toString() : d.getDate().toString();
    return d.getFullYear().toString() + '-' + mm + '-' + dd;
  }

  /** 保存配置（开关切换时） */
  private async persistConfig(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
  }

  /** 同步完成后弹窗展示结果 */
  private showResultsDialog(): void {
    if (this.results.length === 0) {
      return;
    }
    const lines: string[] = [];
    let allOk = true;
    for (const r of this.results) {
      if (!r.success) {
        allOk = false;
      }
      lines.push((r.success ? '✓ ' : '✗ ') + r.message);
    }
    this.getUIContext().showAlertDialog({
      title: allOk ? I18n.t('sync.done_title') : I18n.t('sync.not_done_title'),
      message: lines.join('\n'),
      confirm: {
        value: I18n.t('common.confirm'),
        action: () => {
        }
      }
    });
  }
  private async loadAdif(): Promise<string> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const all = await DbService.loadAllQsos(ctx);
    return QsoAnalyzer.buildAdifEnhanced(all);
  }

  /** 一键全部同步 */
  private async syncAll(): Promise<void> {
    if (this.totalQso === 0) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sync.no_qso') });
      return;
    }
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      // 如果已导入 .p12，准备 LoTW 签名参数（传给 syncAll 统一处理，避免重复）
      let qsos: SyncQsoItem[] | undefined = undefined;
      let station: SyncStationInfo | undefined = undefined;
      if (this.cfg.lotwP12 !== '') {
        const homeGrid = await LocationService.getHomeGrid(ctx);
        const userCall = this.cfg.lotwUser.trim().toUpperCase();
        const callSign = userCall !== '' ? userCall : 'MYCALL';
        const ent = lookupDxcc(callSign);
        station = {
          callsign: callSign,
          dxcc: ent !== null ? ent.cqZone : 0,
          grid: homeGrid,
          ituZone: ent !== null ? ent.ituZone : 0,
          cqZone: ent !== null ? ent.cqZone : 0
        };
        qsos = await this.loadQsosForLotw();
      }
      // 统一调用 syncAll，内部会根据参数决定 LoTW 签名上传还是下载确认
      this.results = await SyncService.syncAll(this.cfg, adif, qsos, station);
    } catch (e) {
      this.results.push({ success: false, message: I18n.t('sync.sync_fail_prefix') + (e as Error).message, count: 0 });
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 单独同步 QRZ */
  private async syncQrzOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      this.results = [await SyncService.qrzUpload(this.cfg.qrzKey, adif)];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 单独同步 ClubLog */
  private async syncClublogOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      this.results = [await SyncService.clublogUpload(
        this.cfg.clublogEmail, this.cfg.clublogPass,
        this.cfg.clublogCallsign, this.cfg.clublogApi, adif)];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 单独同步 Wavelog */
  private async syncWavelogOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      this.results = [await SyncService.wavelogUpload(
        this.cfg.wavelogUrl, this.cfg.wavelogKey, this.cfg.wavelogProfile, adif)];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 当前选中站点在列表中的索引 */
  private wlStationIndex(): number {
    for (let i = 0; i < this.wlStations.length; i++) {
      if (this.wlStations[i].id.toString() === this.cfg.wavelogProfile) {
        return i;
      }
    }
    return 0;
  }

  /** 当前选中站点显示文案 */
  private wlStationLabel(): string {
    if (this.wlStations.length === 0) {
      return '';
    }
    const s = this.wlStations[this.wlStationIndex()];
    return s.name + ' · ' + s.callsign + (s.grid !== '' ? ' (' + s.grid + ')' : '');
  }

  /** 测试 Wavelog 连接并拉取站点档案 */
  private async testWavelog(): Promise<void> {
    if (this.wlTesting) {
      return;
    }
    this.wlTesting = true;
    this.wlStations = [];
    this.wlTested = false;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // 先保存 URL 和 API Key（Key 入系统安全存储）
    await SyncService.saveConfig(ctx, this.cfg);
    const r = await SyncService.wavelogStations(this.cfg.wavelogUrl, this.cfg.wavelogKey);
    if (!r.success) {
      this.wlTesting = false;
      this.getUIContext().getPromptAction().showToast({ message: r.message });
      return;
    }
    this.wlStations = r.stations;
    this.wlTested = true;
    this.wlTesting = false;
    this.getUIContext().getPromptAction().showToast({
      message: I18n.t('sync.wavelog_test_ok_prefix') + r.stations.length.toString() + I18n.t('sync.wavelog_test_ok_suffix')
    });
    // 已保存的 profile 不在列表中时自动选第一个
    if (r.stations.length > 0 && this.wlStationIndex() === 0 && this.cfg.wavelogProfile !== r.stations[0].id.toString()) {
      let matched = false;
      for (const s of r.stations) {
        if (s.id.toString() === this.cfg.wavelogProfile) {
          matched = true;
          break;
        }
      }
      if (!matched) {
        this.cfg.wavelogProfile = r.stations[0].id.toString();
        await this.saveWavelogSelection();
      }
    }
  }

  /** 保存站点档案选择 */
  private async saveWavelogSelection(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('set.saved') });
  }

  /** 从 Wavelog 下载（官方 get_contacts_adif 增量接口）并导入本地 */
  private async syncWavelogDownload(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const pref = await preferences.getPreferences(ctx, 'hamlink_settings');
      const saved = pref.getSync('wavelog_last_id', 0) as number;
      const fromId = typeof saved === 'number' ? saved : 0;
      const dl: WavelogDownloadResult = await SyncService.wavelogDownload(
        this.cfg.wavelogUrl, this.cfg.wavelogKey, this.cfg.wavelogProfile, fromId);
      if (!dl.success) {
        this.results = [{ success: false, message: dl.message, count: 0 }];
        this.syncing = false;
    this.showResultsDialog();
        return;
      }
      if (dl.adif === '') {
        this.results = [{ success: true, message: dl.message, count: 0 }];
        this.syncing = false;
    this.showResultsDialog();
        return;
      }
      const imp = await AdifImporter.importFromText(ctx, dl.adif);
      await pref.put('wavelog_last_id', dl.lastId);
      await pref.flush();
      const msg = dl.message + I18n.t('sync.wavelog_imported_prefix') + imp.imported +
        I18n.t('sync.wavelog_imported_mid') + imp.skipped;
      this.results = [{ success: true, message: msg, count: imp.imported }];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 单独同步 eQSL（上传 + 下载） */
  private async syncEqslOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      const results: SyncResult[] = [];
      results.push(await SyncService.eqslUploadOutbox(this.cfg.eqslUser, this.cfg.eqslPass, adif));
      results.push(await SyncService.eqslDownloadInbox(this.cfg.eqslUser, this.cfg.eqslPass));
      this.results = results;
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 单独下载 LoTW 确认（分块导入本地库） */
  private async syncLotwOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const dl = await SyncService.lotwDownloadAdif(this.cfg.lotwUser, this.cfg.lotwPass, this.lotwSinceDate());
      if (!dl.success) {
        this.results = [{ success: false, message: dl.message, count: 0 }];
      } else if (dl.adif === '') {
        this.results = [{ success: true, message: dl.message, count: 0 }];
      } else {
        // 分块导入（每块 200 条），避免大响应一次性解析卡顿
        const chunks = this.splitAdifChunks(dl.adif, 200);
        let imported = 0;
        let skipped = 0;
        for (const chunk of chunks) {
          const imp = await AdifImporter.importFromText(ctx, chunk);
          imported += imp.imported;
          skipped += imp.skipped;
        }
        this.results = [{
          success: true,
          message: dl.message + I18n.t('sync.wavelog_imported_prefix') + imported +
            I18n.t('sync.wavelog_imported_mid') + skipped,
          count: imported
        }];
      }
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 按 <EOR> 将 ADIF 文本切分为固定条数的块 */
  private splitAdifChunks(adif: string, perChunk: number): string[] {
    const normalized = adif.replace(new RegExp('<eor>', 'gi'), '<eor>');
    const parts = normalized.split('<eor>');
    const chunks: string[] = [];
    let cur = '';
    let cnt = 0;
    for (const p of parts) {
      if (p.trim() === '') {
        continue;
      }
      cur += p + '<eor>';
      cnt++;
      if (cnt >= perChunk) {
        chunks.push(cur);
        cur = '';
        cnt = 0;
      }
    }
    if (cur !== '') {
      chunks.push(cur);
    }
    return chunks;
  }

  /** 导入 .p12 证书文件 */
  private async importP12(): Promise<void> {
    try {
      const filePicker = new picker.DocumentViewPicker();
      const uris: string[] = await filePicker.select({
        maxSelectNumber: 1,
        fileSuffixFilters: ['.p12,.pfx']
      });
      if (uris.length === 0) return;
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const file = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file);
      // ArrayBuffer → base64
      this.cfg.lotwP12 = this.arrayBufferToBase64(buf);
      this.p12Loaded = true;
      this.getUIContext().getPromptAction().showToast({
        message: I18n.t('sync.p12_imported_prefix') + stat.size + I18n.t('sync.p12_imported_suffix')
      });
      // 自动验证证书
      this.verifyCert();
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sync.import_fail_prefix') + (e as Error).message });
    }
  }

  /** 验证 .p12 证书 */
  private verifyCert(): void {
    if (this.cfg.lotwP12 === '') {
      this.certInfo = I18n.t('sync.p12_required');
      return;
    }
    const r = SyncService.lotwVerifyCert(this.cfg.lotwP12, this.cfg.lotwP12Pass);
    if (r.valid) {
      this.certInfo = I18n.t('sync.cert_valid') + '\n' + I18n.t('sync.cert_callsign_prefix') + r.callsign +
        '\n' + I18n.t('sync.cert_valid_until_prefix') + r.validTo;
    } else {
      this.certInfo = r.error;
    }
  }

  /** LoTW 签名上传 */
  private async lotwSignUpload(): Promise<void> {
    if (this.totalQso === 0) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sync.no_qso') });
      return;
    }
    if (this.cfg.lotwP12 === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sync.p12_cert_required') });
      return;
    }
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);

    // 获取本台信息
    const homeGrid = await LocationService.getHomeGrid(ctx);
    const userCall = this.cfg.lotwUser.trim().toUpperCase() || 'MYCALL';
    const ent = lookupDxcc(userCall);
    const station: SyncStationInfo = {
      callsign: userCall,
      dxcc: ent !== null ? ent.cqZone : 0, // DXCC entity number 简化处理
      grid: homeGrid,
      ituZone: ent !== null ? ent.ituZone : 0,
      cqZone: ent !== null ? ent.cqZone : 0
    };

    // 加载 QSO 列表
    try {
      const qsos = await this.loadQsosForLotw();
      const result = await SyncService.lotwSignAndUpload(
        this.cfg.lotwP12, this.cfg.lotwP12Pass, station, qsos
      );
      this.results = [result];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
    this.showResultsDialog();
  }

  /** 加载 QSO 列表（LoTW 格式） */
  private async loadQsosForLotw(): Promise<SyncQsoItem[]> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const all = await DbService.loadAllQsos(ctx);
    const qsos: SyncQsoItem[] = [];
    for (const q of all) {
      // 转换日期格式 YYYYMMDD → YYYY-MM-DD
      let date = q.qsoDate;
      if (q.qsoDate.length === 8) {
        date = q.qsoDate.substring(0, 4) + '-' + q.qsoDate.substring(4, 6) + '-' + q.qsoDate.substring(6, 8);
      }
      // 转换时间格式 HHMMSS → HH:MM:SS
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

  /** ArrayBuffer → base64 */
  private arrayBufferToBase64(buf: ArrayBuffer): string {
    const bytes = new Uint8Array(buf);
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    let result = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const b0 = bytes[i];
      const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0;
      const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
      result += chars.charAt((b0 >> 2) & 63);
      result += chars.charAt(((b0 << 4) | (b1 >> 4)) & 63);
      result += (i + 1 < bytes.length) ? chars.charAt(((b1 << 2) | (b2 >> 6)) & 63) : '=';
      result += (i + 2 < bytes.length) ? chars.charAt(b2 & 63) : '=';
    }
    return result;
  }

  @Builder
  SyncButton(text: string, color: ResourceColor, action: () => void) {
    Button(text)
      .layoutWeight(1)
      .backgroundColor(color)
      .enabled(!this.syncing)
      .onClick(() => { action(); })
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Blank()
          Text(I18n.t('sync.local_count_prefix') + this.totalQso.toString() + I18n.t('sync.local_count_suffix')).fontSize(12).fontColor(Theme.color('text_secondary'))
        }
        .width('100%')

        // ===== 一键全部同步 =====
        Button(this.syncing ? I18n.t('sync.syncing') : I18n.t('sync.sync_all'))
          .width('100%')
          .height(48)
          .backgroundColor(Theme.color('accent'))
          .enabled(!this.syncing)
          .onClick(() => { this.syncAll(); })

        // ===== LoTW（.p12 签名上传 + 下载确认） =====
        Column({ space: 8 }) {
          Row() {
            Text(I18n.t('sync.lotw')).fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('success'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.cfg.enableLotw })
              .selectedColor(Theme.color('success'))
              .width(38).height(22)
              .onChange((on: boolean) => { this.cfg.enableLotw = on; this.persistConfig(); })
            Button(this.showLotw ? I18n.t('set.collapse') : I18n.t('set.expand'))
              .height(28).fontSize(12)
              .responseRegion({ x: 0, y: -6, width: '100%', height: 40 })
              .onClick(() => { this.showLotw = !this.showLotw; })
          }
          .width('100%')

          if (this.showLotw) {
            // .p12 证书导入
            Text(I18n.t('sync.lotw_cert_title')).fontSize(13).fontColor(Theme.color('text_primary'))
            Button(this.p12Loaded ? I18n.t('sync.p12_reimport') : I18n.t('sync.p12_import_btn'))
              .width('100%')
              .backgroundColor(this.p12Loaded ? Theme.color('success_strong') : Theme.color('fill_bg'))
              .onClick(() => { this.importP12(); })
            TextInput({ text: this.cfg.lotwP12Pass, placeholder: I18n.t('sync.p12_pass_ph') })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.lotwP12Pass = v; })
              .width('100%')
            Button(I18n.t('sync.verify_cert'))
              .width('100%')
              .backgroundColor(Theme.color('fill_bg'))
              .onClick(() => { this.verifyCert(); })
            if (this.certInfo !== '') {
              Text(this.certInfo).fontSize(12).fontColor(Theme.color('success')).width('100%')
            }

            Divider().color(Theme.color('border')).margin({ top: 4, bottom: 4 })

            // LoTW 账号（用于下载确认）
            Text(I18n.t('sync.lotw_account')).fontSize(13).fontColor(Theme.color('text_primary'))
            TextInput({ text: this.cfg.lotwUser, placeholder: I18n.t('sync.lotw_user_ph') })
              .onChange((v: string) => { this.cfg.lotwUser = v; })
              .width('100%')
            TextInput({ text: this.cfg.lotwPass, placeholder: I18n.t('sync.lotw_pass_ph') })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.lotwPass = v; })
              .width('100%')

            Row({ space: 8 }) {
              Text(I18n.t('sync.lotw_range'))
                .fontSize(12).fontColor(Theme.color('text_secondary')).width(80)
              Select([I18n.t('sync.range_all'), I18n.t('sync.range_1y'), I18n.t('sync.range_3y'), I18n.t('sync.range_5y')]
                .map((s: string): SelectOption => { return { value: s }; }))
                .selected(this.lotwRangeIndex())
                .value(this.lotwRangeLabel())
                .onSelect((idx: number) => {
                  const years: number[] = [0, 1, 3, 5];
                  this.cfg.lotwSinceYears = years[idx];
                  this.persistConfig();
                })
                .layoutWeight(1)
            }
            .width('100%')

            // 操作按钮
            this.SyncButton(I18n.t('sync.sign_upload'), Theme.color('success_strong'), () => { this.lotwSignUpload(); })
            this.SyncButton(I18n.t('sync.download_lotw'), Theme.color('success'), () => { this.syncLotwOnly(); })

            Text(I18n.t('sync.tqsl_hint'))
              .fontSize(10).fontColor(Theme.color('text_secondary'))
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== QRZ =====
        Column({ space: 8 }) {
          Row() {
            Text(I18n.t('sync.qrz')).fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('purple'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.cfg.enableQrz })
              .selectedColor(Theme.color('success'))
              .width(38).height(22)
              .onChange((on: boolean) => { this.cfg.enableQrz = on; this.persistConfig(); })
            Button(this.showQrz ? I18n.t('set.collapse') : I18n.t('set.expand'))
              .height(28).fontSize(12)
              .responseRegion({ x: 0, y: -6, width: '100%', height: 40 })
              .onClick(() => { this.showQrz = !this.showQrz; })
          }
          .width('100%')

          if (this.showQrz) {
            TextInput({ text: this.cfg.qrzKey, placeholder: I18n.t('sync.qrz_key_ph') })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.qrzKey = v; })
              .width('100%')
            Text(I18n.t('sync.qrz_key_hint'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            this.SyncButton(I18n.t('sync.upload_qrz'), Theme.color('purple'), () => { this.syncQrzOnly(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== ClubLog =====
        Column({ space: 8 }) {
          Row() {
            Text(I18n.t('sync.clublog')).fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('warning'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.cfg.enableClublog })
              .selectedColor(Theme.color('success'))
              .width(38).height(22)
              .onChange((on: boolean) => { this.cfg.enableClublog = on; this.persistConfig(); })
            Button(this.showClublog ? I18n.t('set.collapse') : I18n.t('set.expand'))
              .height(28).fontSize(12)
              .responseRegion({ x: 0, y: -6, width: '100%', height: 40 })
              .onClick(() => { this.showClublog = !this.showClublog; })
          }
          .width('100%')

          if (this.showClublog) {
            TextInput({ text: this.cfg.clublogCallsign, placeholder: I18n.t('log.callsign') })
              .onChange((v: string) => { this.cfg.clublogCallsign = v.toUpperCase(); })
              .width('100%')
            TextInput({ text: this.cfg.clublogEmail, placeholder: I18n.t('sync.clublog_email_ph') })
              .onChange((v: string) => { this.cfg.clublogEmail = v; })
              .width('100%')
            TextInput({ text: this.cfg.clublogPass, placeholder: I18n.t('sync.clublog_pass_ph') })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.clublogPass = v; })
              .width('100%')
            TextInput({ text: this.cfg.clublogApi, placeholder: I18n.t('sync.clublog_api_ph') })
              .onChange((v: string) => { this.cfg.clublogApi = v; })
              .width('100%')
            this.SyncButton(I18n.t('sync.upload_clublog'), Theme.color('warning'), () => { this.syncClublogOnly(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== Wavelog =====
        Column({ space: 8 }) {
          Row() {
            Text(I18n.t('sync.wavelog')).fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('danger'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.cfg.enableWavelog })
              .selectedColor(Theme.color('success'))
              .width(38).height(22)
              .onChange((on: boolean) => { this.cfg.enableWavelog = on; this.persistConfig(); })
            Button(this.showWavelog ? I18n.t('set.collapse') : I18n.t('set.expand'))
              .height(28).fontSize(12)
              .responseRegion({ x: 0, y: -6, width: '100%', height: 40 })
              .onClick(() => { this.showWavelog = !this.showWavelog; })
          }
          .width('100%')

          if (this.showWavelog) {
            TextInput({ text: this.cfg.wavelogUrl, placeholder: I18n.t('sync.wavelog_url_ph') })
              .onChange((v: string) => { this.cfg.wavelogUrl = v; })
              .width('100%')
            TextInput({ text: this.cfg.wavelogKey, placeholder: I18n.t('sync.wavelog_key_ph') })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.wavelogKey = v; })
              .width('100%')

            Row({ space: 8 }) {
              Button(this.wlTesting ? I18n.t('sync.syncing') : I18n.t('sync.wavelog_test_btn'))
                .height(34).fontSize(12)
                .backgroundColor(Theme.color('accent'))
                .layoutWeight(1)
                .enabled(!this.wlTesting)
                .onClick(() => { this.testWavelog(); })
            }
            .width('100%')

            if (this.wlStations.length > 0) {
              Row({ space: 8 }) {
                Text(I18n.t('sync.wavelog_station_pick'))
                  .fontSize(12).fontColor(Theme.color('text_secondary')).width(80)
                Select(this.wlStations.map((s: WavelogStation): SelectOption => {
                  return { value: s.name + ' · ' + s.callsign + (s.grid !== '' ? ' (' + s.grid + ')' : '') };
                }))
                  .selected(this.wlStationIndex())
                  .value(this.wlStationLabel())
                  .onSelect((idx: number) => {
                    this.cfg.wavelogProfile = this.wlStations[idx].id.toString();
                    this.saveWavelogSelection();
                  })
                  .layoutWeight(1)
              }
              .width('100%')
            } else if (this.wlTested) {
              Text(I18n.t('sync.wavelog_no_stations'))
                .fontSize(11).fontColor(Theme.color('warning'))
            } else {
              TextInput({ text: this.cfg.wavelogProfile, placeholder: I18n.t('sync.wavelog_profile_ph') })
                .type(InputType.Number)
                .onChange((v: string) => { this.cfg.wavelogProfile = v; })
                .width('100%')
            }

            this.SyncButton(I18n.t('sync.upload_wavelog'), Theme.color('danger'), () => { this.syncWavelogOnly(); })
            this.SyncButton(I18n.t('sync.wavelog_download_btn'), Theme.color('accent'), () => { this.syncWavelogDownload(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== eQSL =====
        Column({ space: 8 }) {
          Row() {
            Text('eQSL.cc').fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('purple_light'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.cfg.enableEqsl })
              .selectedColor(Theme.color('success'))
              .width(38).height(22)
              .onChange((on: boolean) => { this.cfg.enableEqsl = on; this.persistConfig(); })
            Button(this.showEqsl ? I18n.t('set.collapse') : I18n.t('set.expand'))
              .height(28).fontSize(12)
              .responseRegion({ x: 0, y: -6, width: '100%', height: 40 })
              .onClick(() => { this.showEqsl = !this.showEqsl; })
          }
          .width('100%')

          if (this.showEqsl) {
            TextInput({ text: this.cfg.eqslUser, placeholder: I18n.t('sync.eqsl_user_ph') })
              .onChange((v: string) => { this.cfg.eqslUser = v.toUpperCase(); })
              .width('100%')
            TextInput({ text: this.cfg.eqslPass, placeholder: I18n.t('sync.eqsl_pass_ph') })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.eqslPass = v; })
              .width('100%')
            Text(I18n.t('sync.eqsl_hint')).fontSize(10).fontColor(Theme.color('text_secondary'))
            this.SyncButton(I18n.t('sync.sync_eqsl'), Theme.color('purple_light'), () => { this.syncEqslOnly(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== 保存配置 =====
        Button(I18n.t('sync.save_all'))
          .width('100%')
          .onClick(() => { this.saveConfig(); })

        // ===== 同步结果 =====
        if (this.results.length > 0) {
          Column({ space: 6 }) {
            Text(I18n.t('sync.results')).fontSize(14).fontWeight(FontWeight.Bold)
            ForEach(this.results, (r: SyncResult, idx: number) => {
              Row({ space: 6 }) {
                SymbolGlyph(r.success ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.xmark_circle'))
                  .fontSize(15)
                  .fontColor([r.success ? Theme.color('success') : Theme.color('danger')])
                Text(r.message).fontSize(12)
                  .fontColor(r.success ? Theme.color('success') : Theme.color('danger'))
                  .layoutWeight(1)
              }
              .width('100%')
            }, (r: SyncResult, idx: number) => idx.toString())
          }
          .width('100%')
          .padding(12)
          .backgroundColor(Theme.color('card_bg'))
          .borderRadius(10)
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
export function SyncBuilder() {
  NavDestination() {
    SyncPage()
  }
  .title(I18n.t('title.sync'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
