/**
 * 敏感凭据安全存储（v0.9.1 新增，AssetStore Kit 关键资产存储服务）
 * 密码 / API Key / 证书口令等敏感数据写入系统关键资产（安全环境加密存储），不再明文放 Preferences：
 * - 读取：Asset 优先；若 Asset 无记录而旧明文存在，自动迁移并删除明文
 * - 写入：Asset 优先，成功后清除旧明文；Asset 服务不可用或数据超限时仅保留在进程内存，绝不写入明文
 * - 空值写入即删除（Asset、内存与明文同步清理）
 */
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'SecureStore';
/** 关键资产错误码：未找到 */
const ERR_NOT_FOUND = 24000002;
/** 关键资产错误码：已存在 */
const ERR_ALREADY_EXISTS = 24000003;

export class SecureStore {
  private static encoder: util.TextEncoder = new util.TextEncoder();
  private static decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  /** Asset 不可用时的进程内兜底（不落盘，避免明文凭据写入 Preferences） */
  private static memory: Map<string, string> = new Map<string, string>();

  /**
   * 读取敏感凭据
   * Asset 优先；无记录时自动迁移旧 Preferences 明文；服务异常时回退读明文
   */
  static async get(ctx: common.Context, key: string): Promise<string> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const res = await asset.query(query);
      if (res.length > 0) {
        const secret = res[0].get(asset.Tag.SECRET);
        if (secret instanceof Uint8Array) {
          const value = SecureStore.decoder.decodeToString(secret);
          SecureStore.memory.set(key, value);
          return value;
        }
      }
      return SecureStore.memory.has(key) ? SecureStore.memory.get(key) as string : '';
    } catch (e) {
      const err = e as BusinessError;
      if (err.code === ERR_NOT_FOUND) {
        // Asset 无记录：尝试从旧明文迁移
        const legacy = await SecureStore.readPref(ctx, key);
        if (legacy !== '') {
          try {
            await SecureStore.addToAsset(key, legacy);
            await SecureStore.deletePref(ctx, key);
          } catch (e2) {
            hilog.warn(0x0000, TAG, 'migrate %{public}s failed', key);
          }
        }
        return legacy;
      }
      // 服务异常：优先用内存值，其次读旧版明文（仅为兼容历史数据）
      hilog.warn(0x0000, TAG, 'query failed %{public}d, fallback', err.code);
      if (SecureStore.memory.has(key)) {
        return SecureStore.memory.get(key) as string;
      }
      return await SecureStore.readPref(ctx, key);
    }
  }

  /**
   * 写入敏感凭据
   * Asset 优先，成功后清除旧明文；失败回退 Preferences
   */
  static async put(ctx: common.Context, key: string, value: string): Promise<void> {
    if (value === '') {
      SecureStore.memory.delete(key);
      await SecureStore.removeFromAsset(key);
      await SecureStore.deletePref(ctx, key);
      return;
    }
    try {
      await SecureStore.addToAsset(key, value);
      SecureStore.memory.set(key, value);
      await SecureStore.deletePref(ctx, key);
    } catch (e) {
      const err = e as BusinessError;
      // 安全兜底：仅保留在内存，不写明文，避免凭据以明文形式落盘
      hilog.warn(0x0000, TAG, 'put %{public}s failed %{public}d, keep in memory only', key, err.code);
      SecureStore.memory.set(key, value);
    }
  }

  /** 新增（已存在则更新） */
  private static async addToAsset(key: string, value: string): Promise<void> {
    const attr: asset.AssetMap = new Map();
    attr.set(asset.Tag.SECRET, SecureStore.encoder.encodeInto(value));
    attr.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
    attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(attr);
    } catch (e) {
      const err = e as BusinessError;
      if (err.code === ERR_ALREADY_EXISTS) {
        const q: asset.AssetMap = new Map();
        q.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
        const upd: asset.AssetMap = new Map();
        upd.set(asset.Tag.SECRET, SecureStore.encoder.encodeInto(value));
        await asset.update(q, upd);
      } else {
        throw new Error('asset add failed: ' + err.code.toString());
      }
    }
  }

  /** 删除关键资产（不存在或服务异常时忽略） */
  private static async removeFromAsset(key: string): Promise<void> {
    try {
      const q: asset.AssetMap = new Map();
      q.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
      await asset.remove(q);
    } catch (e) {
      // 忽略
    }
  }

  private static async readPref(ctx: common.Context, key: string): Promise<string> {
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      return p.getSync(key, '') as string;
    } catch (e) {
      return '';
    }
  }

  private static async deletePref(ctx: common.Context, key: string): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      await p.delete(key);
      await p.flush();
    } catch (e) {
      // 忽略
    }
  }
}
