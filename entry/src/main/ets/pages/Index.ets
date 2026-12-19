import { Theme } from '../common/Theme';
/**
 * HamLink 主入口（底部标签导航 · 自适应版）
 * Navigation 承载路由栈；首页内容为 5 个底部 Tab：
 * 首页（仪表盘）/ 通联 / 观测 / 记录 / 更多
 * 标签栏自定义绘制：手机全宽均分，平板/折叠屏/2in1 限宽 720vp 居中
 */
import { HomePage } from './HomePage';
import { CategoryPage } from './CategoryPage';
import { PrivacyGate } from './PrivacyGate';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DbService } from '../common/DbService';
import { SyncService } from '../common/SyncService';
import { QsoAnalyzer } from '../common/QsoAnalyzer';
import { I18n } from '../common/I18n';

@Entry
@Component
struct Index {
  @StorageProp('theme_ver') themeVer: number = 0;
  /** 跟随语言变化重建标签内容，让所有页面按新语言渲染 */
  @StorageProp('app_lang') appLang: string = 'zh';
  /** 路由栈：同时以 'index' 提供，供各子页面 @Consume 使用 */
  @Provide('index') index: NavPathStack = new NavPathStack();
  @State ready: boolean = false;
  @State privacyAgreed: boolean = false;
  @State currentTab: number = 0;
  private tabsCtl: TabsController = new TabsController();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    preferences.getPreferences(ctx, 'hamlink_settings').then((store: preferences.Preferences) => {
      this.privacyAgreed = store.getSync('privacy_agreed', '0') === '1';
      AppStorage.setOrCreate('qso_dirty', store.getSync('qso_dirty', '0') === '1');
      this.ready = true;
    }).catch(() => {
      this.privacyAgreed = false;
      this.ready = true;
    });
  }

  private agree(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      preferences.getPreferences(ctx, 'hamlink_settings').then((store: preferences.Preferences) => {
        store.putSync('privacy_agreed', '1');
        store.flush();
        this.privacyAgreed = true;
      }).catch(() => {
        // 写入失败时仍允许本次会话使用
        this.privacyAgreed = true;
      });
    } catch (_e) {
      this.privacyAgreed = true;
    }
  }

  private decline(): void {
    this.terminateSelfSafely();
  }

  /** 退出应用，吞掉 terminateSelf 可能抛出的异常，避免崩溃 */
  private terminateSelfSafely(): void {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.terminateSelf().catch(() => {
        // 退出失败时保持前台
      });
    } catch (_e) {
      // 上下文不可用时忽略
    }
  }

  private switchTab(idx: number): void {
    if (idx === this.currentTab) {
      return;
    }
    this.currentTab = idx;
    this.tabsCtl.changeIndex(idx);
  }

  /** 返回键：本地日志有变更时询问是否上传云端 */
  onBackPress(): boolean {
    if (!this.ready || !this.privacyAgreed) {
      return false;
    }
    // 子页面路由优先由 Navigation 处理
    if (this.index.size() > 0) {
      return false;
    }
    const dirty = AppStorage.get<boolean>('qso_dirty') === true;
    if (!dirty) {
      return false;
    }
    this.promptUploadOnExit();
    return true;
  }

  private promptUploadOnExit(): void {
    this.getUIContext().showAlertDialog({
      title: I18n.t('exit.title'),
      message: I18n.t('exit.message'),
      primaryButton: {
        value: I18n.t('exit.later'),
        action: (): void => {
          this.exitApp();
        }
      },
      secondaryButton: {
        value: I18n.t('exit.upload'),
        fontColor: Theme.color('accent'),
        action: (): void => {
          this.uploadAndExit();
        }
      }
    });
  }

  private exitApp(): void {
    this.terminateSelfSafely();
  }

  private async uploadAndExit(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('exit.uploading') });
      const all = await DbService.loadAllQsos(ctx);
      if (all.length > 0) {
        const adif = QsoAnalyzer.buildAdifEnhanced(all);
        const cfg = await SyncService.loadConfig(ctx);
        const results = await SyncService.syncAll(cfg, adif);
        let ok = false;
        for (const r of results) {
          if (r.success) {
            ok = true;
            break;
          }
        }
        if (ok) {
          await DbService.clearPendingSync(ctx);
        }
      }
    } catch (_e) {
      // 上传失败仍允许退出
    }
    this.terminateSelfSafely();
  }

  /** 底部标签项（等宽均分，选中态高亮） */
  @Builder
  tabBarItem(idx: number, icon: Resource, label: string) {
    Column({ space: 2 }) {
      SymbolGlyph(icon)
        .fontSize(22)
        .fontColor([this.currentTab === idx ? Theme.color('accent') : Theme.color('text_secondary')])
      Text(label)
        .fontSize(10)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .fontWeight(this.currentTab === idx ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.currentTab === idx ? Theme.color('accent') : Theme.color('text_secondary'))
    }
    .layoutWeight(1)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.switchTab(idx);
    })
  }

  build() {
    Stack() {
      Navigation(this.index) {
        Column() {
          // 主题切换时按主题版本重建标签内容（ForEach key 变化触发重挂载，确保所有页面使用新配色）
          ForEach([this.themeVer], (v: number) => {
            Column() {
              Tabs({ barPosition: BarPosition.End, controller: this.tabsCtl, index: this.currentTab }) {
                TabContent() {
                  HomePage()
                }

                TabContent() {
                  CategoryPage({ category: 'comm' })
                }

                TabContent() {
                  CategoryPage({ category: 'obs' })
                }

                TabContent() {
                  CategoryPage({ category: 'record' })
                }

                TabContent() {
                  CategoryPage({ category: 'more' })
                }
              }
              .width('100%')
              .layoutWeight(1)
              .barHeight(0)
              .scrollable(false)
              .animationDuration(250)
              .onChange((idx: number) => {
                this.currentTab = idx;
              })

              // ===== 自适应底部标签栏（手机全宽均分，宽屏限宽居中） =====
              Column() {
                Row() {
                  this.tabBarItem(0, $r('sys.symbol.house'), I18n.t('tabbar.home'))
                  this.tabBarItem(1, $r('sys.symbol.dot_radiowaves_left_and_right'), I18n.t('tabbar.comm'))
                  this.tabBarItem(2, $r('sys.symbol.compass'), I18n.t('tabbar.obs'))
                  this.tabBarItem(3, $r('sys.symbol.book'), I18n.t('tabbar.record'))
                  this.tabBarItem(4, $r('sys.symbol.square_grid_2x2'), I18n.t('tabbar.more'))
                }
                .width('100%')
                .constraintSize({ maxWidth: 720 })
                .height(56)
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
              .backgroundColor(Theme.color('page_bg'))
              .border({ width: { top: 1 }, color: Theme.color('border') })
            }
            .width('100%')
            .height('100%')
          }, (v: number) => 'theme_' + v.toString() + '_' + this.appLang)
        }
        .width('100%')
        .height('100%')
      }
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .backgroundColor(Theme.color('page_bg'))

      if (this.ready && !this.privacyAgreed) {
        PrivacyGate({
          onAgree: (): void => { this.agree(); },
          onDecline: (): void => { this.decline(); }
        })
      }
    }
  }
}
