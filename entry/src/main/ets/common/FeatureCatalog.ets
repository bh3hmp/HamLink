/**
 * 功能目录：底部标签分组的唯一定义源
 * 首页仪表盘与各分类标签页共用，避免重复维护
 * 图标统一使用系统符号（sys.symbol.*），随主题着色，不再使用 emoji
 */
import { I18n } from './I18n';

export interface FeatureItem {
  name: string;
  route: string;
  icon: Resource;
  desc: string;
}

export interface FeatureGroup {
  title: string;
  icon: Resource;
  items: FeatureItem[];
}

function item(nameKey: string, route: string, icon: Resource, descKey: string): FeatureItem {
  const it: FeatureItem = {
    name: I18n.t(nameKey),
    route: route,
    icon: icon,
    desc: I18n.t(descKey)
  };
  return it;
}

/** 首页快捷入口（仪表盘下方 2×2） */
export function buildQuickItems(): FeatureItem[] {
  return [
    item('feat.ft8trcv', 'ft8trcv', $r('sys.symbol.waveform'), 'feat.ft8trcv.desc'),
    item('feat.cwdecoder', 'cwdecoder', $r('sys.symbol.headphones'), 'feat.cwdecoder.desc'),
    item('feat.log', 'log', $r('sys.symbol.book'), 'feat.log.desc'),
    item('feat.map', 'map', $r('sys.symbol.map'), 'feat.map.desc')
  ];
}

/** 分类标签页的功能分组 */
export function buildCategoryGroups(category: string): FeatureGroup[] {
  if (category === 'comm') {
    return [
      {
        title: I18n.t('home.group.tools'),
        icon: $r('sys.symbol.dot_radiowaves_left_and_right'),
        items: [
          item('feat.morse', 'morse', $r('sys.symbol.dot_radiowaves'), 'feat.morse.desc'),
          item('feat.cwdecoder', 'cwdecoder', $r('sys.symbol.headphones'), 'feat.cwdecoder.desc'),
          item('feat.ft8trcv', 'ft8trcv', $r('sys.symbol.waveform'), 'feat.ft8trcv.desc'),
          item('feat.radio', 'radio', $r('sys.symbol.radio'), 'feat.radio.desc'),
          item('feat.aprs', 'aprs', $r('sys.symbol.location_up'), 'feat.aprs.desc'),
          item('feat.sotapota', 'sotapota', $r('sys.symbol.mountain_2_fill'), 'feat.sotapota.desc')
        ]
      },
      {
        title: I18n.t('home.group.sstv'),
        icon: $r('sys.symbol.TV_tv'),
        items: [
          item('feat.sstvencode', 'sstvencode', $r('sys.symbol.TV_tv'), 'feat.sstvencode.desc'),
          item('feat.sstvdecode', 'sstvdecode', $r('sys.symbol.shutter_photo'), 'feat.sstvdecode.desc'),
          item('feat.sstvspectrum', 'sstvspectrum', $r('sys.symbol.waveform'), 'feat.sstvspectrum.desc')
        ]
      }
    ];
  }
  if (category === 'obs') {
    return [
      {
        title: I18n.t('home.group.obs'),
        icon: $r('sys.symbol.compass'),
        items: [
          item('feat.dxcluster', 'dxcluster', $r('sys.symbol.dot_radiowaves_message'), 'feat.dxcluster.desc'),
          item('feat.rbn', 'rbn', $r('sys.symbol.dot_radiowaves_left_and_right'), 'feat.rbn.desc'),
          item('feat.propagation', 'propagation', $r('sys.symbol.sun_max'), 'feat.propagation.desc'),
          item('feat.satellite', 'satellite', $r('sys.symbol.satellite'), 'feat.satellite.desc'),
          item('feat.contestcal', 'contestcal', $r('sys.symbol.calendar'), 'feat.contestcal.desc'),
          item('feat.clock', 'clock', $r('sys.symbol.worldclock'), 'feat.clock.desc')
        ]
      }
    ];
  }
  if (category === 'record') {
    return [
      {
        title: I18n.t('home.group.records'),
        icon: $r('sys.symbol.book'),
        items: [
          item('feat.log', 'log', $r('sys.symbol.book'), 'feat.log.desc'),
          item('feat.contest', 'contest', $r('sys.symbol.flag_checkered'), 'feat.contest.desc'),
          item('feat.qsl', 'qsl', $r('sys.symbol.envelope'), 'feat.qsl.desc'),
          item('feat.stats', 'stats', $r('sys.symbol.list_square'), 'feat.stats.desc'),
          item('feat.sync', 'sync', $r('sys.symbol.arrow_clockwise'), 'feat.sync.desc')
        ]
      }
    ];
  }
  // more
  return [
    {
      title: I18n.t('home.group.aux'),
      icon: $r('sys.symbol.square_grid_2x2'),
      items: [
        item('feat.callsign', 'callsign', $r('sys.symbol.magnifyingglass'), 'feat.callsign.desc'),
        item('feat.exam', 'exam', $r('sys.symbol.square_and_pencil'), 'feat.exam.desc'),
        item('feat.antenna', 'antenna', $r('sys.symbol.ruler_measure'), 'feat.antenna.desc'),
        item('feat.map', 'map', $r('sys.symbol.map'), 'feat.map.desc'),
        item('feat.location', 'location', $r('sys.symbol.location_up'), 'feat.location.desc'),
        item('feat.bandplan', 'bandplan', $r('sys.symbol.ruler'), 'feat.bandplan.desc')
      ]
    },
    {
      title: I18n.t('home.group.settings'),
      icon: $r('sys.symbol.gearshape'),
      items: [
        item('feat.settings', 'settings', $r('sys.symbol.gearshape'), 'feat.settings.desc')
      ]
    }
  ];
}
