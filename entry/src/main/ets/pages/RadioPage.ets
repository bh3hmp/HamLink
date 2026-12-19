import { Theme } from '../common/Theme';
/**
 * 电台控制页 — ICOM WLAN（RS-BA1）专用
 * 通过网络连接 IC-705 / IC-9700 / IC-7610 / IC-905 等机型，
 * 提供频率 / 模式 / PTT / 数据模式控制与常用 FT8 频率、记忆频道。
 */
import { common } from '@kit.AbilityKit';
import { CatService, RadioMode, RadioConfig } from '../common/CatService';
import { IcomWlanConfig } from '../common/IcomWlanService';
import { RadioManager } from '../common/RadioManager';
import { MemoryChannelService, MemoryChannel } from '../common/MemoryChannelService';
import { I18n } from '../common/I18n';

const MODELS: string[] = CatService.modelNames();
const MODES: RadioMode[] = [
  RadioMode.LSB, RadioMode.USB, RadioMode.AM, RadioMode.CW, RadioMode.RTTY,
  RadioMode.FM, RadioMode.WFM, RadioMode.CW_R, RadioMode.RTTY_R, RadioMode.DV
];

interface RadioQuickFreq {
  label: string;
  freq: string;
}

const QUICK_FREQS: RadioQuickFreq[] = [
  { label: '160m', freq: '1.840' },
  { label: '80m', freq: '3.573' },
  { label: '40m', freq: '7.074' },
  { label: '30m', freq: '10.136' },
  { label: '20m', freq: '14.074' },
  { label: '17m', freq: '18.100' },
  { label: '15m', freq: '21.074' },
  { label: '12m', freq: '24.915' },
  { label: '10m', freq: '28.074' },
  { label: '6m', freq: '50.313' },
];

