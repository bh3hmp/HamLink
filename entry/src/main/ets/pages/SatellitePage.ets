import { Theme } from '../common/Theme';
/**
 * 卫星过境预报页（v0.4.5 新增）
 * 内置业余卫星列表，预测过境时间（AOS/LOS/最大仰角/方位）
 * 显示卫星频段信息（上下行频率/模式）
 */
import { SatelliteService, Satellite, SatellitePass, DopplerResult, SatellitePosition } from '../common/SatelliteService';
import { SatReminderService } from '../common/SatReminderService';
import { LocationService } from '../common/LocationService';
import { gridToLatLng } from '../common/GridLocator';
import { RadioManager } from '../common/RadioManager';
import { CatService, RadioMode } from '../common/CatService';
import { IcomWlanConfig } from '../common/IcomWlanService';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';
import { QuickQsoSheet } from '../components/QuickQsoSheet';

@Component
export struct SatellitePage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State satellites: Satellite[] = [];
  @State selectedIdx: number = 0;
  @State passes: SatellitePass[] = [];
  @State observerLat: number = 39.9042;  // 默认北京
  @State observerLon: number = 116.4074;
  @State loading: boolean = false;
  @State homeGrid: string = '';
  @State currentTime: number = Date.now();
  @State reminderKeys: string[] = [];

  // 多普勒频偏
  @State doppler: DopplerResult | null = null;
  @State satPosition: SatellitePosition | null = null;

  // CAT 自动跟踪
  @State catTracking: boolean = false;
  @State radioConnected: boolean = false;
  /** CAT 为实验功能，需在设置中开启 */
  @StorageProp('exp_cat_enabled') @Watch('onExpCatChanged') expCat: boolean = false;
  private mgr: RadioManager = new RadioManager();
  private trackTimerId: number = -1;

  private timerId: number = -1;

  aboutToAppear(): void {
    this.satellites = SatelliteService.getSatellites();
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeGrid(ctx).then((g: string) => {
      this.homeGrid = g;
      if (g !== '' && g.length >= 4) {
        const ll = gridToLatLng(g);
        this.observerLat = ll.lat;
        this.observerLon = ll.lon;
      }
    });
    // 更新时钟 + 多普勒计算
    this.timerId = setInterval(() => {
      this.currentTime = Date.now();
      this.updateDoppler();
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    this.stopCatTracking();
  }

  /** 更新多普勒频偏和卫星位置 */
  private updateDoppler(): void {
    if (this.satellites.length === 0) return;
    const sat = this.satellites[this.selectedIdx];
    this.doppler = SatelliteService.calcDoppler(sat, this.observerLat, this.observerLon, Date.now());
    this.satPosition = SatelliteService.getSatellitePosition(sat, this.observerLat, this.observerLon, Date.now());
  }

  /** 格式化频率（Hz → MHz，保留 3 位小数） */
  private fmtFreq(hz: number): string {
    return (hz / 1000000).toFixed(3);
  }

  /** 格式化频偏（Hz，带正负号） */
  private fmtShift(hz: number): string {
    const khz = hz / 1000;
    const sign = khz >= 0 ? '+' : '';
    if (Math.abs(khz) >= 1) {
      return sign + khz.toFixed(2) + ' kHz';
    }
    return sign + hz.toFixed(0) + ' Hz';
  }

  /** 关闭实验开关时立即停止跟踪 */
  private onExpCatChanged(): void {
    if (!this.expCat && this.catTracking) {
      this.stopCatTracking();
    }
  }

  /** 启动 CAT 自动跟踪 */
  private async startCatTracking(): Promise<void> {
    if (!this.expCat) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('cat.exp_disabled_hint') });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const conn: IcomWlanConfig = await RadioManager.loadConfig(ctx);
      // 预检电台连接配置，未配置时给出明确引导而非笼统的「电台连接失败」
      if (conn.host.trim() === '') {
        this.getUIContext().getPromptAction().showToast({
          message: I18n.t('sat.cat_no_radio_config')
        });
        return;
      }
      this.mgr.setRadioConfig({ model: conn.model, civAddress: conn.civAddress });
      const ok = await this.mgr.connect(conn);
      if (!ok) {
        this.radioConnected = false;
        this.getUIContext().getPromptAction().showToast({
          message: I18n.t('sat.cat_connect_fail')
        });
        return;
      }
      this.radioConnected = true;
      this.catTracking = true;
      // 每 2 秒更新频率
      this.trackTimerId = setInterval(() => {
        this.autoTuneFreq();
      }, 2000);
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.cat_started') });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.start_fail_prefix') + (e as Error).message });
    }
  }

  /** 停止 CAT 自动跟踪 */
  private stopCatTracking(): void {
    if (this.trackTimerId >= 0) {
      clearInterval(this.trackTimerId);
      this.trackTimerId = -1;
    }
    if (this.catTracking) {
      this.mgr.disconnect();
    }
    this.catTracking = false;
    this.radioConnected = false;
  }

  /** 自动调整电台频率（多普勒补偿） */
  private async autoTuneFreq(): Promise<void> {
    if (!this.catTracking || this.doppler === null) return;
    // 设置下行频率（接收）
    const downFreq = this.doppler.correctedDownlink;
    if (downFreq > 0) {
      await this.mgr.setFrequency(Math.floor(downFreq));
    }
  }

  /** 计算过境预报 */
  private async predictPasses(): Promise<void> {
    this.loading = true;
    const sat = this.satellites[this.selectedIdx];
    try {
      // 在异步上下文中计算（避免阻塞 UI）
      this.passes = await new Promise<SatellitePass[]>((resolve) => {
        setTimeout(() => {
          const result = SatelliteService.predictPasses(sat, this.observerLat, this.observerLon, 5, 24);
          resolve(result);
        }, 100);
      });
      this.loadReminderStates();
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.calc_fail_prefix') + (e as Error).message });
    }
    this.loading = false;
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 刷新当前过境列表的提醒状态（应用退出后代理提醒仍有效） */
  private async loadReminderStates(): Promise<void> {
    const keys: string[] = [];
    for (const pass of this.passes) {
      if (await SatReminderService.isScheduled(this.ctx(), pass.aosTimestamp)) {
        keys.push(pass.aosTimestamp.toString());
      }
    }
    this.reminderKeys = keys;
  }

  private hasReminder(key: string): boolean {
    return this.reminderKeys.indexOf(key) >= 0;
  }

  /** 设置/取消某次过境的本地提醒（过境前 5 分钟） */
  private async toggleReminder(pass: SatellitePass): Promise<void> {
    const key = pass.aosTimestamp.toString();
    if (this.hasReminder(key)) {
      await SatReminderService.cancel(this.ctx(), pass.aosTimestamp);
      this.reminderKeys = this.reminderKeys.filter((k: string): boolean => k !== key);
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.reminder_cancelled') });
      return;
    }
    const sat = this.satellites[this.selectedIdx];
    const r = await SatReminderService.schedule(this.ctx(), sat.name, pass.aosTimestamp, pass.maxElevation, pass.duration);
    if (r === 0) {
      this.reminderKeys.push(key);
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.reminder_set') });
    } else if (r === 1) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.reminder_too_close') });
    } else if (r === 2) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.reminder_no_notif') });
    } else if (r === 3) {
      this.reminderKeys.push(key);
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.reminder_inapp') });
    } else {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sat.reminder_fail') });
    }
  }

  /** 倒计时到下次过境 */
  private getCountdown(pass: SatellitePass): string {
    const diff = pass.aosTimestamp - this.currentTime;
    if (diff <= 0) return I18n.t('sat.pass_ongoing');
    const hours = Math.floor(diff / 3600000);
    const mins = Math.floor((diff % 3600000) / 60000);
    const secs = Math.floor((diff % 60000) / 1000);
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return `${pad(hours)}:${pad(mins)}:${pad(secs)}`;
  }

  /** 获取当前选中卫星 */
  private getSelectedSat(): Satellite {
    return this.satellites[this.selectedIdx];
  }

  /** 模式颜色 */
  private modeColor(mode: string): ResourceColor {
    if (mode === 'FM') return Theme.color('success');
    if (mode === 'Linear') return Theme.color('accent_light2');
    if (mode === 'CW') return Theme.color('warning');
    return Theme.color('text_secondary');
  }

  /** 仰角颜色 */
  private elevColor(el: number): ResourceColor {
    if (el >= 45) return Theme.color('success');
    if (el >= 20) return Theme.color('accent_light2');
    if (el >= 10) return Theme.color('warning');
    return Theme.color('text_secondary');
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Scroll() {
      Column({ space: 10 }) {
        // ===== 观测位置 =====
        Row({ space: 8 }) {
          Text(I18n.t('sat.observer_loc'))
            .fontSize(13).fontColor(Theme.color('text_secondary'))
          Text(`${this.observerLat.toFixed(2)}, ${this.observerLon.toFixed(2)}`)
            .fontSize(13).fontColor(Theme.color('text_primary'))
          if (this.homeGrid !== '') {
            Text(`(${this.homeGrid})`)
              .fontSize(12).fontColor(Theme.color('warning'))
          }
        }
        .width('100%')
        .padding(8)

        // ===== 卫星选择 =====
        Column({ space: 8 }) {
          Text(I18n.t('sat.select_sat'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Select(this.satellites.map((s: Satellite): SelectOption => {
            return { value: s.name };
          }))
            .selected(this.selectedIdx)
            .value(this.getSelectedSat().name)
            .onSelect((idx: number) => {
              this.selectedIdx = idx;
              this.passes = [];
            })
            .width('100%')

          // 卫星频段信息
          Column({ space: 4 }) {
            Row({ space: 10 }) {
              Text(this.getSelectedSat().mode)
                .fontSize(12).fontColor('#ffffff')
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(4)
                .backgroundColor(this.modeColor(this.getSelectedSat().mode))
              Text(`NORAD: ${this.getSelectedSat().noradId.toString()}`)
                .fontSize(11).fontColor(Theme.color('text_tertiary'))
            }
            Text(I18n.t('sat.downlink') + ': ' + this.getSelectedSat().downlink)
              .fontSize(13).fontColor(Theme.color('success'))
            Text(I18n.t('sat.uplink') + ': ' + this.getSelectedSat().uplink)
              .fontSize(13).fontColor(Theme.color('warning'))
          }
          .width('100%')
          .padding(12)
          .borderRadius(8)
          .backgroundColor(Theme.color('page_bg'))

          // 多普勒频偏实时显示
          if (this.doppler !== null) {
            Column({ space: 6 }) {
              Row() {
                Text(I18n.t('sat.doppler')).fontSize(13).fontColor(Theme.color('purple')).fontWeight(FontWeight.Bold)
                  .layoutWeight(1)
                Text(this.doppler.rangeRate > 0 ? I18n.t('sat.receding') : I18n.t('sat.approaching'))
                  .fontSize(12)
                  .fontColor(this.doppler.rangeRate > 0 ? Theme.color('danger') : Theme.color('success'))
              }
              .width('100%')

              // 下行频率修正
              Row({ space: 8 }) {
                Text(I18n.t('sat.downlink')).fontSize(11).fontColor(Theme.color('text_secondary')).width(30)
                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(this.fmtFreq(SatelliteService.parseFreqHz(this.getSelectedSat().downlink)) + ' MHz')
                      .fontSize(12).fontColor(Theme.color('text_secondary'))
                    Text('→').fontSize(11).fontColor(Theme.color('text_tertiary'))
                    Text(this.fmtFreq(this.doppler.correctedDownlink) + ' MHz')
                      .fontSize(14).fontColor(Theme.color('success')).fontWeight(FontWeight.Bold)
                  }
                  Text(this.fmtShift(this.doppler.downlinkShift))
                    .fontSize(10).fontColor(this.doppler.downlinkShift >= 0 ? Theme.color('success') : Theme.color('danger'))
                }
                .layoutWeight(1)
              }
              .width('100%')

              // 上行频率修正
              Row({ space: 8 }) {
                Text(I18n.t('sat.uplink')).fontSize(11).fontColor(Theme.color('text_secondary')).width(30)
                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(this.fmtFreq(SatelliteService.parseFreqHz(this.getSelectedSat().uplink)) + ' MHz')
                      .fontSize(12).fontColor(Theme.color('text_secondary'))
                    Text('→').fontSize(11).fontColor(Theme.color('text_tertiary'))
                    Text(this.fmtFreq(this.doppler.correctedUplink) + ' MHz')
                      .fontSize(14).fontColor(Theme.color('warning')).fontWeight(FontWeight.Bold)
                  }
                  Text(this.fmtShift(this.doppler.uplinkShift))
                    .fontSize(10).fontColor(this.doppler.uplinkShift >= 0 ? Theme.color('success') : Theme.color('danger'))
                }
                .layoutWeight(1)
              }
              .width('100%')

              // 径向速度
              Text(I18n.t('sat.range_rate_prefix') + this.doppler.rangeRate.toFixed(0) + ' m/s')
                .fontSize(10).fontColor(Theme.color('text_tertiary'))
            }
            .width('100%')
            .padding(10)
            .borderRadius(8)
            .backgroundColor(Theme.color('card_bg'))

            // CAT 自动跟踪按钮（实验功能）
            if (this.expCat) {
              Row({ space: 10 }) {
                Button(this.catTracking ? I18n.t('sat.cat_stop') : I18n.t('sat.cat_start'))
                  .layoutWeight(1)
                  .backgroundColor(this.catTracking ? Theme.color('danger') : Theme.color('success_strong'))
                  .onClick(() => {
                    if (this.catTracking) {
                      this.stopCatTracking();
                    } else {
                      this.startCatTracking();
                    }
                  })
              }
              .width('100%')
            }
          }

          Button(this.loading ? I18n.t('sat.calculating') : I18n.t('sat.predict'))
            .width('100%')
            .backgroundColor(Theme.color('accent'))
            .enabled(!this.loading)
            .onClick(() => { this.predictPasses(); })
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 过境列表 =====
        if (this.passes.length > 0) {
          // 下次过境倒计时（大卡片）
          if (this.passes.length > 0) {
            Column({ space: 6 }) {
              Text(I18n.t('sat.next_pass_countdown'))
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              Text(this.getCountdown(this.passes[0]))
                .fontSize(32).fontWeight(FontWeight.Bold).fontColor(Theme.color('accent'))
                .fontFamily('monospace')
              Text(I18n.t('sat.aos') + ': ' + this.passes[0].aosTime + ' · ' + I18n.t('sat.elevation') + ' ' +
                this.passes[0].maxElevation.toString() + '° · ' + this.passes[0].duration.toString() + I18n.t('sat.seconds_suffix'))
                .fontSize(12).fontColor(Theme.color('text_secondary'))
              Text(I18n.t('sat.azimuth_prefix') + this.passes[0].aosAzimuth.toString() + '° → ' +
                this.passes[0].losAzimuth.toString() + '° (' + SatelliteService.azimuthText(this.passes[0].maxAzimuth) + ')')
                .fontSize(12).fontColor(Theme.color('purple'))
              Button(this.hasReminder(this.passes[0].aosTimestamp.toString()) ? I18n.t('sat.reminder_on') : I18n.t('sat.remind_me'))
                .fontSize(13)
                .backgroundColor(this.hasReminder(this.passes[0].aosTimestamp.toString())
                  ? Theme.color('accent') : Theme.color('success_strong'))
                .margin({ top: 4 })
                .onClick(() => { this.toggleReminder(this.passes[0]); })
            }
            .width('100%')
            .padding(16)
            .borderRadius(12)
            .backgroundColor(Theme.color('card_bg'))
            .alignItems(HorizontalAlign.Center)
          }

          // 全部过境列表
          Text(I18n.t('sat.all_passes'))
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
            .width('100%')

          ForEach(this.passes, (pass: SatellitePass, idx: number) => {
            Row({ space: 10 }) {
              // 序号
              Text(`${(idx + 1).toString()}`)
                .fontSize(11).fontColor(Theme.color('text_tertiary'))
                .width(20)

              // 时间
              Column({ space: 2 }) {
                Text(pass.aosTime)
                  .fontSize(13).fontColor(Theme.color('text_primary'))
                Text(`→ ${pass.losTime}`)
                  .fontSize(11).fontColor(Theme.color('text_secondary'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              // 最大仰角
              Column({ space: 2 }) {
                Text(`${pass.maxElevation.toString()}°`)
                  .fontSize(15).fontWeight(FontWeight.Bold)
                  .fontColor(this.elevColor(pass.maxElevation))
                Text(SatelliteService.azimuthText(pass.maxAzimuth))
                  .fontSize(10).fontColor(Theme.color('purple'))
              }
              .width(60)
              .alignItems(HorizontalAlign.Center)

              // 持续时间
              Text(`${Math.floor(pass.duration / 60).toString()}:${(pass.duration % 60 < 10 ? '0' : '')}${(pass.duration % 60).toString()}`)
                .fontSize(11).fontColor(Theme.color('text_secondary'))
                .width(45)

              // 过境提醒开关
              SymbolGlyph(this.hasReminder(pass.aosTimestamp.toString()) ? $r('sys.symbol.bell') : $r('sys.symbol.bell_slash'))
                .fontSize(18)
                .fontColor([this.hasReminder(pass.aosTimestamp.toString())
                  ? Theme.color('accent') : Theme.color('text_disabled')])
                .width(26)
                .stateStyles({ pressed: { .opacity(0.6) } })
                .responseRegion({ x: -7, y: -12, width: 40, height: 40 })
                .onClick(() => { this.toggleReminder(pass); })
            }
            .width('100%')
            .padding(10)
            .borderRadius(8)
            .backgroundColor(Theme.color('page_bg'))
          }, (pass: SatellitePass) => pass.aosTimestamp.toString())
        } else if (!this.loading) {
          Column({ space: 6 }) {
            Text(I18n.t('sat.empty_hint'))
              .fontSize(14).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('sat.hint_builtin'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            Text(I18n.t('sat.hint_model'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            Text(I18n.t('sat.hint_listen'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            Text(I18n.t('sat.hint_reminder'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
            Text(I18n.t('sat.hint_grid'))
              .fontSize(12).fontColor(Theme.color('text_disabled'))
          }
          .width('100%')
          .padding(20)
          .borderRadius(12)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)
        }

        // ===== FM 卫星通联提示 =====
        if (this.passes.length > 0) {
          Column({ space: 4 }) {
            Text(I18n.t('sat.fm_tips_title'))
              .fontSize(13).fontWeight(FontWeight.Bold).fontColor(Theme.color('warning'))
            Text(I18n.t('sat.fm_tip_duplex'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('sat.fm_tip_doppler'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('sat.fm_tip_power'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('sat.fm_tip_antenna'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
          }
          .width('100%')
          .padding(14)
          .borderRadius(10)
          .backgroundColor(Theme.color('card_bg'))
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)

      // 卫星通联中快速记录 QSO
      QuickQsoSheet({
        presetMode: 'FM',
        presetCall: '',
        presetComment: this.satellites.length > this.selectedIdx
          ? I18n.t('sat.qso_comment_prefix') + this.satellites[this.selectedIdx].name
          : I18n.t('sat.qso_comment'),
        accentColor: '#34d399'
      })
        .margin({ right: 18, bottom: 24 })
    }
  }
}


@Builder
export function SatelliteBuilder() {
  NavDestination() {
    SatellitePage()
  }
  .title(I18n.t('title.satellite'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
