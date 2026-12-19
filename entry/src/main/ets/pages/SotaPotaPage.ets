import { Theme } from '../common/Theme';
/**
 * SOTA/POTA/IOTA 激活管理页（v0.5.1 新增）
 * 记录户外激活、查看历史、统计积分
 */
import { common } from '@kit.AbilityKit';
import { SotaPotaService, Activation, ActivationStats, ActivationType } from '../common/SotaPotaService';
import { I18n } from '../common/I18n';

@Component
export struct SotaPotaPage {
  @StorageProp('theme_ver') themeVer: number = 0;
  @State activations: Activation[] = [];
  @State stats: ActivationStats = {
    totalActivations: 0, sotaCount: 0, potaCount: 0, iotaCount: 0,
    totalPoints: 0, totalQso: 0, uniqueSummits: 0
  };
  @State filterType: number = 0;  // 0=all, 1=sota, 2=pota, 3=iota
  @State showEditor: boolean = false;
  @State editType: number = 0;
  @State editRef: string = '';
  @State editName: string = '';
  @State editAltitude: string = '';
  @State editDate: string = '';
  @State editGrid: string = '';
  @State editQsoCount: string = '0';
  @State editBands: string = '';
  @State editModes: string = '';
  @State editNote: string = '';
  @State editingId: number = 0;

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SotaPotaService.initTable(ctx);
    await this.reload();
  }

  private async reload(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.activations = await SotaPotaService.loadAll(ctx);
    this.stats = await SotaPotaService.getStats(ctx);
  }

  private openEditor(act: Activation | null): void {
    if (act !== null) {
      this.editingId = act.id;
      this.editRef = act.reference;
      this.editName = act.name;
      this.editAltitude = act.summit.toString();
      this.editDate = act.activationDate;
      this.editGrid = act.grid;
      this.editQsoCount = act.qsoCount.toString();
      this.editBands = act.bands;
      this.editModes = act.modes;
      this.editNote = act.note;
      if (act.type === 'sota') this.editType = 0;
      else if (act.type === 'pota') this.editType = 1;
      else this.editType = 2;
    } else {
      this.editingId = 0;
      this.editRef = '';
      this.editName = '';
      this.editAltitude = '';
      this.editDate = SotaPotaService.todayDate();
      this.editGrid = '';
      this.editQsoCount = '0';
      this.editBands = '';
      this.editModes = '';
      this.editNote = '';
      this.editType = 0;
    }
    this.showEditor = true;
  }

  private async saveActivation(): Promise<void> {
    if (this.editRef === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sota.err_ref') });
      return;
    }
    if (this.editName === '') {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('sota.err_name') });
      return;
    }
    const types: ActivationType[] = ['sota', 'pota', 'iota'];
    const t = types[this.editType];
    const alt = parseFloat(this.editAltitude);
    const pts = t === 'sota' ? SotaPotaService.sotaPointsForAltitude(isNaN(alt) ? 0 : alt) : 0;
    const qso = parseInt(this.editQsoCount, 10);
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const act: Activation = {
      id: this.editingId,
      type: t,
      reference: this.editRef.toUpperCase(),
      name: this.editName,
      summit: isNaN(alt) ? 0 : alt,
      points: pts,
      activationDate: this.editDate,
      qsoCount: isNaN(qso) ? 0 : qso,
      bands: this.editBands,
      modes: this.editModes,
      grid: this.editGrid,
      lat: 0,
      lon: 0,
      note: this.editNote,
      createdAt: Date.now()
    };
    if (this.editingId > 0) {
      await SotaPotaService.update(ctx, act);
    } else {
      await SotaPotaService.add(ctx, act);
    }
    await this.reload();
    this.showEditor = false;
    this.getUIContext().getPromptAction().showToast({ message: this.editingId > 0 ? I18n.t('sota.updated') : I18n.t('sota.recorded') });
  }

  private async deleteActivation(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SotaPotaService.remove(ctx, id);
    await this.reload();
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('sota.deleted') });
  }

  private getFiltered(): Activation[] {
    if (this.filterType === 0) return this.activations;
    const types: ActivationType[] = ['sota', 'pota', 'iota'];
    const t = types[this.filterType - 1];
    const result: Activation[] = [];
    for (const a of this.activations) {
      if (a.type === t) {
        result.push(a);
      }
    }
    return result;
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Text(I18n.t('sota.subtitle'))
          .fontSize(11).fontColor(Theme.color('text_secondary'))

        // 统计概览
        Row({ space: 8 }) {
          this.statCard(I18n.t('sota.total_activations'), this.stats.totalActivations.toString(), Theme.color('text_primary'))
          this.statCard('SOTA', this.stats.sotaCount.toString(), Theme.color('success'))
          this.statCard('POTA', this.stats.potaCount.toString(), Theme.color('warning'))
          this.statCard('IOTA', this.stats.iotaCount.toString(), Theme.color('accent_light'))
        }
        .width('100%')

        Row({ space: 8 }) {
          this.statCard(I18n.t('sota.sota_points'), this.stats.totalPoints.toString(), Theme.color('success'))
          this.statCard(I18n.t('sota.qso_count'), this.stats.totalQso.toString(), Theme.color('warning'))
          this.statCard(I18n.t('sota.unique_refs'), this.stats.uniqueSummits.toString(), Theme.color('purple'))
        }
        .width('100%')

        // 类型筛选
        Scroll() {
          Row({ space: 6 }) {
            ForEach([I18n.t('sota.all'), 'SOTA', 'POTA', 'IOTA'], (label: string, idx: number) => {
              Text(label)
                .fontSize(12)
                .fontColor(this.filterType === idx ? '#ffffff' : Theme.color('text_secondary'))
                .backgroundColor(this.filterType === idx ? Theme.color('success_strong') : Theme.color('fill_bg'))
                .padding({ top: 4, bottom: 4, left: 10, right: 10 })
                .borderRadius(12)
                .stateStyles({ pressed: { .opacity(0.75) .scale({ x: 0.96, y: 0.96 }) } })
                .responseRegion({ x: 0, y: -8, width: '100%', height: 40 })
                .onClick(() => { this.filterType = idx; })
            }, (label: string) => label)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .height(30)

        // 新建按钮
        Button(I18n.t('sota.new_activation'))
          .width('100%')
          .height(40)
          .fontSize(14)
          .backgroundColor(Theme.color('success_strong'))
          .onClick(() => { this.openEditor(null); })

        // 激活列表
        if (this.getFiltered().length > 0) {
          ForEach(this.getFiltered(), (act: Activation) => {
            Column({ space: 4 }) {
              Row() {
                Text(SotaPotaService.typeLabel(act.type))
                  .fontSize(10)
                  .fontColor('#ffffff')
                  .backgroundColor(SotaPotaService.typeColor(act.type))
                  .padding({ top: 2, bottom: 2, left: 6, right: 6 })
                  .borderRadius(4)
                Text(act.reference)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.color('text_primary'))
                  .margin({ left: 8 })
                Text(act.name)
                  .fontSize(12)
                  .fontColor(Theme.color('text_secondary'))
                  .layoutWeight(1)
                if (act.type === 'sota' && act.points > 0) {
                  Text(act.points.toString() + I18n.t('sota.pts'))
                    .fontSize(11)
                    .fontColor(Theme.color('success'))
                }
              }
              .width('100%')

              Row({ space: 12 }) {
                Text(act.activationDate)
                  .fontSize(11).fontColor(Theme.color('accent_light'))
                  .fontFamily('monospace')
                Text(act.qsoCount.toString() + ' QSO')
                  .fontSize(11).fontColor(Theme.color('warning'))
                if (act.summit > 0) {
                  Text(act.summit.toString() + 'm')
                    .fontSize(11).fontColor(Theme.color('text_secondary'))
                }
                if (act.grid !== '') {
                  Text(act.grid)
                    .fontSize(11).fontColor(Theme.color('text_secondary'))
                }
              }
              .width('100%')

              if (act.bands !== '' || act.modes !== '') {
                Text((act.bands !== '' ? act.bands : '') + (act.bands !== '' && act.modes !== '' ? ' / ' : '') + (act.modes !== '' ? act.modes : ''))
                  .fontSize(10).fontColor(Theme.color('text_tertiary'))
                  .width('100%')
              }

              if (act.note !== '') {
                Text(act.note)
                  .fontSize(10).fontColor(Theme.color('text_secondary'))
                  .width('100%')
              }

              Row({ space: 8 }) {
                Button(I18n.t('common.edit'))
                  .height(24).fontSize(10)
                  .backgroundColor(Theme.color('border'))
                  .responseRegion({ x: 0, y: -6, width: '100%', height: 36 })
                  .onClick(() => { this.openEditor(act); })
                Button(I18n.t('common.delete'))
                  .height(24).fontSize(10)
                  .backgroundColor(Theme.color('danger'))
                  .responseRegion({ x: 0, y: -6, width: '100%', height: 36 })
                  .onClick(() => { this.deleteActivation(act.id); })
              }
              .width('100%')
              .justifyContent(FlexAlign.End)
            }
            .width('100%')
            .padding(12)
            .backgroundColor(Theme.color('card_bg'))
            .borderRadius(10)
            .borderWidth(1)
            .borderColor(Theme.color('border'))
          }, (act: Activation) => act.id.toString())
        } else {
          Text(I18n.t('sota.empty'))
            .fontSize(12).fontColor(Theme.color('text_tertiary'))
            .padding(16)
        }

        // 编辑器
        if (this.showEditor) {
          Column({ space: 10 }) {
            Text(this.editingId > 0 ? I18n.t('sota.edit_activation') : I18n.t('sota.record_activation'))
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor(Theme.color('text_primary'))

            // 类型选择
            Row({ space: 8 }) {
              ForEach(['SOTA', 'POTA', 'IOTA'], (label: string, idx: number) => {
                Button(label)
                  .height(32).fontSize(12)
                  .backgroundColor(this.editType === idx ? SotaPotaService.typeColor(['sota', 'pota', 'iota'][idx] as ActivationType) : Theme.color('fill_bg'))
                  .layoutWeight(1)
                  .onClick(() => { this.editType = idx; })
              }, (label: string) => label)
            }
            .width('100%')

            TextInput({ text: this.editRef, placeholder: I18n.t('sota.ref_ph') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .onChange((v: string) => { this.editRef = v; })

            TextInput({ text: this.editName, placeholder: I18n.t('sota.name_ph') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .onChange((v: string) => { this.editName = v; })

            Row({ space: 8 }) {
              TextInput({ text: this.editAltitude, placeholder: I18n.t('sota.altitude_ph') })
                .type(InputType.Number)
                .fontSize(13)
                .backgroundColor(Theme.color('fill_bg'))
                .fontColor(Theme.color('text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editAltitude = v; })
              TextInput({ text: this.editDate, placeholder: I18n.t('sota.date_ph') })
                .fontSize(13)
                .backgroundColor(Theme.color('fill_bg'))
                .fontColor(Theme.color('text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editDate = v; })
            }
            .width('100%')

            Row({ space: 8 }) {
              TextInput({ text: this.editGrid, placeholder: I18n.t('sota.grid_ph') })
                .fontSize(13)
                .backgroundColor(Theme.color('fill_bg'))
                .fontColor(Theme.color('text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editGrid = v; })
              TextInput({ text: this.editQsoCount, placeholder: I18n.t('sota.qso_count') })
                .type(InputType.Number)
                .fontSize(13)
                .backgroundColor(Theme.color('fill_bg'))
                .fontColor(Theme.color('text_primary'))
                .width(100)
                .onChange((v: string) => { this.editQsoCount = v; })
            }
            .width('100%')

            Row({ space: 8 }) {
              TextInput({ text: this.editBands, placeholder: I18n.t('sota.bands_ph') })
                .fontSize(13)
                .backgroundColor(Theme.color('fill_bg'))
                .fontColor(Theme.color('text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editBands = v; })
              TextInput({ text: this.editModes, placeholder: I18n.t('sota.modes_ph') })
                .fontSize(13)
                .backgroundColor(Theme.color('fill_bg'))
                .fontColor(Theme.color('text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editModes = v; })
            }
            .width('100%')

            TextInput({ text: this.editNote, placeholder: I18n.t('log.comment') })
              .fontSize(13)
              .backgroundColor(Theme.color('fill_bg'))
              .fontColor(Theme.color('text_primary'))
              .onChange((v: string) => { this.editNote = v; })

            Row({ space: 10 }) {
              Button(I18n.t('common.cancel'))
                .height(36).fontSize(13)
                .backgroundColor(Theme.color('border'))
                .layoutWeight(1)
                .onClick(() => { this.showEditor = false; })
              Button(I18n.t('common.save'))
                .height(36).fontSize(13)
                .backgroundColor(Theme.color('success_strong'))
                .layoutWeight(1)
                .onClick(() => { this.saveActivation(); })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(Theme.color('card_bg'))
          .borderRadius(12)
        }

        Text(I18n.t('sota.glossary'))
          .fontSize(10).fontColor(Theme.color('text_tertiary'))
          .padding(16)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.color('page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  statCard(label: string, value: string, color: ResourceColor) {
    Column() {
      Text(label)
        .fontSize(10).fontColor(Theme.color('text_tertiary'))
      Text(value)
        .fontSize(18).fontWeight(FontWeight.Bold)
        .fontColor(color)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .padding({ top: 10, bottom: 10 })
    .backgroundColor(Theme.color('card_bg'))
    .borderRadius(8)
  }
}


@Builder
export function SotaPotaBuilder() {
  NavDestination() {
    SotaPotaPage()
  }
  .title(I18n.t('title.sotapota'), { backgroundColor: Theme.color('page_bg') })
  .backgroundColor(Theme.color('page_bg'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