@Component
export struct RadioPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State modelName: string = 'IC-705';
  @State civAddress: number = 0xA4;
  @State host: string = '';
  @State username: string = '';
  @State password: string = '';
  @State controlPort: string = '50001';
  @State serialPort: string = '50002';
  @State audioPort: string = '50003';
  @State showAdvanced: boolean = false;

  @State connected: boolean = false;
  @State connecting: boolean = false;
  @State statusMsg: string = I18n.t('radio.status_disconnected');
  @State freqMHz: string = '14.074';
  @State modeIndex: number = 1;
  @State pttOn: boolean = false;
  @State dataMode: boolean = false;
  @State sMeter: number = 0;

  @State channels: MemoryChannel[] = [];
  @State selectedGroup: number = 0;
  @State showChannelEditor: boolean = false;
  @State editName: string = '';
  @State editFreq: string = '';
  @State editModeIdx: number = 1;
  @State editNote: string = '';
  @State editGroupId: number = 0;
  @State editingId: number = 0;
  @State filteredChannels: MemoryChannel[] = [];
  /** CAT 为实验功能，需在设置中开启 */
  @StorageProp('exp_cat_enabled') @Watch('onExpCatChanged') expCat: boolean = false;

  private mgr: RadioManager = new RadioManager();
  private uiTimer: number = -1;

  aboutToAppear(): void {
    this.loadConfigs();
    this.loadChannels();
  }

  aboutToDisappear(): void {
    if (this.uiTimer >= 0) {
      clearInterval(this.uiTimer);
      this.uiTimer = -1;
    }
  }

  /** 关闭实验开关时断开电台 */
  private onExpCatChanged(): void {
    if (!this.expCat && this.connected) {
      this.doDisconnect();
    }
  }

  private startUiTimer(): void {
    if (this.uiTimer >= 0) {
      return;
    }
    this.uiTimer = setInterval(() => {
      if (!this.connected) {
        return;
      }
      const st = this.mgr.getState();
      this.sMeter = st.sMeter;
      if (st.ptt !== this.pttOn) {
        this.pttOn = st.ptt;
      }
    }, 2000);
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  private async loadConfigs(): Promise<void> {
    const conn: IcomWlanConfig = await RadioManager.loadConfig(this.context());
    this.modelName = conn.model !== '' ? conn.model : 'IC-705';
    this.civAddress = conn.civAddress > 0 ? conn.civAddress : 0xA4;
    this.host = conn.host;
    this.username = conn.username;
    this.password = conn.password;
    this.controlPort = conn.controlPort.toString();
    this.serialPort = conn.serialPort.toString();
    this.audioPort = conn.audioPort.toString();
    this.mgr.setRadioConfig({ model: this.modelName, civAddress: this.civAddress });
  }

  private async loadChannels(): Promise<void> {
    this.channels = await MemoryChannelService.loadAll(this.context());
    this.updateFiltered();
  }

  private updateFiltered(): void {
    const groups = MemoryChannelService.getGroups(this.channels);
    const g = this.selectedGroup < groups.length ? groups[this.selectedGroup] : '全部';
    this.filteredChannels = MemoryChannelService.getByGroup(this.channels, g);
  }

  private onModelSelect(model: string): void {
    this.modelName = model;
    const preset = CatService.preset(model);
    this.civAddress = preset.civAddress;
    this.mgr.setRadioConfig(preset);
  }

  private buildConfig(): IcomWlanConfig {
    const ctrl = parseInt(this.controlPort, 10);
    const ser = parseInt(this.serialPort, 10);
    const aud = parseInt(this.audioPort, 10);
    return {
      host: this.host.trim(),
      username: this.username.trim(),
      password: this.password,
      model: this.modelName,
      civAddress: this.civAddress,
      controlPort: isNaN(ctrl) ? 50001 : ctrl,
      serialPort: isNaN(ser) ? 50002 : ser,
      audioPort: isNaN(aud) ? 50003 : aud
    };
  }

  private async saveConfigs(): Promise<void> {
    const cfg = this.buildConfig();
    const radio: RadioConfig = { model: cfg.model, civAddress: cfg.civAddress };
    this.mgr.setRadioConfig(radio);
    await RadioManager.saveConfig(this.context(), cfg);
    this.toast(I18n.t('radio.config_saved'));
  }

  private async doConnect(): Promise<void> {
    if (this.host.trim() === '') {
      this.toast(I18n.t('radio.host_required'));
      return;
    }
    if (this.username.trim() === '') {
      this.toast(I18n.t('radio.userid_required'));
      return;
    }
    this.connecting = true;
    this.statusMsg = I18n.t('radio.connecting');
    await this.saveConfigs();
    const ok = await this.mgr.connect(this.buildConfig());
    this.connected = ok;
    this.connecting = false;
    if (ok) {
      this.statusMsg = I18n.t('radio.connected');
      this.syncFromRadio();
      this.startUiTimer();
    } else {
      this.statusMsg = I18n.t('radio.connect_fail');
    }
  }

  private async doDisconnect(): Promise<void> {
    await this.mgr.disconnect();
    this.connected = false;
    this.pttOn = false;
    this.statusMsg = I18n.t('radio.disconnected');
  }

  private syncFromRadio(): void {
    const st = this.mgr.getState();
    if (st.frequency > 0) {
      this.freqMHz = (st.frequency / 1000000).toFixed(6);
    }
    const idx = MODES.indexOf(st.mode);
    if (idx >= 0) {
      this.modeIndex = idx;
    }
    this.sMeter = st.sMeter;
  }

  private async refreshState(): Promise<void> {
    if (!this.connected) {
      return;
    }
    await this.mgr.readFrequency();
    await this.mgr.readMode();
    await this.mgr.readSMeter();
    this.syncFromRadio();
    this.toast(I18n.t('radio.refreshed'));
  }

  private async applyFreq(freqMHz: number): Promise<void> {
    const freqHz = Math.round(freqMHz * 1000000);
    if (freqHz <= 0) {
      this.toast(I18n.t('radio.freq_invalid'));
      return;
    }
    const ok = await this.mgr.setFrequency(freqHz);
    if (ok) {
      this.freqMHz = freqMHz.toFixed(6);
      this.toast(I18n.t('radio.freq_set_prefix') + freqMHz.toFixed(3) + ' MHz');
    } else {
      this.toast(I18n.t('radio.set_fail_check'));
    }
  }

  private async applyManualFreq(): Promise<void> {
    const v = parseFloat(this.freqMHz);
    if (isNaN(v)) {
      this.toast(I18n.t('radio.freq_invalid'));
      return;
    }
    await this.applyFreq(v);
  }

  private async applyMode(): Promise<void> {
    const mode = MODES[this.modeIndex];
    const ok = await this.mgr.setMode(mode);
    this.toast(ok ? I18n.t('radio.mode_set_prefix') + mode : I18n.t('radio.set_fail'));
  }

  private async togglePtt(): Promise<void> {
    if (this.pttOn) {
      await this.mgr.pttOff();
      this.pttOn = false;
    } else {
      const ok = await this.mgr.pttOn();
      this.pttOn = ok;
    }
  }

  private async toggleDataMode(): Promise<void> {
    const next = !this.dataMode;
    const ok = await this.mgr.setDataMode(next);
    if (ok) {
      this.dataMode = next;
      this.toast(next ? I18n.t('radio.data_mode_on') : I18n.t('radio.data_mode_off'));
    } else {
      this.toast(I18n.t('radio.set_fail'));
    }
  }

  // ==================== 记忆频道 ====================

  private async recallChannel(ch: MemoryChannel): Promise<void> {
    this.freqMHz = ch.freqMHz.toString();
    const modeIdx = MODES.indexOf(ch.mode as RadioMode);
    if (modeIdx >= 0) {
      this.modeIndex = modeIdx;
    }
    if (this.connected) {
      await this.mgr.setFrequency(Math.round(ch.freqMHz * 1000000));
      if (modeIdx >= 0) {
        await this.mgr.setMode(MODES[modeIdx]);
      }
      this.toast(I18n.t('radio.switched_prefix') + ch.name);
    } else {
      this.toast(I18n.t('radio.channel_loaded'));
    }
  }

  private openEditor(ch: MemoryChannel | null): void {
    if (ch !== null) {
      this.editingId = ch.id;
      this.editName = ch.name;
      this.editFreq = ch.freqMHz.toString();
      this.editModeIdx = Math.max(0, MODES.indexOf(ch.mode as RadioMode));
      this.editNote = ch.note;
    } else {
      this.editingId = 0;
      this.editName = '';
      this.editFreq = this.freqMHz;
      this.editModeIdx = this.modeIndex;
      this.editNote = '';
    }
    this.showChannelEditor = true;
  }

  private async saveChannel(): Promise<void> {
    const freq = parseFloat(this.editFreq);
    if (isNaN(freq) || freq <= 0) {
      this.toast(I18n.t('radio.freq_invalid'));
      return;
    }
    if (this.editName === '') {
      this.toast(I18n.t('radio.channel_name_required'));
      return;
    }
    const groups = MemoryChannelService.getGroups(this.channels);
    const groupName = this.editGroupId < groups.length && this.editGroupId > 0 ?
      groups[this.editGroupId] : MemoryChannelService.guessGroup(MODES[this.editModeIdx].toString());
    const ch = MemoryChannelService.makeChannel(this.editName, freq, MODES[this.editModeIdx].toString());
    ch.note = this.editNote;
    ch.group = groupName;
    if (this.editingId > 0) {
      ch.id = this.editingId;
      this.channels = await MemoryChannelService.update(this.context(), ch);
    } else {
      this.channels = await MemoryChannelService.add(this.context(), ch);
    }
    this.updateFiltered();
    this.showChannelEditor = false;
    this.toast(this.editingId > 0 ? I18n.t('radio.channel_updated') : I18n.t('radio.channel_added'));
  }

  private async deleteChannel(id: number): Promise<void> {
    this.channels = await MemoryChannelService.remove(this.context(), id);
    this.updateFiltered();
    this.toast(I18n.t('radio.channel_deleted'));
  }

  private statusColor(): ResourceColor {
    return this.connected ? Theme.color('success') : Theme.color('text_tertiary');
  }

  private sMeterText(): string {
    if (this.sMeter <= 9) {
      return 'S' + this.sMeter.toString();
    }
    return 'S9+' + ((this.sMeter - 9) * 10).toString();
  }

  // ==================== UI ====================

  build() {
    Stack() {
      if (this.expCat) {
        Scroll() {
          Column({ space: 12 }) {
        // ===== 顶部状态卡 =====
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(this.connected ? '●' : '○')
              .fontSize(14)
              .fontColor(this.statusColor())
            Column({ space: 2 }) {
              Text(this.modelName)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.color('text_primary'))
              Text(this.host !== '' ? this.host : I18n.t('radio.host_not_configured'))
                .fontSize(11)
                .fontColor(Theme.color('text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (this.connecting) {
              LoadingProgress().width(28).height(28).color(Theme.color('accent'))
            } else if (this.connected) {
              Button(I18n.t('common.disconnect'))
                .height(32).fontSize(12)
                .backgroundColor(Theme.color('danger'))
                .onClick(() => { this.doDisconnect(); })
            } else {
              Button(I18n.t('common.connect'))
                .height(32).fontSize(12)
                .backgroundColor(Theme.color('accent'))
                .onClick(() => { this.doConnect(); })
            }
          }
          .width('100%')

          Text(this.statusMsg)
            .fontSize(11)
            .fontColor(Theme.color('text_secondary'))
            .width('100%')

          // 频率大屏
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(this.freqMHz)
                .fontSize(34)
                .fontWeight(FontWeight.Bold)
                .fontFamily('monospace')
                .fontColor(this.connected ? Theme.color('text_primary') : Theme.color('text_disabled'))
              Text('MHz  ·  ' + MODES[this.modeIndex] + (this.dataMode ? '  ·  DATA' : ''))
                .fontSize(11)
                .fontColor(Theme.color('text_secondary'))
                .fontFamily('monospace')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Column({ space: 4 }) {
              Text(this.sMeterText())
                .fontSize(12)
                .fontColor(Theme.color('success'))
                .fontFamily('monospace')
              Stack({ alignContent: Alignment.Start }) {
                Column().width('100%').height(6)
                  .backgroundColor(Theme.color('fill_bg')).borderRadius(3)
                Column().width(((this.sMeter / 18) * 100).toFixed(0) + '%').height(6)
                  .backgroundColor(this.sMeter > 13 ? Theme.color('danger') : Theme.color('success'))
                  .borderRadius(3)
              }
              .width(72).height(6)
            }
            .alignItems(HorizontalAlign.End)
          }
          .width('100%')
          .padding({ top: 4 })
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor(Theme.color('card_bg'))

        // ===== WLAN 配置 =====
        Column({ space: 10 }) {
          Row() {
            Text('ICOM WLAN')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
            Blank()
            Button(this.showAdvanced ? I18n.t('set.collapse') : I18n.t('radio.advanced'))
              .height(26).fontSize(11)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_secondary'))
              .onClick(() => { this.showAdvanced = !this.showAdvanced; })
          }
          .width('100%')

          Select(MODELS.map((m: string): SelectOption => { return { value: m }; }))
            .selected(Math.max(0, MODELS.indexOf(this.modelName)))
            .value(this.modelName)
            .onSelect((idx: number) => { this.onModelSelect(MODELS[idx]); })
            .width('100%')

          TextInput({ text: this.host, placeholder: I18n.t('radio.host_ph') })
            .type(InputType.Normal)
            .onChange((v: string) => { this.host = v; })
            .width('100%')
          TextInput({ text: this.username, placeholder: 'Network User ID' })
            .onChange((v: string) => { this.username = v; })
            .width('100%')
          TextInput({ text: this.password, placeholder: 'Network Password' })
            .type(InputType.Password)
            .onChange((v: string) => { this.password = v; })
            .width('100%')

          if (this.showAdvanced) {
            Row({ space: 8 }) {
              TextInput({ text: this.controlPort, placeholder: I18n.t('radio.control_port') })
                .type(InputType.Number)
                .onChange((v: string) => { this.controlPort = v; })
                .layoutWeight(1)
              TextInput({ text: this.serialPort, placeholder: I18n.t('radio.civ_port') })
                .type(InputType.Number)
                .onChange((v: string) => { this.serialPort = v; })
                .layoutWeight(1)
              TextInput({ text: this.audioPort, placeholder: I18n.t('radio.audio_port') })
                .type(InputType.Number)
                .onChange((v: string) => { this.audioPort = v; })
                .layoutWeight(1)
            }
            .width('100%')
            Text(I18n.t('radio.civ_addr_prefix') + '0x' + this.civAddress.toString(16).toUpperCase())
              .fontSize(11).fontColor(Theme.color('warning'))
          }

          Row({ space: 8 }) {
            Button(I18n.t('radio.save_config'))
              .height(34).fontSize(12)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .onClick(() => { this.saveConfigs(); })
            Button(this.connected ? I18n.t('radio.reconnect') : I18n.t('radio.connect_radio'))
              .height(34).fontSize(12).layoutWeight(1)
              .backgroundColor(Theme.color('accent'))
              .onClick(() => { this.doConnect(); })
          }
          .width('100%')

          Text(I18n.t('radio.wlan_hint'))
            .fontSize(10).fontColor(Theme.color('text_tertiary'))
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== CAT 控制 =====
        Column({ space: 12 }) {
          Row() {
            Text(I18n.t('radio.cat_control'))
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
            Blank()
            Button(I18n.t('common.refresh'))
              .height(26).fontSize(11)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_secondary'))
              .onClick(() => { this.refreshState(); })
          }
          .width('100%')

          // 频率输入
          Row({ space: 8 }) {
            TextInput({ text: this.freqMHz, placeholder: I18n.t('log.frequency') })
              .type(InputType.NUMBER_DECIMAL)
              .fontFamily('monospace')
              .onChange((v: string) => { this.freqMHz = v; })
              .layoutWeight(1)
            Button(I18n.t('radio.set'))
              .height(40).fontSize(12)
              .backgroundColor(Theme.color('accent'))
              .enabled(this.connected)
              .onClick(() => { this.applyManualFreq(); })
          }
          .width('100%')

          // 波段快捷
          Column({ space: 6 }) {
            Text(I18n.t('radio.quick_ft8'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Scroll() {
              Row({ space: 6 }) {
                ForEach(QUICK_FREQS, (item: RadioQuickFreq) => {
                Text(item.label)
                  .fontSize(11)
                  .fontColor(this.freqMHz === item.freq ? '#ffffff' : Theme.color('text_secondary'))
                  .backgroundColor(this.freqMHz === item.freq ? Theme.color('accent') : Theme.color('fill_bg'))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(10)
                  .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                  .responseRegion({ x: 0, y: -7, width: '100%', height: 40 })
                  .onClick(() => {
                    if (this.connected) {
                      this.applyFreq(parseFloat(item.freq));
                    } else {
                      this.freqMHz = item.freq;
                    }
                  })
                }, (item: RadioQuickFreq) => item.label)
              }
              .width('100%')
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .width('100%')
            .height(32)
          }

          // 模式
          Row({ space: 8 }) {
            Select(MODES.map((m: RadioMode): SelectOption => { return { value: m.toString() }; }))
              .selected(this.modeIndex)
              .value(MODES[this.modeIndex].toString())
              .onSelect((idx: number) => { this.modeIndex = idx; })
              .layoutWeight(1)
            Button(I18n.t('radio.apply'))
              .height(40).fontSize(12)
              .backgroundColor(Theme.color('accent'))
              .enabled(this.connected)
              .onClick(() => { this.applyMode(); })
            Row({ space: 4 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.dataMode })
                .onChange(() => { this.toggleDataMode(); })
              Text('DATA').fontSize(11).fontColor(Theme.color('text_secondary'))
            }
          }
          .width('100%')

          // PTT
          Button(this.pttOn ? I18n.t('radio.tx_stop') : I18n.t('radio.ptt'))
            .width('100%')
            .height(54)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .backgroundColor(this.pttOn ? Theme.color('danger') : Theme.color('success_strong'))
            .enabled(this.connected)
            .onClick(() => { this.togglePtt(); })
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 记忆频道 =====
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(I18n.t('radio.memory_channels'))
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
            Text(this.channels.length.toString() + I18n.t('radio.channel_unit'))
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Blank()
            Button(I18n.t('radio.new_channel'))
              .height(26).fontSize(11)
              .backgroundColor(Theme.color('success_strong'))
              .onClick(() => { this.openEditor(null); })
          }
          .width('100%')

          Scroll() {
            Row({ space: 6 }) {
              ForEach(MemoryChannelService.getGroups(this.channels), (g: string, idx: number) => {
                Text(g === '全部' ? I18n.t('radio.group_all') : g)
                  .fontSize(11)
                  .fontColor(this.selectedGroup === idx ? '#ffffff' : Theme.color('text_secondary'))
                  .backgroundColor(this.selectedGroup === idx ? Theme.color('accent') : Theme.color('fill_bg'))
                  .padding({ top: 4, bottom: 4, left: 10, right: 10 })
                  .borderRadius(10)
                  .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                  .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
                  .onClick(() => {
                    this.selectedGroup = idx;
                    this.updateFiltered();
                  })
              }, (g: string) => g)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .width('100%')
          .height(28)

          if (this.filteredChannels.length > 0) {
            Column({ space: 6 }) {
              ForEach(this.filteredChannels, (ch: MemoryChannel) => {
                Row({ space: 8 }) {
                  Column({ space: 1 }) {
                    Text(ch.name)
                      .fontSize(13).fontColor(Theme.color('text_primary'))
                    Text(MemoryChannelService.formatFreq(ch.freqMHz) + '  ' + ch.mode +
                      (ch.band !== '---' ? '  ' + ch.band : ''))
                      .fontSize(10).fontColor(Theme.color('text_secondary'))
                      .fontFamily('monospace')
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Button(I18n.t('radio.switch_btn'))
                    .height(24).fontSize(10)
                    .backgroundColor(Theme.color('accent'))
                    .responseRegion({ x: 0, y: -6, width: '100%', height: 36 })
                    .onClick(() => { this.recallChannel(ch); })
                  Button(I18n.t('common.delete'))
                    .height(24).fontSize(10)
                    .backgroundColor(Theme.color('danger'))
                    .responseRegion({ x: 0, y: -6, width: '100%', height: 36 })
                    .onClick(() => { this.deleteChannel(ch.id); })
                }
                .width('100%')
                .padding(8)
                .backgroundColor(Theme.color('page_bg'))
                .borderRadius(8)
                .stateStyles({ pressed: { .opacity(0.9) .scale({ x: 0.98, y: 0.98 }) } })
                .onClick(() => { this.openEditor(ch); })
              }, (ch: MemoryChannel) => ch.id.toString())
            }
          } else {
            Text(I18n.t('radio.no_channels'))
              .fontSize(11).fontColor(Theme.color('text_tertiary'))
          }

          if (this.showChannelEditor) {
            Column({ space: 8 }) {
              Text(this.editingId > 0 ? I18n.t('radio.edit_channel') : I18n.t('radio.new_channel_title'))
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              TextInput({ text: this.editName, placeholder: I18n.t('radio.channel_name_ph') })
                .fontSize(12)
                .onChange((v: string) => { this.editName = v; })
              Row({ space: 8 }) {
                TextInput({ text: this.editFreq, placeholder: I18n.t('log.frequency') })
                  .type(InputType.NUMBER_DECIMAL)
                  .fontSize(12).layoutWeight(1)
                  .onChange((v: string) => { this.editFreq = v; })
                Select(MODES.map((m: RadioMode): SelectOption => { return { value: m.toString() }; }))
                  .selected(this.editModeIdx)
                  .value(MODES[this.editModeIdx].toString())
                  .onSelect((idx: number) => { this.editModeIdx = idx; })
                  .width(100)
              }
              .width('100%')
              TextInput({ text: this.editNote, placeholder: I18n.t('radio.note_ph') })
                .fontSize(12)
                .onChange((v: string) => { this.editNote = v; })
              Row({ space: 8 }) {
                Button(I18n.t('common.cancel'))
                  .height(34).fontSize(12).layoutWeight(1)
                  .backgroundColor(Theme.color('fill_bg'))
                  .fontColor(Theme.color('text_primary'))
                  .onClick(() => { this.showChannelEditor = false; })
                Button(I18n.t('common.save'))
                  .height(34).fontSize(12).layoutWeight(1)
                  .backgroundColor(Theme.color('success_strong'))
                  .onClick(() => { this.saveChannel(); })
              }
              .width('100%')
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor(Theme.color('fill_bg'))
          }
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        Text(I18n.t('radio.tx_warning'))
          .fontSize(11)
          .fontColor(Theme.color('warning'))
          }
          .padding(16)
        }
        .width('100%')
        .height('100%')
        .edgeEffect(EdgeEffect.Spring)
      } else {
        Column({ space: 12 }) {
          SymbolGlyph($r('sys.symbol.laboratories'))
            .fontSize(40)
            .fontColor([Theme.color('text_tertiary')])
          Text(I18n.t('cat.exp_disabled_title'))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
          Text(I18n.t('cat.exp_disabled_hint'))
            .fontSize(12).fontColor(Theme.color('text_secondary')).textAlign(TextAlign.Center)
        }
        .width('100%')
        .height('100%')
        .padding(24)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.color('page_bg'))
  }
}

@Builder
export function RadioBuilder() {
  NavDestination() {
    RadioPage()
  }
  .title(I18n.t('title.radio'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
