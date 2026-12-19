/**
 * 主题管理（v1.1.2）
 * - 语义色板：页面/卡片/文字/强调色/地图等 ~28 个 token
 * - 5 套主题：跟随系统（浅色/深色自动）、经典蓝、森林绿、暖阳橙、午夜紫
 * - AppStorage: theme_id（当前主题）、sys_dark（系统深色）、theme_ver（变更计数，驱动组件重建）
 * - 选择持久化到 preferences('theme_prefs')
 */
import { preferences } from '@kit.ArkData';
import { common, ConfigurationConstant, Configuration } from '@kit.AbilityKit';

export interface ThemeOption {
  id: string;
  name: string;
  accent: string;
  dark: boolean;
}

const LIGHT: Record<string, string> = {
  'page_bg': '#f2f4f8',
  'card_bg': '#ffffff',
  'fill_bg': '#eceff4',
  'border': '#e2e6ec',
  'text_primary': '#1c2430',
  'text_secondary': '#5b6572',
  'text_tertiary': '#98a2af',
  'text_disabled': '#adb6c2',
  'accent': '#2563eb',
  'accent_light': '#1d4ed8',
  'accent_light2': '#0369a1',
  'accent_soft': '#e3edff',
  'purple': '#7c3aed',
  'purple_light': '#6d28d9',
  'purple_soft': '#f1e9fd',
  'success': '#16a34a',
  'success_strong': '#15803d',
  'success_soft': '#e7f6ec',
  'warning': '#b45309',
  'orange': '#c2410c',
  'warning_soft': '#fdf3d7',
  'danger': '#dc2626',
  'danger_soft': '#fdeceb',
  'map_ocean': '#cfddee',
  'map_coast': '#8fa6bc',
  'map_land': '#f1f4f8',
  'map_grid': '#a9bcce',
  'map_label': '#5f7183',
  'start_window_background': '#f2f4f8'
};

const DARK: Record<string, string> = {
  'page_bg': '#0d1117',
  'card_bg': '#161b22',
  'fill_bg': '#21262d',
  'border': '#30363d',
  'text_primary': '#e6edf3',
  'text_secondary': '#8b949e',
  'text_tertiary': '#484f58',
  'text_disabled': '#6e7681',
  'accent': '#2f81f7',
  'accent_light': '#58a6ff',
  'accent_light2': '#79c0ff',
  'accent_soft': '#12294d',
  'purple': '#a371f7',
  'purple_light': '#bc8cff',
  'purple_soft': '#221a3d',
  'success': '#3fb950',
  'success_strong': '#238636',
  'success_soft': '#0d2818',
  'warning': '#d29922',
  'orange': '#db6d28',
  'warning_soft': '#221a0e',
  'danger': '#f85149',
  'danger_soft': '#3d1014',
  'map_ocean': '#0c1622',
  'map_coast': '#3d5a75',
  'map_land': '#24374d',
  'map_grid': '#35516c',
  'map_label': '#7c92ac',
  'start_window_background': '#0d1117'
};

/** 森林绿：浅底 + 绿色强调 */
const FOREST: Record<string, string> = {
  'page_bg': '#f0f7f1',
  'card_bg': '#ffffff',
  'fill_bg': '#e6f1e8',
  'border': '#d9e7dc',
  'text_primary': '#1a2b1f',
  'text_secondary': '#526b59',
  'text_tertiary': '#8ca394',
  'text_disabled': '#a7b8ac',
  'accent': '#15803d',
  'accent_light': '#166534',
  'accent_light2': '#047857',
  'accent_soft': '#dcf3e3',
  'purple': '#7c3aed',
  'purple_light': '#6d28d9',
  'purple_soft': '#f1e9fd',
  'success': '#16a34a',
  'success_strong': '#15803d',
  'success_soft': '#e7f6ec',
  'warning': '#b45309',
  'orange': '#c2410c',
  'warning_soft': '#fdf3d7',
  'danger': '#dc2626',
  'danger_soft': '#fdeceb',
  'map_ocean': '#cfe3d6',
  'map_coast': '#89a894',
  'map_land': '#f3f8f4',
  'map_grid': '#a3c0ac',
  'map_label': '#5d7a66',
  'start_window_background': '#f0f7f1'
};

/** 暖阳橙：米底 + 橙色强调 */
const SUNSET: Record<string, string> = {
  'page_bg': '#fdf7f0',
  'card_bg': '#ffffff',
  'fill_bg': '#f7ecdf',
  'border': '#eddfcd',
  'text_primary': '#2b2118',
  'text_secondary': '#6b5a4a',
  'text_tertiary': '#a3947f',
  'text_disabled': '#b9ab97',
  'accent': '#ea580c',
  'accent_light': '#c2410c',
  'accent_light2': '#b45309',
  'accent_soft': '#fde7d4',
  'purple': '#7c3aed',
  'purple_light': '#6d28d9',
  'purple_soft': '#f1e9fd',
  'success': '#16a34a',
  'success_strong': '#15803d',
  'success_soft': '#e7f6ec',
  'warning': '#b45309',
  'orange': '#c2410c',
  'warning_soft': '#fdf3d7',
  'danger': '#dc2626',
  'danger_soft': '#fdeceb',
  'map_ocean': '#e7d9c6',
  'map_coast': '#b09a80',
  'map_land': '#fbf6ef',
  'map_grid': '#c9b59c',
  'map_label': '#7a6754',
  'start_window_background': '#fdf7f0'
};

