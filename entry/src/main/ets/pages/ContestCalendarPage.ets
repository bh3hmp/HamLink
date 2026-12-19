import { Theme } from '../common/Theme';
/**
 * 竞赛日历页（v0.5.1 新增）
 * 内置全年主要业余无线电竞赛日程
 * 显示日期、模式、频段、Cabrillo格式、规则链接
 * v0.7.2：支持开赛前 30 分钟本地提醒（按 00:00 UTC 估算，应用退出后仍有效）
 */
import { ContestReminderService } from '../common/ContestReminderService';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

/** 竞赛事件 */
interface ContestEvent {
  name: string;
  startDate: string;    // MM-DD（月-日，如 01-25 表示1月25日）
  duration: number;     // 持续小时
  mode: string;         // CW / SSB / DIGI / Mixed
  bands: string;        // 频段概述
  sponsor: string;      // 主办方
  cabrilloType: string; // Cabrillo 竞赛类型代码
  weekend: string;      // 第几个周末 如 'm1w4'
  note: string;         // I18n key
}

/** 全年竞赛日程（按月份排序） */
const CONTESTS: ContestEvent[] = [
  // ===== 1月 =====
  { name: 'ARRL RTTY Roundup', startDate: '01-04', duration: 24, mode: 'DIGI', bands: 'HF 80-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-RTTY', weekend: 'm1w1', note: 'contestcal.note.arrl_rtty' },
  { name: 'EuroBull', startDate: '01-05', duration: 3, mode: 'CW', bands: '160m', sponsor: 'AGCW', cabrilloType: 'AGCW-EU', weekend: 'm1w1', note: 'contestcal.note.eurobull' },
  { name: 'Hungarian DX Contest', startDate: '01-11', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'MRARCSZ', cabrilloType: 'HADX', weekend: 'm1w2', note: 'contestcal.note.hadx' },
  { name: 'North American QSO Party (SSB)', startDate: '01-18', duration: 12, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'NCJ', cabrilloType: 'NAQP-SSB', weekend: 'm1w3', note: 'contestcal.note.naqp_ssb' },
  { name: 'CQ WW 160m Contest (CW)', startDate: '01-25', duration: 48, mode: 'CW', bands: '160m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-160-CW', weekend: 'm1w4', note: 'contestcal.note.cqww160cw' },

  // ===== 2月 =====
  { name: 'CQ WW WPX Contest (SSB)', startDate: '02-08', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-WPX-SSB', weekend: 'm2w2', note: 'contestcal.note.wpx_ssb' },
  { name: 'ARRL International DX Contest (CW)', startDate: '02-15', duration: 48, mode: 'CW', bands: 'HF 160-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-DX-CW', weekend: 'm2w3', note: 'contestcal.note.arrldx_cw' },
  { name: 'North American QSO Party (CW)', startDate: '02-22', duration: 12, mode: 'CW', bands: 'HF 160-10m', sponsor: 'NCJ', cabrilloType: 'NAQP-CW', weekend: 'm2w4', note: 'contestcal.note.naqp_cw' },

  // ===== 3月 =====
  { name: 'ARRL International DX Contest (SSB)', startDate: '03-01', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-DX-SSB', weekend: 'm3w1', note: 'contestcal.note.arrldx_ssb' },
  { name: 'Bermuda Contest', startDate: '03-08', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'BARS', cabrilloType: 'BERMUDA', weekend: 'm3w2', note: 'contestcal.note.bermuda' },
  { name: 'Russian DX Contest', startDate: '03-15', duration: 48, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'SRR', cabrilloType: 'RDXC', weekend: 'm3w3', note: 'contestcal.note.rdxc' },
  { name: 'CQ WW WPX Contest (CW)', startDate: '03-22', duration: 48, mode: 'CW', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-WPX-CW', weekend: 'm3w4', note: 'contestcal.note.wpx_cw' },
  { name: 'SP DX Contest', startDate: '03-29', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'PZK', cabrilloType: 'SP-DX', weekend: 'm3w5', note: 'contestcal.note.spdx' },

  // ===== 4月 =====
  { name: 'Japan International DX Contest (CW)', startDate: '04-05', duration: 33, mode: 'CW', bands: 'HF 160-10m', sponsor: 'JARL', cabrilloType: 'JIDX-CW', weekend: 'm4w1', note: 'contestcal.note.jidx_cw' },
  { name: 'CQ MM DX Contest', startDate: '04-12', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-MM', weekend: 'm4w2', note: 'contestcal.note.cqmm' },
  { name: 'EU Spring Sprint (CW)', startDate: '04-16', duration: 4, mode: 'CW', bands: 'HF 80-10m', sponsor: 'HA', cabrilloType: 'EU-SPRINT', weekend: 'm4w3', note: 'contestcal.note.eu_sprint_cw' },

  // ===== 5月 =====
  { name: 'Volta RTTY DX Contest', startDate: '05-03', duration: 24, mode: 'DIGI', bands: 'HF 80-10m', sponsor: 'ARI', cabrilloType: 'VOLTA-RTTY', weekend: 'm5w1', note: 'contestcal.note.volta' },
  { name: 'CQ-M International DX Contest', startDate: '05-10', duration: 48, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'SRR', cabrilloType: 'CQ-M', weekend: 'm5w2', note: 'contestcal.note.cqm' },
  { name: 'EU Spring Sprint (SSB)', startDate: '05-14', duration: 4, mode: 'SSB', bands: 'HF 80-10m', sponsor: 'HA', cabrilloType: 'EU-SPRINT', weekend: 'm5w3', note: 'contestcal.note.eu_sprint_ssb' },
  { name: 'EU Spring Sprint (CW)', startDate: '05-21', duration: 4, mode: 'CW', bands: 'HF 80-10m', sponsor: 'HA', cabrilloType: 'EU-SPRINT', weekend: 'm5w3', note: 'contestcal.note.eu_sprint_cw2' },

  // ===== 6月 =====
  { name: 'ARRL Field Day', startDate: '06-21', duration: 24, mode: 'Mixed', bands: 'HF+VHF 160-2m', sponsor: 'ARRL', cabrilloType: 'ARRL-FD', weekend: 'm6w4', note: 'contestcal.note.fieldday' },
  { name: 'Marconi Memorial HF Contest', startDate: '06-14', duration: 24, mode: 'CW', bands: 'HF 80-10m', sponsor: 'ARI', cabrilloType: 'MARCONI', weekend: 'm6w2', note: 'contestcal.note.marconi' },

  // ===== 7月 =====
  { name: 'IARU HF World Championship', startDate: '07-12', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'IARU', cabrilloType: 'IARU-HF', weekend: 'm7w2', note: 'contestcal.note.iaru' },
  { name: 'Russian Radio Team Championship', startDate: '07-19', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'SRR', cabrilloType: 'RRTC', weekend: 'm7w3', note: 'contestcal.note.rrtc' },

  // ===== 8月 =====
  { name: 'European HF Championship', startDate: '08-02', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'DARC', cabrilloType: 'EU-HF', weekend: 'm8w1', note: 'contestcal.note.euhf' },
  { name: 'WCARS / ARRL Rookie Roundup (SSB)', startDate: '08-17', duration: 6, mode: 'SSB', bands: 'HF 80-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-ROOKIE', weekend: 'm8w3', note: 'contestcal.note.rookie' },
  { name: 'SARTG RTTY Contest', startDate: '08-30', duration: 24, mode: 'DIGI', bands: 'HF 160-10m', sponsor: 'SARTG', cabrilloType: 'SARTG-RTTY', weekend: 'm8w5', note: 'contestcal.note.sartg' },

  // ===== 9月 =====
  { name: 'South American DX Contest', startDate: '09-06', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'RCEA/LRA', cabrilloType: 'SADC', weekend: 'm9w1', note: 'contestcal.note.sadc' },
  { name: 'CQ WW DX Contest (RTTY)', startDate: '09-27', duration: 48, mode: 'DIGI', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-RTTY', weekend: 'm9w4', note: 'contestcal.note.cqww_rtty' },

  // ===== 10月 =====
  { name: 'Oceania DX Contest (SSB)', startDate: '10-04', duration: 24, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'WIA', cabrilloType: 'OCEANIA-SSB', weekend: 'm10w1', note: 'contestcal.note.oceania_ssb' },
  { name: 'Oceania DX Contest (CW)', startDate: '10-05', duration: 24, mode: 'CW', bands: 'HF 160-10m', sponsor: 'WIA', cabrilloType: 'OCEANIA-CW', weekend: 'm10w1', note: 'contestcal.note.oceania_cw' },
  { name: 'Makrothen RTTY Contest', startDate: '10-11', duration: 24, mode: 'DIGI', bands: 'HF 80-10m', sponsor: 'Makrothen', cabrilloType: 'MAKROTHEN', weekend: 'm10w2', note: 'contestcal.note.makrothen' },
  { name: 'CQ WW DX Contest (SSB)', startDate: '10-25', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-SSB', weekend: 'm10w4', note: 'contestcal.note.cqww_ssb' },

  // ===== 11月 =====
  { name: 'CQ WW DX Contest (CW)', startDate: '11-22', duration: 48, mode: 'CW', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-CW', weekend: 'm11w4', note: 'contestcal.note.cqww_cw' },
  { name: 'Japan International DX Contest (SSB)', startDate: '11-08', duration: 33, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'JARL', cabrilloType: 'JIDX-SSB', weekend: 'm11w2', note: 'contestcal.note.jidx_ssb' },
  { name: 'Worked All Europe (WAE) DX Contest (SSB)', startDate: '11-15', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'DARC', cabrilloType: 'WAE-SSB', weekend: 'm11w3', note: 'contestcal.note.wae_ssb' },

  // ===== 12月 =====
  { name: 'ARRL 10m Contest', startDate: '12-13', duration: 48, mode: 'Mixed', bands: '10m', sponsor: 'ARRL', cabrilloType: 'ARRL-10', weekend: 'm12w2', note: 'contestcal.note.arrl10' },
  { name: 'Russian 160m Contest', startDate: '12-20', duration: 24, mode: 'Mixed', bands: '160m', sponsor: 'SRR', cabrilloType: 'RUS-160', weekend: 'm12w3', note: 'contestcal.note.rus160' },
  { name: 'Stew Perry Topband Distance Challenge', startDate: '12-27', duration: 24, mode: 'CW', bands: '160m', sponsor: 'FISTS', cabrilloType: 'STEW-PERRY', weekend: 'm12w4', note: 'contestcal.note.stewperry' },
];

/** 模式颜色 */
function modeColor(mode: string): ResourceColor {
  if (mode === 'CW') return Theme.color('accent_light2');
  if (mode === 'SSB') return Theme.color('success');
  if (mode === 'DIGI') return Theme.color('warning');
  return Theme.color('purple_light');
}

@Component
export struct ContestCalendarPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State selectedMonth: number = 0;  // 0=全部
  @State filteredContests: ContestEvent[] = [];
  @State reminderNames: string[] = [];

  private monthOptions(): string[] {
    const opts: string[] = [I18n.t('contestcal.all')];
    for (let m = 1; m <= 12; m++) {
      opts.push(I18n.t('contestcal.month.' + m.toString()));
    }
    return opts;
  }

  private weekendLabel(code: string): string {
    const wIdx = code.indexOf('w');
    return I18n.t('contestcal.month.' + code.substring(1, wIdx)) + I18n.t('contestcal.weekend.' + code.substring(wIdx + 1));
  }

  aboutToAppear(): void {
    this.filterContests();
    this.loadReminderStates();
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 恢复已设提醒状态 */
  private async loadReminderStates(): Promise<void> {
    const names: string[] = [];
    for (const c of CONTESTS) {
      if (await ContestReminderService.isScheduled(this.ctx(), c.name)) {
        names.push(c.name);
      }
    }
    this.reminderNames = names;
  }

  private hasReminder(name: string): boolean {
    return this.reminderNames.indexOf(name) >= 0;
  }

  /** 设置/取消竞赛开赛提醒 */
  private async toggleReminder(c: ContestEvent): Promise<void> {
    if (this.hasReminder(c.name)) {
      await ContestReminderService.cancel(this.ctx(), c.name);
      this.reminderNames = this.reminderNames.filter((n: string): boolean => n !== c.name);
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('contestcal.rem_cancel_prefix') + c.name + I18n.t('contestcal.rem_cancel_suffix') });
      return;
    }
    const r = await ContestReminderService.schedule(this.ctx(), c.name, c.startDate, c.duration);
    if (r === 0) {
      this.reminderNames.push(c.name);
      this.getUIContext().getPromptAction().showToast({
        message: I18n.t('contestcal.rem_set_prefix') + c.startDate + I18n.t('contestcal.rem_set_suffix')
      });
    } else if (r === 1) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('contestcal.rem_soon') });
    } else if (r === 2) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('contestcal.rem_no_notif') });
    } else if (r === 3) {
      this.reminderNames.push(c.name);
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('contestcal.rem_inapp') });
    } else {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('contestcal.rem_fail') });
    }
  }

  private filterContests(): void {
    if (this.selectedMonth === 0) {
      this.filteredContests = CONTESTS;
    } else {
      const monthStr = (this.selectedMonth < 10 ? '0' + this.selectedMonth.toString() : this.selectedMonth.toString()) + '-';
      const result: ContestEvent[] = [];
      for (const c of CONTESTS) {
        if (c.startDate.startsWith(monthStr)) {
          result.push(c);
        }
      }
      this.filteredContests = result;
    }
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // 标题
        Row() {
          Blank()
          Text(this.filteredContests.length.toString() + I18n.t('contestcal.count_suffix'))
            .fontSize(12)
            .fontColor(Theme.color('text_secondary'))
            .margin({ left: 8 })
        }
        .width('100%')
        .padding({ left: 16, top: 12, bottom: 4 })

        // 月份选择
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.monthOptions(), (m: string, idx: number) => {
              Text(m)
                .fontSize(12)
                .fontColor(this.selectedMonth === idx ? '#ffffff' : Theme.color('text_secondary'))
                .backgroundColor(this.selectedMonth === idx ? Theme.color('success_strong') : Theme.color('fill_bg'))
                .padding({ top: 4, bottom: 4, left: 10, right: 10 })
                .borderRadius(12)
                .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
                .onClick(() => {
                  this.selectedMonth = idx;
                  this.filterContests();
                })
            }, (m: string) => m)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .height(32)

        // 竞赛列表
        Column({ space: 8 }) {
          ForEach(this.filteredContests, (c: ContestEvent, idx: number) => {
            Column({ space: 4 }) {
              Row() {
                Text(c.name)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.color('text_primary'))
                  .layoutWeight(1)
                SymbolGlyph(this.hasReminder(c.name) ? $r('sys.symbol.bell') : $r('sys.symbol.bell_slash'))
                  .fontSize(17)
                  .fontColor([this.hasReminder(c.name)
                    ? Theme.color('accent') : Theme.color('text_disabled')])
                  .width(26)
                  .stateStyles({ pressed: { .opacity(0.6) } })
                  .responseRegion({ x: -7, y: -10, width: 40, height: 40 })
                  .onClick(() => {
                    this.toggleReminder(c);
                  })
                Text(c.mode)
                  .fontSize(10)
                  .fontColor('#ffffff')
                  .backgroundColor(modeColor(c.mode))
                  .padding({ top: 2, bottom: 2, left: 6, right: 6 })
                  .borderRadius(4)
              }
              .width('100%')

              Row({ space: 12 }) {
                Column() {
                  Text(I18n.t('contestcal.start'))
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                  Text(c.startDate)
                    .fontSize(12).fontColor(Theme.color('accent_light'))
                    .fontFamily('monospace')
                }
                Column() {
                  Text(I18n.t('contestcal.duration'))
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                  Text(c.duration.toString() + 'h')
                    .fontSize(12).fontColor(Theme.color('warning'))
                }
                Column() {
                  Text(I18n.t('contestcal.bands'))
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                  Text(c.bands)
                    .fontSize(11).fontColor(Theme.color('text_secondary'))
                }
                Column() {
                  Text(I18n.t('contestcal.sponsor'))
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                  Text(c.sponsor)
                    .fontSize(11).fontColor(Theme.color('text_secondary'))
                }
              }
              .width('100%')

              Row({ space: 8 }) {
                Text(this.weekendLabel(c.weekend))
                  .fontSize(10).fontColor(Theme.color('text_secondary'))
                Text('Cabrillo: ' + c.cabrilloType)
                  .fontSize(10).fontColor(Theme.color('text_tertiary'))
                  .fontFamily('monospace')
              }
              .width('100%')

              if (c.note !== '') {
                Text(I18n.t(c.note))
                  .fontSize(10).fontColor(Theme.color('text_secondary'))
                  .width('100%')
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(10)
            .borderWidth(1)
            .borderColor(Theme.color('border'))
          }, (c: ContestEvent) => c.name + c.startDate)

          if (this.filteredContests.length === 0) {
            Text(I18n.t('contestcal.empty'))
              .fontSize(13).fontColor(Theme.color('text_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(24)
          }
        }
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.color('page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function ContestCalendarBuilder() {
  NavDestination() {
    ContestCalendarPage()
  }
  .title(I18n.t('title.contestcal'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
