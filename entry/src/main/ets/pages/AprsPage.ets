import { Theme } from '../common/Theme';
/**
 * APRS 页（v0.5.0 新增）
 * APRS-IS 连接、位置信标收发、附近站点列表、消息发送
 */
import { AprsService, AprsPosition, AprsMessage, AprsStation, AprsStatus } from '../common/AprsService';
import { LocationService } from '../common/LocationService';
import { gridToLatLng } from '../common/GridLocator';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

const SERVERS: string[] = AprsService.getServers();

@Component
export struct AprsPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State status: AprsStatus = 'disconnected';
  @State callsign: string = '';
  @State passcode: string = '';
  @State serverIdx: number = 0;
  @State filterRange: string = '50';

  @State stations: AprsStation[] = [];
  @State positions: AprsPosition[] = [];
  @State messages: AprsMessage[] = [];
  @State homeGrid: string = '';
  @State homeLat: number = 39.9042;
  @State homeLon: number = 116.4074;

  // 信标发送
  @State beaconComment: string = 'HamLink Mobile';
  @State statusText: string = 'On the air';

  // 消息发送
  @State msgTo: string = '';
  @State msgText: string = '';

  // 刷新计时
  private timerId: number = -1;
  private svc: AprsService = new AprsService();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeGrid(ctx).then((g: string) => {
      this.homeGrid = g;
      if (g !== '' && g.length >= 4) {
        const ll = gridToLatLng(g);
        this.homeLat = ll.lat;
        this.homeLon = ll.lon;
        this.updateFilter();
      }
    });
    LocationService.getHomeCallsign(ctx).then((c: string) => {
      this.callsign = c;
      if (c !== '') {
        this.passcode = AprsService.calculatePasscode(c).toString();
      }
    });

    // 设置回调
    this.svc.setCallbacks(
      (s: AprsStatus) => {
        this.status = s;
        if (s === 'connected') {
          this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.connected_toast') });
        }
      },
      (pos: AprsPosition) => {
        this.positions.unshift(pos);
        if (this.positions.length > 100) {
          this.positions.pop();
        }
        this.stations = this.svc.getStations();
      },
      (msg: AprsMessage) => {
        this.messages.unshift(msg);
        if (this.messages.length > 50) {
          this.messages.pop();
        }
      }
    );

    // 定时刷新站点列表（更新"最后听到"时间）
    this.timerId = setInterval(() => {
      if (this.status === 'connected') {
        this.stations = this.svc.getStations();
      }
    }, 5000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    this.svc.disconnect();
  }

  private updateFilter(): void {
    // APRS-IS 过滤器: r/lat/lon/radius（以本台为中心，半径km）
    const filter = 'r/' + this.homeLat.toFixed(2) + '/' + this.homeLon.toFixed(2) + '/' + this.filterRange;
    this.svc.setFilter(filter);
  }

  private async doConnect(): Promise<void> {
    if (this.callsign === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.callsign_required') });
      return;
    }
    const pc = parseInt(this.passcode, 10);
    this.svc.setCallsign(this.callsign, isNaN(pc) ? -1 : pc);
    this.svc.setServer(SERVERS[this.serverIdx]);
    this.updateFilter();
    const ok = await this.svc.connect();
    if (!ok) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.connect_fail') });
    }
  }

  private async doDisconnect(): Promise<void> {
    await this.svc.disconnect();
  }

  private async sendBeacon(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.connect_first') });
      return;
    }
    const ok = await this.svc.sendPositionBeacon(
      this.homeLat, this.homeLon, this.beaconComment, '/', '>'
    );
    this.getUIContext().getPromptAction().showToast({ message: ok ? I18n.t('aprs.beacon_sent') : I18n.t('aprs.send_fail') });
  }

  private async sendGridBeacon(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.connect_first') });
      return;
    }
    if (this.homeGrid === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.grid_required') });
      return;
    }
    const ok = await this.svc.sendGridBeacon(this.homeGrid, this.beaconComment);
    this.getUIContext().getPromptAction().showToast({ message: ok ? I18n.t('aprs.grid_beacon_sent') : I18n.t('aprs.send_fail') });
  }

  private async sendStatus(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.connect_first') });
      return;
    }
    if (this.statusText === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.status_required') });
      return;
    }
    const ok = await this.svc.sendStatus(this.statusText);
    this.getUIContext().getPromptAction().showToast({ message: ok ? I18n.t('aprs.status_sent') : I18n.t('aprs.send_fail') });
  }

  private async sendMsg(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.connect_first') });
      return;
    }
    if (this.msgTo === '' || this.msgText === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.msg_required') });
      return;
    }
    const ok = await this.svc.sendTextMessage(this.msgTo, this.msgText);
    if (ok) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.msg_sent') });
      this.msgText = '';
    } else {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.send_fail') });
    }
  }

  private statusText2(s: AprsStatus): string {
    switch (s) {
      case 'disconnected': return I18n.t('aprs.status_disconnected');
      case 'connecting': return I18n.t('aprs.status_connecting');
      case 'connected': return I18n.t('aprs.status_connected');
      case 'error': return I18n.t('aprs.status_error');
    }
    return I18n.t('aprs.status_unknown');
  }

  private statusColor(s: AprsStatus): ResourceColor {
    switch (s) {
      case 'connected': return Theme.color('success');
      case 'connecting': return Theme.color('warning');
      case 'error': return Theme.color('danger');
      default: return Theme.color('text_secondary');
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text('Automatic Packet Reporting System')
          .fontSize(11).fontColor(Theme.color('text_secondary'))

        // ===== 连接状态 =====
        Row({ space: 10 }) {
          Text(this.statusText2(this.status))
            .fontSize(14)
            .fontColor(this.statusColor(this.status))
            .layoutWeight(1)
          if (this.status === 'connected' || this.status === 'connecting') {
            Button(I18n.t('common.disconnect'))
              .height(32).fontSize(12)
              .backgroundColor(Theme.color('danger'))
              .onClick(() => { this.doDisconnect(); })
          } else {
            Button(I18n.t('common.connect'))
              .height(32).fontSize(12)
              .backgroundColor(Theme.color('success_strong'))
              .onClick(() => { this.doConnect(); })
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(10)

        // ===== 配置 =====
        Column({ space: 10 }) {
          Text(I18n.t('aprs.config_title'))
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Row({ space: 10 }) {
            Text(I18n.t('log.callsign')).fontSize(12).fontColor(Theme.color('text_secondary')).width(50)
            TextInput({ text: this.callsign, placeholder: I18n.t('aprs.your_call_ph') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.callsign = v; })
          }
          .width('100%')

          Row({ space: 10 }) {
            Text('Passcode').fontSize(12).fontColor(Theme.color('text_secondary')).width(50)
            TextInput({ text: this.passcode, placeholder: I18n.t('aprs.passcode_ph') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => {
                this.passcode = v;
                if (this.callsign !== '' && v === '') {
                  this.passcode = AprsService.calculatePasscode(this.callsign).toString();
                }
              })
          }
          .width('100%')

          Row({ space: 10 }) {
            Text(I18n.t('dx.server')).fontSize(12).fontColor(Theme.color('text_secondary')).width(50)
            Select(SERVERS.map((s: string): SelectOption => { return { value: s }; }))
              .selected(this.serverIdx)
              .value(SERVERS[this.serverIdx])
              .onSelect((idx: number) => { this.serverIdx = idx; })
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 10 }) {
            Text(I18n.t('aprs.radius_km')).fontSize(12).fontColor(Theme.color('text_secondary')).width(60)
            TextInput({ text: this.filterRange, placeholder: '50' })
              .type(InputType.Number)
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .width(80)
              .onChange((v: string) => {
                this.filterRange = v;
                this.updateFilter();
              })
            Text(I18n.t('aprs.home_prefix') + this.homeGrid)
              .fontSize(11).fontColor(Theme.color('text_secondary'))
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 信标发送 =====
        Column({ space: 10 }) {
          Text(I18n.t('aprs.beacon_title'))
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          TextInput({ text: this.beaconComment, placeholder: I18n.t('aprs.beacon_comment_ph') })
            .fontSize(13)
            .backgroundColor(Theme.color('fill_bg'))
            .fontColor(Theme.color('text_primary'))
            .onChange((v: string) => { this.beaconComment = v; })

          Row({ space: 8 }) {
            Button(I18n.t('aprs.send_position'))
              .height(36).fontSize(12)
              .backgroundColor(Theme.color('accent'))
              .layoutWeight(1)
              .onClick(() => { this.sendBeacon(); })
            Button(I18n.t('aprs.grid_beacon_btn'))
              .height(36).fontSize(12)
              .backgroundColor(Theme.color('success_strong'))
              .layoutWeight(1)
              .onClick(() => { this.sendGridBeacon(); })
          }
          .width('100%')

          Row({ space: 8 }) {
            TextInput({ text: this.statusText, placeholder: I18n.t('aprs.status_text_ph') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.statusText = v; })
            Button(I18n.t('aprs.send'))
              .height(36).fontSize(12)
              .backgroundColor(Theme.color('border'))
              .onClick(() => { this.sendStatus(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 消息发送 =====
        Column({ space: 10 }) {
          Text(I18n.t('aprs.messages_title'))
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Row({ space: 8 }) {
            TextInput({ text: this.msgTo, placeholder: I18n.t('aprs.msg_to_ph') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .width(120)
              .onChange((v: string) => { this.msgTo = v.toUpperCase(); })
            TextInput({ text: this.msgText, placeholder: I18n.t('aprs.msg_text_ph') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.msgText = v; })
          }
          .width('100%')

          Button(I18n.t('aprs.send_msg'))
            .height(36).fontSize(12)
            .backgroundColor(Theme.color('accent'))
            .onClick(() => { this.sendMsg(); })
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 消息列表 =====
        if (this.messages.length > 0) {
          Column({ space: 6 }) {
            Text(I18n.t('aprs.received_msgs_prefix') + this.messages.length.toString() + I18n.t('aprs.received_msgs_suffix'))
              .fontSize(13).fontColor(Theme.color('text_secondary'))
            ForEach(this.messages.slice(0, 10), (msg: AprsMessage) => {
              Column() {
                Row() {
                  Text(msg.from + ' → ' + msg.to)
                    .fontSize(12).fontColor(Theme.color('accent_light'))
                  Text(AprsService.formatLastHeard(msg.timestamp))
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                }
                .width('100%')
                .justifyContent(FlexAlign.SpaceBetween)
                Text(msg.text)
                  .fontSize(12).fontColor(Theme.color('text_primary'))
                  .width('100%')
                  .margin({ top: 2 })
              }
              .width('100%')
              .padding(8)
              .backgroundColor(Theme.color('page_bg'))
              .borderRadius(6)
            }, (msg: AprsMessage) => msg.timestamp.toString())
          }
          .width('100%')
          .padding(12)
          .backgroundColor(Theme.color('card_bg'))
          .borderRadius(10)
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 附近站点 =====
        Column({ space: 6 }) {
          Text(I18n.t('aprs.nearby_prefix') + this.stations.length.toString() + I18n.t('aprs.nearby_suffix'))
            .fontSize(13).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          if (this.stations.length === 0) {
            Text(I18n.t('aprs.nearby_empty'))
              .fontSize(12).fontColor(Theme.color('text_tertiary'))
          } else {
            ForEach(this.stations.slice(0, 30), (st: AprsStation) => {
              Row({ space: 8 }) {
                Column() {
                  Text(st.callsign + (st.isDirect ? I18n.t('aprs.direct') : ''))
                    .fontSize(12).fontColor(st.isDirect ? Theme.color('success') : Theme.color('text_primary'))
                  if (st.position !== null) {
                    Text(st.position.lat.toFixed(2) + '°, ' + st.position.lon.toFixed(2) + '°')
                      .fontSize(10).fontColor(Theme.color('text_secondary'))
                      .fontFamily('monospace')
                  }
                  if (st.position !== null && st.position.comment !== '') {
                    Text(st.position.comment)
                      .fontSize(10).fontColor(Theme.color('text_tertiary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column() {
                  Text(st.packets.toString() + I18n.t('aprs.packets_suffix'))
                    .fontSize(10).fontColor(Theme.color('text_secondary'))
                  Text(AprsService.formatLastHeard(st.lastHeard))
                    .fontSize(10).fontColor(Theme.color('text_tertiary'))
                }
                .alignItems(HorizontalAlign.End)
              }
              .width('100%')
              .padding(8)
              .backgroundColor(Theme.color('page_bg'))
              .borderRadius(6)
            }, (st: AprsStation) => st.callsign)
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(10)
        .alignItems(HorizontalAlign.Start)

        Text(I18n.t('aprs.license_warning'))
          .fontSize(11).fontColor(Theme.color('warning'))
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.color('page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function AprsBuilder() {
  NavDestination() {
    AprsPage()
  }
  .title(I18n.t('title.aprs'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