/** 午夜紫：深底 + 紫色强调 */
const MIDNIGHT: Record<string, string> = {
  'page_bg': '#12101a',
  'card_bg': '#1b1826',
  'fill_bg': '#262232',
  'border': '#332d42',
  'text_primary': '#ece9f5',
  'text_secondary': '#a99fc0',
  'text_tertiary': '#6d6483',
  'text_disabled': '#857b9b',
  'accent': '#8b5cf6',
  'accent_light': '#a78bfa',
  'accent_light2': '#c4b5fd',
  'accent_soft': '#2a2145',
  'purple': '#a371f7',
  'purple_light': '#bc8cff',
  'purple_soft': '#221a3d',
  'success': '#34d399',
  'success_strong': '#10b981',
  'success_soft': '#0d2a20',
  'warning': '#fbbf24',
  'orange': '#fb923c',
  'warning_soft': '#2a2110',
  'danger': '#fb7185',
  'danger_soft': '#3a1018',
  'map_ocean': '#0c1020',
  'map_coast': '#3b3a63',
  'map_land': '#262244',
  'map_grid': '#3a3560',
  'map_label': '#8d86b3',
  'start_window_background': '#12101a'
};

const PALETTES: Record<string, Record<string, string>> = {
  'ocean': LIGHT,
  'forest': FOREST,
  'sunset': SUNSET,
  'midnight': MIDNIGHT
};

export class Theme {
  static readonly OPTIONS: ThemeOption[] = [
    { id: 'system', name: '跟随系统', accent: '#2563eb', dark: false },
    { id: 'ocean', name: '经典蓝', accent: '#2563eb', dark: false },
    { id: 'forest', name: '森林绿', accent: '#15803d', dark: false },
    { id: 'sunset', name: '暖阳橙', accent: '#ea580c', dark: false },
    { id: 'midnight', name: '午夜紫', accent: '#8b5cf6', dark: true }
  ];

  static current(): string {
    const id = AppStorage.get<string>('theme_id');
    return id !== undefined ? id : 'system';
  }

  static sysDark(): boolean {
    const d = AppStorage.get<boolean>('sys_dark');
    return d !== undefined && d;
  }

  static isDark(): boolean {
    const id = Theme.current();
    if (id === 'midnight') {
      return true;
    }
    if (id === 'system') {
      return Theme.sysDark();
    }
    return false;
  }

  static palette(): Record<string, string> {
    const id = Theme.current();
    if (id === 'system') {
      return Theme.sysDark() ? DARK : LIGHT;
    }
    const p = PALETTES[id];
    return p !== undefined ? p : LIGHT;
  }

  /** 取语义色（字符串，可直接用于任意 ResourceColor 属性） */
  static color(key: string): string {
    const pal = Theme.palette();
    const v = pal[key];
    return v !== undefined ? v : '#808080';
  }

  private static bump(): void {
    const v = AppStorage.get<number>('theme_ver');
    AppStorage.setOrCreate('theme_ver', (v !== undefined ? v : 0) + 1);
  }

  /** 同步应用级色彩模式：让系统组件（标题栏、返回键、弹窗、下拉框等）跟随应用主题 */
  private static applyColorMode(ctx: common.UIAbilityContext | null, id: string): void {
    try {
      if (ctx === null) {
        return;
      }
      const mode: ConfigurationConstant.ColorMode =
        id === 'midnight' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK :
          id === 'system' ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET :
            ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      ctx.getApplicationContext().setColorMode(mode);
    } catch (_e) {
      // 设置失败时仅影响系统组件配色，不影响自定义色板
    }
  }

  /** 切换主题（同步生效并持久化） */
  static setTheme(id: string, ctx: common.UIAbilityContext | null): void {
    AppStorage.setOrCreate('theme_id', id);
    Theme.applyColorMode(ctx, id);
    Theme.bump();
    if (ctx !== null) {
      Theme.persist(ctx, id);
    }
  }

  private static async persist(ctx: common.UIAbilityContext, id: string): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, 'theme_prefs');
      p.putSync('theme_id', id);
      await p.flush();
    } catch (_e) {
      // 持久化失败不影响当前会话
    }
  }

  /** 启动初始化：读取系统深色与已保存主题 */
  static init(ctx: common.UIAbilityContext): void {
    const dark = ctx.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate('sys_dark', dark);
    AppStorage.setOrCreate('theme_id', 'system');
    AppStorage.setOrCreate('theme_ver', 0);
    preferences.getPreferences(ctx, 'theme_prefs').then((p: preferences.Preferences) => {
      const v = p.getSync('theme_id', 'system');
      if (typeof v === 'string' && v !== 'system') {
        AppStorage.setOrCreate('theme_id', v);
        Theme.applyColorMode(ctx, v);
        Theme.bump();
      }
    }).catch((_e: Error) => {
      // 读取失败使用默认主题
    });
  }

  /** 系统深浅色变化时调用 */
  static onConfigurationUpdate(config: Configuration): void {
    const dark = config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate('sys_dark', dark);
    Theme.bump();
  }
}
