import { Theme } from '../common/Theme';
/**
 * APRS 页（v0.5.0 新增）
 * APRS-IS 连接、位置信标收发、附近站点列表、消息发送
 */
import { AprsService, AprsPosition, AprsMessage, AprsStation, AprsStatus, AprsConfig, AprsBeaconPrefs } from '../common/AprsService';
import { MapComponent, map, mapCommon } from '@kit.MapKit';
import { AsyncCallback, BusinessError } from '@kit.BasicServicesKit';
import { LocationService } from '../common/LocationService';
import { gridToLatLng } from '../common/GridLocator';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

const SERVERS: string[] = AprsService.getServers();

/** 信标图标候选 */
interface BeaconIcon {
  icon: Resource;
  table: string;
  code: string;
}

@Component
export struct AprsPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State status: AprsStatus = 'disconnected';
  @State callsign: string = '';
  @State passcode: string = '';
  @State serverIdx: number = 0;
  @State filterRange: string = '300';

  @State stations: AprsStation[] = [];
  @State positions: AprsPosition[] = [];
  @State messages: AprsMessage[] = [];
  @State homeGrid: string = '';
  @State homeLat: number = 39.9042;
  @State homeLon: number = 116.4074;
  /** 地图中心/过滤器中心：优先定位服务实际位置，其次设置网格 */
  @State centerLat: number = 39.9042;
  @State centerLon: number = 116.4074;
  private centerFromLocate: boolean = false;
  @State serverNotice: string = '';
  @State mapAuthFail: boolean = false;
  private mapCtl: map.MapComponentController | null = null;
  private mapOptions?: mapCommon.MapOptions;
  private mapCallback?: AsyncCallback<map.MapComponentController>;
  /** 信标图标候选（官方 APRS 符号） */
  private beaconIcons: BeaconIcon[] = [
    { icon: $r('app.media.aprs_icon_house'), table: '/', code: '-' },
    { icon: $r('app.media.aprs_icon_car'), table: '/', code: '>' },
    { icon: $r('app.media.aprs_icon_person'), table: '/', code: '[' },
    { icon: $r('app.media.aprs_icon_wx'), table: '/', code: '_' },
    { icon: $r('app.media.aprs_icon_balloon'), table: '/', code: 'O' },
    { icon: $r('app.media.aprs_icon_boat'), table: '/', code: 'Y' },
    { icon: $r('app.media.aprs_icon_aircraft'), table: '/', code: '^' },
    { icon: $r('app.media.aprs_icon_truck'), table: '/', code: 'k' },
    { icon: $r('app.media.aprs_icon_van'), table: '/', code: 'v' },
    { icon: $r('app.media.aprs_icon_jeep'), table: '/', code: 'j' },
    { icon: $r('app.media.aprs_icon_bus'), table: '/', code: 'U' },
    { icon: $r('app.media.aprs_icon_moto'), table: '/', code: '<' },
    { icon: $r('app.media.aprs_icon_digi'), table: '/', code: '#' },
    { icon: $r('app.media.aprs_icon_dot'), table: '/', code: '/' }
  ];

  // 信标发送
  @State beaconComment: string = 'HamLink Mobile';
  @State beaconSsid: string = '';
  @State beaconSymTable: string = '/';
  @State beaconSymCode: string = '>';
  @State statusText: string = 'On the air';

  // 消息发送
  @State msgTo: string = '';
  @State msgText: string = '';

  // 刷新计时
  private timerId: number = -1;
  private svc: AprsService = new AprsService();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // Map Kit 卫星图初始化（鉴权失败自动回退矢量图）
    this.mapOptions = {
      mapType: mapCommon.MapType.HYBRID,
      position: {
        target: { latitude: this.centerLat, longitude: this.centerLon },
        zoom: 15
      },
      zoomControlsEnabled: false,
      zoomGesturesEnabled: true,
      scaleControlsEnabled: true,
      myLocationControlsEnabled: false
    };
    this.mapCallback = (err, ctl) => {
      if (!err) {
        this.mapCtl = ctl;
        this.refreshMapMarkers();
      } else {
        this.mapAuthFail = true;
        this.getUIContext().getPromptAction().showToast({ message: I18n.t('aprs.map_auth_fail') });
      }
    };
    LocationService.getHomeGrid(ctx).then((g: string) => {
      this.homeGrid = g;
      if (g !== '' && g.length >= 4) {
        const ll = gridToLatLng(g);
        this.homeLat = ll.lat;
        this.homeLon = ll.lon;
        if (!this.centerFromLocate) {
          this.centerLat = ll.lat;
          this.centerLon = ll.lon;
        }
        this.updateFilter();
        this.centerMap();
        this.refreshMapMarkers();
      }
    });
    // 地图中心优先使用定位服务实际位置；失败/未授权则保持设置网格
    this.locateCenter(ctx);
    LocationService.getHomeCallsign(ctx).then((c: string) => {
      this.callsign = c;
      if (c !== '' && this.passcode.trim() === '') {
        this.passcode = AprsService.calculatePasscode(c).toString();
      }
    });
    AprsService.loadBeaconPrefs(ctx).then((bp: AprsBeaconPrefs) => {
      this.beaconSsid = bp.ssid;
      this.beaconSymTable = bp.symbolTable;
      this.beaconSymCode = bp.symbolCode;
    });
    AprsService.loadConfig(ctx).then((cfg: AprsConfig) => {
      this.serverIdx = Math.max(0, Math.min(SERVERS.length - 1, cfg.serverIdx));
      this.filterRange = cfg.radiusKm.trim() === '' ? '300' : cfg.radiusKm;
      this.passcode = cfg.passcode;
      if (this.passcode.trim() === '' && this.callsign !== '') {
        this.passcode = AprsService.calculatePasscode(this.callsign).toString();
      }
      this.updateFilter();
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
        this.refreshMapMarkers();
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
        this.serverNotice = this.svc.getServerNotice();
        this.refreshMapMarkers();
      }
    }, 5000);
  }

  /** SSID 选项列表 */
  private ssidOptions(): string[] {
    const out: string[] = [I18n.t('aprs.ssid_none')];
    for (let i = 1; i <= 15; i++) {
      out.push('-' + i.toString());
    }
    return out;
  }

  /** 当前 SSID 对应的选项索引 */
  private ssidIndex(): number {
    if (this.beaconSsid === '') {
      return 0;
    }
    const n = parseInt(this.beaconSsid, 10);
    return isNaN(n) || n < 1 || n > 15 ? 0 : n;
  }

  /** 保存信标 SSID / 图标选择 */
  private async saveBeaconChoices(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const prefs: AprsBeaconPrefs = {
      ssid: this.beaconSsid,
      symbolTable: this.beaconSymTable,
      symbolCode: this.beaconSymCode
    };
    await AprsService.saveBeaconPrefs(ctx, prefs);
  }

  /** 获取定位服务实际位置作为地图/过滤器中心（失败则用设置网格） */
  private async locateCenter(ctx: common.UIAbilityContext): Promise<void> {
    try {
      await new Promise<void>((resolve) => {
        abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
          ctx, ['ohos.permission.LOCATION', 'ohos.permission.APPROXIMATELY_LOCATION']
        ).then(() => { resolve(); }).catch(() => { resolve(); });
      });
      const res = await LocationService.getCurrentLocation();
      this.centerLat = res.lat;
      this.centerLon = res.lon;
      this.centerFromLocate = true;
      if (this.homeGrid === '') {
        this.homeLat = res.lat;
        this.homeLon = res.lon;
      }
      this.updateFilter();
      this.centerMap();
      this.refreshMapMarkers();
    } catch (_e) {
      // 定位不可用：保持设置网格位置
    }
  }

  /** 相机移动到当前中心 */
  private centerMap(): void {
    if (this.mapCtl === null) {
      return;
    }
    const cp: mapCommon.CameraPosition = {
      target: { latitude: this.centerLat, longitude: this.centerLon },
      zoom: 15
    };
    this.mapCtl.animateCamera(map.newCameraPosition(cp), 300);
  }

  /** 放大/缩小一级（围绕当前视野中心） */
  private zoomBy(delta: number): void {
    if (this.mapCtl === null) {
      return;
    }
    const cam = this.mapCtl.getCameraPosition();
    const cp: mapCommon.CameraPosition = {
      target: cam.target,
      zoom: Math.max(2, Math.min(20, cam.zoom + delta))
    };
    this.mapCtl.animateCamera(map.newCameraPosition(cp), 200);
  }

  /** 刷新 Map Kit 标记（本台 + 所有有位置的 APRS 站点） */
  private refreshMapMarkers(): void {
    if (this.mapCtl === null) {
      return;
    }
    const ctl = this.mapCtl;
    ctl.clear();
    const homeMk: mapCommon.MarkerOptions = {
      position: { latitude: this.homeLat, longitude: this.homeLon },
      icon: $r('app.media.aprs_icon_house'),
      anchorU: 0.5,
      anchorV: 0.5,
      title: I18n.t('clock.home_qth'),
      clickable: true
    };
    ctl.addMarker(homeMk).catch((_e: BusinessError) => {});
    for (const st of this.stations) {
      const p = st.position;
      if (p === null) {
        continue;
      }
      const mk: mapCommon.MarkerOptions = {
        position: { latitude: p.lat, longitude: p.lon },
        icon: this.markerIcon(p.symbol),
        anchorU: 0.5,
        anchorV: 0.5,
        title: st.callsign,
        snippet: p.comment,
        clickable: true
      };
      ctl.addMarker(mk).catch((_e: BusinessError) => {});
    }
  }

  /** APRS 符号码 → 标准标记图标 */
  private markerIcon(symbol: string): Resource {
    const code = symbol.length >= 2 ? symbol.charAt(1) : '';
    if (code === '>' || code === 'k' || code === 'v' || code === 'U' || code === 'j' || code === 'J' ||
      code === 'm' || code === 'u' || code === 'R') {
      return $r('app.media.aprs_icon_car');
    }
    if (code === '[') {
      return $r('app.media.aprs_icon_person');
    }
    if (code === '-') {
      return $r('app.media.aprs_icon_house');
    }
    if (code === '_') {
      return $r('app.media.aprs_icon_wx');
    }
    if (code === '^') {
      return $r('app.media.aprs_icon_aircraft');
    }
    if (code === 'O') {
      return $r('app.media.aprs_icon_balloon');
    }
    if (code === 'Y' || code === 'y') {
      return $r('app.media.aprs_icon_boat');
    }
    if (code === '#' || code === 'n' || code === '&') {
      return $r('app.media.aprs_icon_digi');
    }
    return $r('app.media.aprs_icon_dot');
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    this.mapCtl = null;
    this.svc.disconnect();
  }

  private updateFilter(): void {
    // APRS-IS 过滤器: r/lat/lon/radius（以地图中心：定位位置或设置网格）
    const filter = 'r/' + this.centerLat.toFixed(2) + '/' + this.centerLon.toFixed(2) + '/' + this.filterRange;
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
      this.homeLat, this.homeLon, this.beaconComment, this.beaconSymTable, this.beaconSymCode, this.beaconSsid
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
    const ok = await this.svc.sendGridBeacon(this.homeGrid, this.beaconComment, this.beaconSymTable, this.beaconSymCode, this.beaconSsid);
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

        // ===== 站点地图 =====
        Column({ space: 8 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.map'))
              .fontSize(16)
              .fontColor([Theme.color('accent')])
            Text(I18n.t('aprs.map_title'))
              .fontSize(13).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
          }
          .width('100%')

          Stack({ alignContent: Alignment.BottomEnd }) {
            MapComponent({
              mapOptions: this.mapOptions,
              mapCallback: this.mapCallback
            })
              .width('100%')
              .height(420)
              .borderRadius(10)

            // 缩放按钮（右下角）
            Column({ space: 8 }) {
              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.plus'))
                  .fontSize(17)
                  .fontColor([Theme.color('text_primary')])
              }
              .width(36)
              .height(36)
              .backgroundColor(Theme.color('card_bg'))
              .shadow({ radius: 8, color: '#33000000', offsetY: 2 })
              .onClick(() => { this.zoomBy(1); })

              Button({ type: ButtonType.Circle }) {
                SymbolGlyph($r('sys.symbol.minus'))
                  .fontSize(17)
                  .fontColor([Theme.color('text_primary')])
              }
              .width(36)
              .height(36)
              .backgroundColor(Theme.color('card_bg'))
              .shadow({ radius: 8, color: '#33000000', offsetY: 2 })
              .onClick(() => { this.zoomBy(-1); })
            }
            .margin({ right: 10, bottom: 10 })
          }
          .width('100%')
          .height(420)
          .borderRadius(10)
          .clip(true)

          if (this.mapAuthFail) {
            Text(I18n.t('aprs.map_auth_fail'))
              .fontSize(10).fontColor(Theme.color('warning'))
              .width('100%')
          }

          if (this.stations.length === 0) {
            Text(I18n.t('aprs.nearby_empty'))
              .fontSize(11).fontColor(Theme.color('text_tertiary'))
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(10)
        .alignItems(HorizontalAlign.Start)

        // ===== 连接参数（在「设置 → APRS-IS 配置」中修改） =====
        Column({ space: 4 }) {
          Row({ space: 10 }) {
            Text(I18n.t('aprs.server_prefix') + AprsService.getServers()[this.serverIdx])
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Text(I18n.t('set.aprs_radius') + ': ' + this.filterRange + ' km')
              .fontSize(11).fontColor(Theme.color('text_secondary'))
            Blank()
            Text(this.homeGrid)
              .fontSize(11).fontColor(Theme.color('text_tertiary'))
          }
          .width('100%')

          if (this.serverNotice !== '' && this.status === 'connected') {
            Text(this.serverNotice)
              .fontSize(10).fontColor(Theme.color('text_tertiary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .fontFamily('monospace')
              .width('100%')
          }
        }
        .width('100%')
        .padding(10)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(10)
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

          Row({ space: 10 }) {
            Text(I18n.t('aprs.beacon_ssid'))
              .fontSize(12).fontColor(Theme.color('text_secondary')).width(70)
            Select(this.ssidOptions().map((s: string): SelectOption => { return { value: s }; }))
              .selected(this.ssidIndex())
              .value(this.ssidOptions()[this.ssidIndex()])
              .onSelect((idx: number) => {
                this.beaconSsid = idx === 0 ? '' : idx.toString();
                this.saveBeaconChoices();
              })
              .layoutWeight(1)
          }
          .width('100%')

          Text(I18n.t('aprs.beacon_icon'))
            .fontSize(12).fontColor(Theme.color('text_secondary'))
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.beaconIcons, (it: BeaconIcon) => {
                Row() {
                  Image(it.icon)
                    .width(22).height(22)
                    .objectFit(ImageFit.Contain)
                }
                .padding(4)
                .borderRadius(8)
                .backgroundColor(this.beaconSymCode === it.code ? Theme.color('accent_soft') : Theme.color('fill_bg'))
                .border({
                  width: this.beaconSymCode === it.code ? 1.5 : 1,
                  color: this.beaconSymCode === it.code ? Theme.color('accent') : Theme.color('border')
                })
                .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                .onClick(() => {
                  this.beaconSymTable = it.table;
                  this.beaconSymCode = it.code;
                  this.saveBeaconChoices();
                })
              }, (it: BeaconIcon) => it.code)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .width('100%')
          .height(36)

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
  .title(I18n.t('title.aprs'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
