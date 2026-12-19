import { Theme, ThemeOption } from '../common/Theme';
/**
 * 设置页（v0.4.2 新增）
 * 统一管理本台信息、数据备份/恢复、语言切换、关于
 * v1.0.2：文本接入 I18n，语言切换即时生效（@StorageProp('app_lang') 驱动刷新）
 */
import { common, bundleManager } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LocationService } from '../common/LocationService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng } from '../common/GridLocator';
import { DbService } from '../common/DbService';
import { QsoAnalyzer } from '../common/QsoAnalyzer';
import { I18n, Lang } from '../common/I18n';
import { ExperimentFlags } from '../common/ExperimentFlags';
import { AprsService, AprsConfig } from '../common/AprsService';

@Component
export struct SettingsPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State homeCallsign: string = '';
  @State homeGrid: string = '';
  @State dxccInfo: string = '';
  @State qsoCount: number = 0;
  @State showAbout: boolean = false;
  @State activeTheme: string = Theme.current();
  /** 跟随 AppStorage('app_lang')，语言切换时触发本页重新渲染 */
  @StorageProp('app_lang') appLang: string = 'zh';
  /** 实验功能开关：CAT 控制 */
  @StorageLink('exp_cat_enabled') expCat: boolean = false;
  @State aprsServerIdx: number = 0;
  @State aprsPasscode: string = '';
  @State aprsRadius: string = '300';
  @State mapCustomOn: boolean = false;
  @State mapTileUrl: string = '';
  @State mapTileSubs: string = '';
  @State mapTileAttr: string = '';

  aboutToAppear(): void {
    this.loadSettings();
  }

  private async loadSettings(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.homeCallsign = await LocationService.getHomeCallsign(ctx);
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    this.updateDxccPreview();
    const cfg = await AprsService.loadConfig(ctx);
    this.aprsServerIdx = Math.max(0, Math.min(AprsService.getServers().length - 1, cfg.serverIdx));
    this.aprsPasscode = cfg.passcode;
    if (this.aprsPasscode.trim() === '' && this.homeCallsign !== '') {
      this.aprsPasscode = AprsService.calculatePasscode(this.homeCallsign).toString();
    }
    this.aprsRadius = cfg.radiusKm === '' ? '300' : cfg.radiusKm;
    const pref = await preferences.getPreferences(ctx, 'hamlink_settings');
    this.mapCustomOn = (pref.getSync('map_custom_enabled', false) as boolean);
    this.mapTileUrl = (pref.getSync('map_tile_url', '') as string);
    this.mapTileSubs = (pref.getSync('map_tile_subs', '') as string);
    this.mapTileAttr = (pref.getSync('map_tile_attr', '') as string);
  }

  /** 保存自定义地图瓦片配置 */
  private async saveMapTileConfig(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const pref = await preferences.getPreferences(ctx, 'hamlink_settings');
    pref.putSync('map_custom_enabled', this.mapCustomOn);
    pref.putSync('map_tile_url', this.mapTileUrl.trim());
    pref.putSync('map_tile_subs', this.mapTileSubs.trim());
    pref.putSync('map_tile_attr', this.mapTileAttr.trim());
    await pref.flush();
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('set.saved') });
  }

  /** 保存 APRS-IS 配置 */
  private async saveAprsConfig(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    let pc = this.aprsPasscode.trim();
    if (pc === '' && this.homeCallsign !== '') {
      pc = AprsService.calculatePasscode(this.homeCallsign).toString();
      this.aprsPasscode = pc;
    }
    const cfg: AprsConfig = {
      serverIdx: this.aprsServerIdx,
      passcode: pc,
      radiusKm: this.aprsRadius.trim() === '' ? '300' : this.aprsRadius.trim()
    };
    await AprsService.saveConfig(ctx, cfg);
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('set.saved') });
  }

  private updateDxccPreview(): void {
    const cs = this.homeCallsign.trim().toUpperCase();
    if (cs.length >= 2) {
      const ent = lookupDxcc(cs);
      if (ent !== null) {
        this.dxccInfo = `${ent.flag} ${ent.name} · CQ${ent.cqZone} · ITU${ent.ituZone} · ${ent.continent}`;
        return;
      }
    }
    this.dxccInfo = '';
  }

  private async saveSettings(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const grid = this.homeGrid.trim().toUpperCase();
    const cs = this.homeCallsign.trim().toUpperCase();

    await LocationService.saveHomeCallsign(ctx, cs);
    await LocationService.saveHomeGrid(ctx, grid);

    if (grid.length >= 4) {
      const ll = gridToLatLng(grid);
      await LocationService.saveHomeLatLng(ctx, ll.lat, ll.lon);
    }

    this.updateDxccPreview();
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('set.saved') });
  }

  /** 主题名本地化 */
  private themeName(opt: ThemeOption): string {
    if (opt.id === 'system') {
      return I18n.t('theme.system');
    }
    if (opt.id === 'ocean') {
      return I18n.t('theme.ocean');
    }
    if (opt.id === 'forest') {
      return I18n.t('theme.forest');
    }
    if (opt.id === 'sunset') {
      return I18n.t('theme.sunset');
    }
    if (opt.id === 'midnight') {
      return I18n.t('theme.midnight');
    }
    return opt.name;
  }

  private pickTheme(id: string): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // 先应用主题色板，再更新本地状态触发重绘（顺序反了会用旧色板重建）
    Theme.setTheme(id, ctx);
    this.activeTheme = id;
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // ===== 主题 =====
        Column({ space: 10 }) {
          Text(I18n.t('theme.title'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
          Scroll() {
            Row({ space: 10 }) {
              ForEach(Theme.OPTIONS, (opt: ThemeOption) => {
                Column({ space: 6 }) {
                  Row()
                    .width(34).height(34)
                    .borderRadius(17)
                    .backgroundColor(opt.accent)
                  Text(this.themeName(opt))
                    .fontSize(11)
                    .fontColor(this.activeTheme === opt.id
                      ? Theme.color('accent') : Theme.color('text_secondary'))
                }
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor(Theme.color('fill_bg'))
                .border({
                  width: this.activeTheme === opt.id ? 2 : 1,
                  color: this.activeTheme === opt.id ? opt.accent : Theme.color('border')
                })
                .stateStyles({ pressed: { .opacity(0.8) .scale({ x: 0.97, y: 0.97 }) } })
                .onClick(() => { this.pickTheme(opt.id); })
              }, (opt: ThemeOption) => opt.id)
            }
          }
          .width('100%')
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .align(Alignment.Start)
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 本台信息 =====
        Column({ space: 10 }) {
          Text(I18n.t('set.station'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          TextInput({ text: this.homeCallsign, placeholder: I18n.t('set.callsign_ph') })
            .onChange((v: string) => {
              this.homeCallsign = v;
              this.updateDxccPreview();
            })
            .width('100%')

          if (this.dxccInfo !== '') {
            Text(this.dxccInfo).fontSize(12).fontColor(Theme.color('success')).width('100%')
          }

          TextInput({ text: this.homeGrid, placeholder: I18n.t('set.grid_ph') })
            .onChange((v: string) => { this.homeGrid = v; })
            .width('100%')

          Row({ space: 8 }) {
            Text(I18n.t('set.locate_hint'))
              .fontSize(11).fontColor(Theme.color('text_secondary')).layoutWeight(1)
            Button(I18n.t('common.save'))
              .height(32)
              .backgroundColor(Theme.color('accent'))
              .onClick(() => { this.saveSettings(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 数据管理 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.data'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Row({ space: 8 }) {
            Text(I18n.t('set.backup_row'))
              .fontSize(13).fontColor(Theme.color('text_primary')).layoutWeight(1)
            Button(I18n.t('set.export_adif'))
              .height(32).fontSize(11)
              .onClick(() => { this.exportBackup(); })
          }
          .width('100%')

          Text(I18n.t('set.backup_hint'))
            .fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 语言设置 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.lang_title'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Row({ space: 12 }) {
            Button('中文')
              .height(32).fontSize(12)
              .backgroundColor(I18n.isZh() ? Theme.color('accent') : Theme.color('fill_bg'))
              .onClick(() => { this.switchLang(true); })
            Button('English')
              .height(32).fontSize(12)
              .backgroundColor(!I18n.isZh() ? Theme.color('accent') : Theme.color('fill_bg'))
              .onClick(() => { this.switchLang(false); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 实验功能 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.exp_title'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(I18n.t('set.exp_cat'))
                .fontSize(13).fontColor(Theme.color('text_primary'))
              Text(I18n.t('set.exp_cat_hint'))
                .fontSize(11).fontColor(Theme.color('text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.expCat })
              .onChange((on: boolean) => { this.toggleExpCat(on); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== APRS-IS 配置 =====
        Column({ space: 10 }) {
          Text(I18n.t('set.aprs_title'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

          Row({ space: 10 }) {
            Text(I18n.t('set.aprs_server'))
              .fontSize(12).fontColor(Theme.color('text_secondary')).width(90)
            Select(AprsService.getServers().map((s: string): SelectOption => { return { value: s }; }))
              .selected(this.aprsServerIdx)
              .value(AprsService.getServers()[this.aprsServerIdx])
              .onSelect((idx: number) => {
                this.aprsServerIdx = idx;
                this.saveAprsConfig();
              })
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 10 }) {
            Text(I18n.t('set.aprs_passcode'))
              .fontSize(12).fontColor(Theme.color('text_secondary')).width(90)
            TextInput({ text: this.aprsPasscode, placeholder: I18n.t('aprs.passcode_ph') })
              .type(InputType.Number)
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.aprsPasscode = v; })
              .onSubmit(() => { this.saveAprsConfig(); })
          }
          .width('100%')

          Row({ space: 10 }) {
            Text(I18n.t('set.aprs_radius'))
              .fontSize(12).fontColor(Theme.color('text_secondary')).width(90)
            TextInput({ text: this.aprsRadius, placeholder: '300' })
              .type(InputType.Number)
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.aprsRadius = v; })
              .onSubmit(() => { this.saveAprsConfig(); })
          }
          .width('100%')

          Row({ space: 8 }) {
            Text(I18n.t('set.aprs_hint'))
              .fontSize(11).fontColor(Theme.color('text_secondary')).layoutWeight(1)
            Button(I18n.t('common.save'))
              .height(32)
              .backgroundColor(Theme.color('accent'))
              .onClick(() => { this.saveAprsConfig(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 自定义地图瓦片 =====
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            Text(I18n.t('set.map_custom_title'))
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.mapCustomOn })
              .selectedColor(Theme.color('success'))
              .width(38).height(22)
              .onChange((on: boolean) => {
                this.mapCustomOn = on;
                this.saveMapTileConfig();
              })
          }
          .width('100%')

          TextInput({ text: this.mapTileUrl, placeholder: I18n.t('set.map_tile_url') })
            .fontSize(12)
            .backgroundColor(Theme.color('fill_bg'))
            .fontColor(Theme.color('text_primary'))
            .onChange((v: string) => { this.mapTileUrl = v; })
            .width('100%')

          Row({ space: 10 }) {
            TextInput({ text: this.mapTileSubs, placeholder: I18n.t('set.map_tile_subs') })
              .fontSize(12)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .onChange((v: string) => { this.mapTileSubs = v; })
              .layoutWeight(1)
            TextInput({ text: this.mapTileAttr, placeholder: I18n.t('set.map_tile_attr') })
              .fontSize(12)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .onChange((v: string) => { this.mapTileAttr = v; })
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 8 }) {
            Text(I18n.t('set.map_custom_hint'))
              .fontSize(11).fontColor(Theme.color('text_secondary')).layoutWeight(1)
            Button(I18n.t('common.save'))
              .height(32)
              .backgroundColor(Theme.color('accent'))
              .onClick(() => { this.saveMapTileConfig(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 同步状态 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.sync_status'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
          Text(I18n.t('set.sync_hint1'))
            .fontSize(12).fontColor(Theme.color('text_secondary'))
          Text(I18n.t('set.sync_hint2'))
            .fontSize(12).fontColor(Theme.color('text_secondary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 关于 =====
        Column({ space: 8 }) {
          Row() {
            Text(I18n.t('settings.about'))
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              .layoutWeight(1)
            Button(this.showAbout ? I18n.t('set.collapse') : I18n.t('set.expand'))
              .height(28).fontSize(11)
              .onClick(() => { this.showAbout = !this.showAbout; })
          }
          .width('100%')

          if (this.showAbout) {
            Column({ space: 4 }) {
              Text(I18n.t('home.app_name') + ' v' + bundleManager.getBundleInfoForSelfSync(
                bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName)
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
              Text(I18n.t('set.tagline')).fontSize(12).fontColor(Theme.color('text_secondary'))
              Text('').fontSize(10)
              Text(I18n.t('set.features'))
                .fontSize(11).fontColor(Theme.color('text_secondary'))
              Text('').fontSize(10)
              Text(I18n.t('set.about_engine'))
                .fontSize(11).fontColor(Theme.color('text_secondary'))
              Text(I18n.t('set.about_lotw'))
                .fontSize(11).fontColor(Theme.color('text_secondary'))
              Text(I18n.t('set.about_sources'))
                .fontSize(11).fontColor(Theme.color('text_secondary'))
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(Theme.color('card_bg'))
        .alignItems(HorizontalAlign.Start)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }

  private async toggleExpCat(on: boolean): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ExperimentFlags.setCatEnabled(ctx, on);
    this.getUIContext().getPromptAction().showToast({
      message: I18n.t(on ? 'set.exp_cat_on' : 'set.exp_cat_off')
    });
  }

  private async switchLang(toZh: boolean): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const lang: Lang = toZh ? 'zh' : 'en';
    await I18n.setLang(ctx, lang);
    this.getUIContext().getPromptAction().showToast({
      message: toZh ? I18n.t('set.switched_zh') : I18n.t('set.switched_en')
    });
  }

  private async exportBackup(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const all = await DbService.loadAllQsos(ctx);
      const text = QsoAnalyzer.buildAdifEnhanced(all);
      const path = ctx.filesDir + '/hamlink_backup.adi';
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, text);
      fs.closeSync(file);
      this.getUIContext().getPromptAction().showToast({
        message: I18n.t('set.backup_done_prefix') + all.length.toString()
          + I18n.t('set.backup_done_suffix') + path
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('set.backup_fail') + (e as Error).message });
    }
  }
}


@Builder
export function SettingsBuilder() {
  NavDestination() {
    SettingsPage()
  }
  .title(I18n.t('title.settings'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
