import { Theme } from '../common/Theme';
/**
 * 北斗定位与网格定位页（v0.4 新增）
 * 调用鸿蒙 geoLocationManager 融合定位（北斗+GPS+Wi-Fi）
 * 显示经纬度、四位/六位网格、精度，可保存为本台 QTH
 * 支持手动输入网格校准
 */
import { LocationService, LocationResult } from '../common/LocationService';
import { gridToLatLng } from '../common/GridLocator';
import { common, abilityAccessCtrl } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

@Component
export struct LocationPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State locating: boolean = false;
  @State result: LocationResult | null = null;
  @State error: string = '';
  @State homeGrid: string = '';
  @State homeLat: number = 0;
  @State homeLon: number = 0;
  @State manualGrid: string = '';
  @State permDenied: boolean = false;

  aboutToAppear(): void {
    this.loadHome();
  }

  private async loadHome(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    const ll = await LocationService.getHomeLatLng(ctx);
    this.homeLat = ll.lat;
    this.homeLon = ll.lon;
    this.manualGrid = this.homeGrid;
  }

  private async locate(): Promise<void> {
    this.locating = true;
    this.error = '';
    try {
      // 请求定位权限（鸿蒙运行时动态申请）
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await new Promise<void>((resolve) => {
        abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
          ctx,
          ['ohos.permission.LOCATION', 'ohos.permission.APPROXIMATELY_LOCATION']
        ).then(() => { resolve(); }).catch(() => { resolve(); });
      });
      this.result = await LocationService.getCurrentLocation();
    } catch (e) {
      const msg = (e as Error).message;
      if (msg.includes('permission') || msg.includes('Permission') || msg.includes('授权')) {
        this.permDenied = true;
        this.error = I18n.t('loc.perm_denied');
      } else {
        this.error = I18n.t('loc.locate_failed') + msg;
      }
    }
    this.locating = false;
  }

  /** 保存当前定位结果为本台 QTH */
  private async saveAsHome(): Promise<void> {
    if (this.result === null) return;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await LocationService.saveHomeGrid(ctx, this.result.grid6);
    await LocationService.saveHomeLatLng(ctx, this.result.lat, this.result.lon);
    this.homeGrid = this.result.grid6;
    this.homeLat = this.result.lat;
    this.homeLon = this.result.lon;
    this.manualGrid = this.result.grid6;
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('loc.saved_grid_prefix') + this.result.grid6 });
  }

  /** 手动输入网格 → 保存 */
  private async saveManualGrid(): Promise<void> {
    const g = this.manualGrid.trim().toUpperCase();
    if (g.length < 4) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('loc.err_grid_short') });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ll = gridToLatLng(g);
    await LocationService.saveHomeGrid(ctx, g);
    await LocationService.saveHomeLatLng(ctx, ll.lat, ll.lon);
    this.homeGrid = g;
    this.homeLat = ll.lat;
    this.homeLon = ll.lon;
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('loc.saved_grid_prefix') + g });
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // ===== 定位按钮 =====
        Button(this.locating ? I18n.t('loc.locating') : I18n.t('loc.start_locate'))
          .width('100%')
          .height(48)
          .backgroundColor(Theme.color('accent'))
          .enabled(!this.locating)
          .onClick(() => { this.locate(); })

        if (this.error !== '') {
          Text(this.error).fontSize(13).fontColor(Theme.color('danger'))
        }

        // ===== 定位结果 =====
        if (this.result !== null) {
          Column({ space: 8 }) {
            Text(I18n.t('loc.current_position')).fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('success'))
            Row({ space: 16 }) {
              Column() {
                Text(this.result.grid4).fontSize(28).fontWeight(FontWeight.Bold).fontColor(Theme.color('warning'))
                Text(I18n.t('loc.grid4')).fontSize(11).fontColor(Theme.color('text_secondary'))
              }
              Column() {
                Text(this.result.grid6).fontSize(20).fontWeight(FontWeight.Bold).fontColor(Theme.color('purple'))
                Text(I18n.t('loc.grid6')).fontSize(11).fontColor(Theme.color('text_secondary'))
              }
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)

            Row({ space: 16 }) {
              Text(I18n.t('loc.longitude') + ': ' + this.result.lon.toFixed(4) + '°').fontSize(12).fontColor(Theme.color('text_secondary'))
              Text(I18n.t('loc.latitude') + ': ' + this.result.lat.toFixed(4) + '°').fontSize(12).fontColor(Theme.color('text_secondary'))
            }
            Text(I18n.t('loc.accuracy_prefix') + '±' + this.result.accuracy.toFixed(0) + ' m').fontSize(12).fontColor(Theme.color('text_secondary'))

            Button(I18n.t('loc.save_qth'))
              .width('100%')
              .backgroundColor(Theme.color('success'))
              .onClick(() => { this.saveAsHome(); })
          }
          .width('100%')
          .padding(16)
          .backgroundColor(Theme.color('card_bg'))
          .borderRadius(12)
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 本台 QTH =====
        Column({ space: 8 }) {
          Row({ space: 6 }) {
            SymbolGlyph($r('sys.symbol.house'))
              .fontSize(16)
              .fontColor([Theme.color('accent')])
            Text(I18n.t('clock.home_qth')).fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
          }
          .width('100%')
          if (this.homeGrid !== '') {
            Text(I18n.t('call.grid') + ': ' + this.homeGrid).fontSize(16).fontColor(Theme.color('success'))
            Text(I18n.t('loc.latlon') + this.homeLat.toFixed(4) + '°, ' + this.homeLon.toFixed(4) + '°')
              .fontSize(12).fontColor(Theme.color('text_secondary'))
          } else {
            Text(I18n.t('loc.not_set_hint')).fontSize(12).fontColor(Theme.color('text_secondary'))
          }

          Divider().color(Theme.color('border')).margin({ top: 4, bottom: 4 })

          Text(I18n.t('loc.manual_grid')).fontSize(13).fontColor(Theme.color('text_primary'))
          Row({ space: 8 }) {
            TextInput({ text: this.manualGrid, placeholder: I18n.t('loc.grid_ph') })
              .onChange((v: string) => { this.manualGrid = v.toUpperCase(); })
              .layoutWeight(1)
            Button(I18n.t('common.save'))
              .onClick(() => { this.saveManualGrid(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== 说明 =====
        Column({ space: 4 }) {
          Text(I18n.t('loc.notes_title')).fontSize(13).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_secondary'))
          Text(I18n.t('loc.note_1'))
            .fontSize(11).fontColor(Theme.color('text_secondary'))
          Text(I18n.t('loc.note_2'))
            .fontSize(11).fontColor(Theme.color('text_secondary'))
          Text(I18n.t('loc.note_3'))
            .fontSize(11).fontColor(Theme.color('text_secondary'))
          Text(I18n.t('loc.note_4'))
            .fontSize(11).fontColor(Theme.color('text_secondary'))
        }
        .width('100%')
        .padding(14)
        .backgroundColor(Theme.color('card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function LocationBuilder() {
  NavDestination() {
    LocationPage()
  }
  .title(I18n.t('title.location'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
