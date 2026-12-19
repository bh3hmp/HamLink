import { Theme } from '../common/Theme';
/**
 * QSL 电子卡片管理页（v0.4.7 新增）
 * 卡片列表、统计概览、Canvas 绘制 QSL 卡片预览
 * 状态追踪（待发/已发/已收/已确认）
 */
import { common } from '@kit.AbilityKit';
import { QslService, QslCard, QslStatus, QslType, QslTemplate, QslStats } from '../common/QslService';
import { DbService, QsoFull } from '../common/DbService';
import { LocationService } from '../common/LocationService';
import { I18n } from '../common/I18n';

@Component
export struct QslPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State cards: QslCard[] = [];
  @State qsos: QsoFull[] = [];
  @State stats: QslStats = { total: 0, sent: 0, received: 0, confirmed: 0 };
  @State homeCallsign: string = '';
  @State homeGrid: string = '';
  @State selectedQsoIdx: number = 0;
  @State selectedTemplate: number = 0;
  @State showCreate: boolean = false;
  @State message: string = 'TNX FOR QSO! 73';
  @State rigInfo: string = '';
  @State qthInfo: string = '';
  @State filterStatus: string = '';

  // 卡片预览 Canvas
  private renderSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.renderSettings);
  private canvasReady: boolean = false;

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.homeCallsign = await LocationService.getHomeCallsign(ctx);
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    this.qthInfo = this.homeGrid;
    await QslService.initQslTable(ctx);
    await this.reload();
  }

  private async reload(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.cards = await QslService.loadAllCards(ctx);
    this.stats = await QslService.getStats(ctx);
    this.qsos = await DbService.loadAllQsos(ctx);
  }

  /** 创建 QSL 卡片 */
  private async createCard(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (this.qsos.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('qsl.no_qso_for_card') });
      return;
    }
    const qso = this.qsos[this.selectedQsoIdx];
    const tpl = QslService.getTemplate(this.selectedTemplate);
    await QslService.createCard(ctx, {
      qsoId: qso.id,
      callsign: qso.callsign,
      date: qso.qsoDate,
      band: qso.band,
      mode: qso.mode,
      status: 'pending',
      type: 'eqsl',
      sentDate: '',
      receivedDate: '',
      templateId: this.selectedTemplate,
      bgColor: tpl.bgColor,
      message: this.message,
      rigInfo: this.rigInfo,
      qthInfo: this.qthInfo
    });
    await this.reload();
    this.showCreate = false;
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('qsl.card_created') });
  }

  /** 更新状态 */
  private async cycleStatus(card: QslCard): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const order: QslStatus[] = ['pending', 'sent', 'received', 'confirmed'];
    const idx = order.indexOf(card.status);
    const next = order[(idx + 1) % order.length];
    await QslService.updateStatus(ctx, card.id, next);
    await this.reload();
  }

  /** 删除卡片 */
  private async deleteCard(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await QslService.deleteCard(ctx, id);
    await this.reload();
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('qsl.deleted') });
  }

  /** 绘制 QSL 卡片预览 */
  private drawCardPreview(canvas: CanvasRenderingContext2D): void {
    const w = canvas.width;
    const h = canvas.height;
    if (w <= 0 || h <= 0) return;

    const tpl = QslService.getTemplate(this.selectedTemplate);
    let callsign = 'BG1ABC';
    let date = '20261125';
    let band = '20m';
    let mode = 'FT8';

    if (this.qsos.length > this.selectedQsoIdx) {
      const qso = this.qsos[this.selectedQsoIdx];
      callsign = qso.callsign;
      date = qso.qsoDate;
      band = qso.band;
      mode = qso.mode;
    }

    // 背景
    canvas.fillStyle = tpl.bgColor;
    canvas.fillRect(0, 0, w, h);

    // 边框
    canvas.strokeStyle = tpl.borderColor;
    canvas.lineWidth = 3;
    canvas.strokeRect(6, 6, w - 12, h - 12);

    // 内边框
    canvas.strokeStyle = tpl.borderColor;
    canvas.lineWidth = 1;
    canvas.strokeRect(12, 12, w - 24, h - 24);

    // 本台呼号（左上）
    canvas.fillStyle = tpl.textColor;
    canvas.font = 'bold 18px sans-serif';
    canvas.fillText(this.homeCallsign !== '' ? this.homeCallsign : 'MYCALL', 20, 36);

    // QTH 网格（右上）
    canvas.font = '12px sans-serif';
    canvas.textAlign = 'right';
    canvas.fillText(this.qthInfo !== '' ? this.qthInfo : 'Grid', w - 20, 36);
    canvas.textAlign = 'left';

    // 分隔线
    canvas.strokeStyle = tpl.borderColor;
    canvas.lineWidth = 0.5;
    canvas.beginPath();
    canvas.moveTo(20, 48);
    canvas.lineTo(w - 20, 48);
    canvas.stroke();

    // TO RADIO（中央大字）
    canvas.fillStyle = tpl.textColor;
    canvas.font = 'bold 28px sans-serif';
    canvas.textAlign = 'center';
    canvas.fillText('TO:', w / 2, 78);
    canvas.font = 'bold 32px sans-serif';
    canvas.fillText(callsign, w / 2, 112);

    // QSO 详情
    canvas.font = '13px sans-serif';
    let dateFmt = date;
    if (date.length === 8) {
      dateFmt = date.substring(0, 4) + '-' + date.substring(4, 6) + '-' + date.substring(6, 8);
    }
    canvas.fillText('Date: ' + dateFmt + '  Band: ' + band + '  Mode: ' + mode, w / 2, 138);

    // 消息
    canvas.font = '14px sans-serif';
    canvas.fillText(this.message, w / 2, 168);

    // 设备信息（底部）
    canvas.font = '10px sans-serif';
    canvas.textAlign = 'left';
    canvas.fillText('Rig: ' + this.rigInfo, 20, h - 24);
    canvas.textAlign = 'right';
    canvas.fillText('QTH: ' + this.qthInfo, w - 20, h - 24);
    canvas.textAlign = 'left';

    // 73
    canvas.font = 'bold 16px sans-serif';
    canvas.textAlign = 'center';
    canvas.fillText('73!', w / 2, h - 16);
    canvas.textAlign = 'left';
  }

  /** 重绘预览 */
  private redrawPreview(): void {
    if (this.canvasReady) {
      this.drawCardPreview(this.canvasCtx);
    }
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Blank()
        Button(this.showCreate ? I18n.t('common.cancel') : I18n.t('qsl.new_card'))
          .height(32)
          .backgroundColor(this.showCreate ? Theme.color('fill_bg') : Theme.color('success_strong'))
          .onClick(() => { this.showCreate = !this.showCreate; })
      }
      .width('100%')

      // 统计概览
      Row({ space: 12 }) {
        Column() {
          Text(this.stats.total.toString()).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
          Text(I18n.t('qsl.total')).fontSize(10).fontColor(Theme.color('text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Column() {
          Text(this.stats.sent.toString()).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Theme.color('accent'))
          Text(I18n.t('qsl.sent')).fontSize(10).fontColor(Theme.color('text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Column() {
          Text(this.stats.received.toString()).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Theme.color('warning'))
          Text(I18n.t('qsl.received')).fontSize(10).fontColor(Theme.color('text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Column() {
          Text(this.stats.confirmed.toString()).fontSize(18).fontWeight(FontWeight.Bold).fontColor(Theme.color('success'))
          Text(I18n.t('qsl.confirmed')).fontSize(10).fontColor(Theme.color('text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .padding(12)
      .backgroundColor(Theme.color('card_bg'))
      .borderRadius(10)

      // 创建卡片区域
      if (this.showCreate) {
        Scroll() {
          Column({ space: 10 }) {
            // 选择 QSO
            Text(I18n.t('qsl.select_qso')).fontSize(13).fontColor(Theme.color('text_secondary'))
            if (this.qsos.length === 0) {
              Text(I18n.t('qsl.no_qso_hint')).fontSize(12).fontColor(Theme.color('danger'))
            } else {
              Select(this.qsos.slice(0, 50).map((q: QsoFull): SelectOption => {
                return { value: q.callsign + ' ' + q.qsoDate + ' ' + q.band };
              }))
                .selected(this.selectedQsoIdx)
                .value(this.selectedQsoIdx < this.qsos.length ? this.qsos[this.selectedQsoIdx].callsign : '')
                .onSelect((idx: number) => { this.selectedQsoIdx = idx; this.redrawPreview(); })
                .width('100%')
            }

            // 模板选择
            Text(I18n.t('qsl.template')).fontSize(13).fontColor(Theme.color('text_secondary'))
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(QslService.getTemplates(), (tpl: QslTemplate) => {
                Button(tpl.name)
                  .height(28).fontSize(11)
                  .margin({ right: 6, bottom: 4 })
                  .backgroundColor(this.selectedTemplate === tpl.id ? tpl.bgColor : Theme.color('fill_bg'))
                  .borderWidth(this.selectedTemplate === tpl.id ? 2 : 0)
                  .borderColor(tpl.borderColor)
                  .responseRegion({ x: 0, y: -6, width: '100%', height: 40 })
                  .onClick(() => { this.selectedTemplate = tpl.id; this.redrawPreview(); })
              }, (tpl: QslTemplate) => tpl.id.toString())
            }
            .width('100%')

            // 卡片预览
            Text(I18n.t('qsl.preview')).fontSize(13).fontColor(Theme.color('text_secondary'))
            Canvas(this.canvasCtx)
              .width('100%')
              .height(200)
              .backgroundColor(Theme.color('page_bg'))
              .borderRadius(8)
              .onReady(() => {
                this.canvasReady = true;
                this.drawCardPreview(this.canvasCtx);
              })

            // 消息
            TextInput({ text: this.message, placeholder: I18n.t('qsl.message_ph') })
              .onChange((v: string) => { this.message = v; this.redrawPreview(); })
              .width('100%')

            // 设备信息
            TextInput({ text: this.rigInfo, placeholder: I18n.t('qsl.rig_ph') })
              .onChange((v: string) => { this.rigInfo = v; this.redrawPreview(); })
              .width('100%')

            // QTH
            TextInput({ text: this.qthInfo, placeholder: I18n.t('qsl.qth_ph') })
              .onChange((v: string) => { this.qthInfo = v; this.redrawPreview(); })
              .width('100%')

            Button(I18n.t('qsl.create_card'))
              .width('100%')
              .backgroundColor(Theme.color('success_strong'))
              .onClick(() => { this.createCard(); })
          }
          .width('100%')
          .padding(12)
          .backgroundColor(Theme.color('card_bg'))
          .borderRadius(10)
        }
        .layoutWeight(1)
        .edgeEffect(EdgeEffect.Spring)
      }

      // 卡片列表
      if (this.cards.length === 0 && !this.showCreate) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.envelope_open'))
            .fontSize(48)
            .fontColor([Theme.color('text_disabled')])
          Text(I18n.t('qsl.empty')).fontSize(16).fontColor(Theme.color('text_secondary'))
          Text(I18n.t('qsl.empty_hint')).fontSize(12).fontColor(Theme.color('text_secondary'))
        }
        .width('100%').margin({ top: 40 })
        .alignItems(HorizontalAlign.Center)
      } else if (!this.showCreate) {
        Text(I18n.t('qsl.list_title')).fontSize(14).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary')).width('100%')

        List({ space: 8 }) {
          ForEach(this.cards, (card: QslCard) => {
            ListItem() {
              Row({ space: 10 }) {
                // 模板色块
                Column()
                  .width(4)
                  .height(48)
                  .backgroundColor(card.bgColor)
                  .borderRadius(2)

                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(card.callsign).fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))
                    Text(QslService.typeText(card.type)).fontSize(10).fontColor(Theme.color('purple'))
                  }
                  Text(card.date + ' ' + card.band + ' ' + card.mode).fontSize(11).fontColor(Theme.color('text_secondary'))
                  if (card.message !== '') {
                    Text(card.message).fontSize(10).fontColor(Theme.color('text_tertiary'))
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                // 状态标签
                Text(QslService.statusText(card.status))
                  .fontSize(10).fontColor('#ffffff')
                  .backgroundColor(QslService.statusColor(card.status))
                  .borderRadius(4)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                  .responseRegion({ x: 0, y: -12, width: '100%', height: 40 })
                  .onClick(() => { this.cycleStatus(card); })

                // 删除
                Button('×')
                  .height(24).width(24)
                  .fontSize(14)
                  .backgroundColor(Theme.color('fill_bg'))
                  .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
                  .onClick(() => { this.deleteCard(card.id); })
              }
              .width('100%')
              .padding(8)
              .backgroundColor(Theme.color('card_bg'))
              .borderRadius(8)
            }
          }, (card: QslCard) => card.id.toString() + '_' + card.status)
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .padding(16)
    .width('100%')
    .height('100%')
  }
}


@Builder
export function QslBuilder() {
  NavDestination() {
    QslPage()
  }
  .title(I18n.t('title.qsl'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
