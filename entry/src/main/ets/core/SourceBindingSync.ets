import { KVStore } from '../infra/KVStore';
import { JsonUtil, JsonRecord } from '../utils/JsonUtil';
import { MusicItem } from '../common/model/MediaTypes';
import { MediaUtils } from '../utils/MediaUtils';
import { pluginManager } from '../plugin/PluginManager';
import { Plugin } from '../plugin/Plugin';
import { musicSheet } from './MusicSheet';
import { trackPlayer } from './TrackPlayer';
import { LxmcImport } from './LxmcImport';
import { MediaCache } from './MediaCache';
import { PreferredSourceStore } from './PreferredSourceStore';
import { Log } from '../utils/Log';
import { LOCAL_PLUGIN_PLATFORM } from '../common/Consts';

/**
 * 歌单音源绑定同步：
 * 1) 记录每个插件名的内容指纹（脚本 hash）。插件更新（hash 变化）或删除后，
 *    清理该插件对应的缓存直链/偏好源，避免继续使用旧音源缓存；
 * 2) 扫描歌单中「平台插件已不存在」的歌曲，后台用当前启用的插件按 歌名+歌手 重新匹配，
 *    命中即回写歌单/队列，下次播放直接用新音源。
 * 启动后在后台低并发执行，不阻塞首屏。
 */
export class SourceBindingSync {
  private static readonly STORE_NAME = 'MuWan.sourceBinding';
  private static readonly MAX_PER_RUN: number = 20;
  private static running: boolean = false;
  private static listenerRegistered: boolean = false;
  private static pendingTimer: number = -1;

  private static store(): KVStore {
    return KVStore.getOrCreate(SourceBindingSync.STORE_NAME);
  }

  /** 启动同步（幂等，后台执行）；并监听插件安装/更新/卸载事件即时触发 */
  static syncInBackground(): void {
    if (!SourceBindingSync.listenerRegistered) {
      SourceBindingSync.listenerRegistered = true;
      pluginManager.onOrderUpdated((): void => {
        SourceBindingSync.scheduleSoon();
      });
    }
    SourceBindingSync.scheduleSoon();
  }

  /** 延迟执行（防抖）：插件批量导入/订阅同步时合并为一次 */
  private static scheduleSoon(): void {
    if (SourceBindingSync.pendingTimer !== -1) {
      clearTimeout(SourceBindingSync.pendingTimer);
    }
    SourceBindingSync.pendingTimer = setTimeout((): void => {
      SourceBindingSync.pendingTimer = -1;
      if (SourceBindingSync.running) {
        // 上一轮还没跑完：稍后再补一轮
        SourceBindingSync.scheduleSoon();
        return;
      }
      SourceBindingSync.running = true;
      SourceBindingSync.run().catch((e: Object): void => {
        Log.warn('音源绑定同步失败: ' + (e instanceof Error ? e.message : ''));
      }).finally((): void => {
        SourceBindingSync.running = false;
      });
    }, 1500);
  }

  private static readFingerprints(): Record<string, string> {
    const raw: string = SourceBindingSync.store().get('fingerprints');
    const out: Record<string, string> = {};
    if (raw.length === 0) {
      return out;
    }
    const rec: JsonRecord | null = JsonUtil.parseRecord(raw);
    if (rec === null) {
      return out;
    }
    for (const key of Object.keys(rec)) {
      out[key] = JsonUtil.recStr(rec, key);
    }
    return out;
  }

  private static saveFingerprints(rec: Record<string, string>): void {
    const out: Record<string, Object> = {};
    for (const key of Object.keys(rec)) {
      out[key] = rec[key];
    }
    SourceBindingSync.store().set('fingerprints', JsonUtil.safeStringify(out));
  }

  private static async run(): Promise<void> {
    const plugins: Array<Plugin> = pluginManager.getSortedPlugins();
    const current: Record<string, string> = {};
    const changedPlatforms: Array<string> = [];
    const old: Record<string, string> = SourceBindingSync.readFingerprints();
    for (const p of plugins) {
      if (p.name.length === 0) {
        continue;
      }
      current[p.name] = p.hash;
      if (old[p.name] !== undefined && old[p.name] !== p.hash) {
        changedPlatforms.push(p.name);
      }
    }
    const removedPlatforms: Array<string> = [];
    for (const name of Object.keys(old)) {
      if (current[name] === undefined) {
        removedPlatforms.push(name);
      }
    }

    // 插件内容更新/被删除：失效其缓存直链与偏好源，播放时重新取链
    if (changedPlatforms.length > 0 || removedPlatforms.length > 0) {
      const invalidPlatforms: Array<string> = changedPlatforms.concat(removedPlatforms);
      PreferredSourceStore.invalidatePlatforms(invalidPlatforms);
      Log.info('音源绑定同步：插件变更 ' + invalidPlatforms.join(','));
    }

    const missingPlatforms: Set<string> = new Set<string>();
    const knownNames: Set<string> = new Set<string>();
    for (const p of plugins) {
      if (p.name.length > 0) {
        knownNames.add(p.name);
      }
    }

    // 收集需要处理的歌曲：插件缺失的平台优先；插件已更新则只需要清缓存（上面已处理）
    const allSheets = musicSheet.sheets;
    const targets: Array<MusicItem> = [];
    for (const sheet of allSheets) {
      const list: Array<MusicItem> = musicSheet.getMusicList(sheet.id);
      for (const item of list) {
        if (item.platform.length === 0 || MediaUtils.getLocalPath(item) !== null ||
          item.platform === LOCAL_PLUGIN_PLATFORM) {
          continue;
        }
        if (!knownNames.has(item.platform)) {
          missingPlatforms.add(item.platform);
          targets.push(item);
          continue;
        }
        if (changedPlatforms.includes(item.platform)) {
          // 插件脚本已更新：旧直链缓存失效，同时按歌曲身份重新解析一次平台/id 绑定
          MediaCache.invalidateSourceCache(item);
          targets.push(item);
        }
      }
    }
    SourceBindingSync.saveFingerprints(current);

    if (targets.length === 0) {
      return;
    }
    Log.info('音源绑定同步：待重新匹配 ' + targets.length.toString() +
      ' 首（缺失平台 ' + missingPlatforms.size.toString() + ' 个）');
    let matched = 0;
    const limit: number = Math.min(targets.length, SourceBindingSync.MAX_PER_RUN);
    for (let i = 0; i < limit; i++) {
      const item: MusicItem = targets[i];
      if (trackPlayer.isCurrentMusic(item)) {
        continue;
      }
      try {
        // 排除当前平台再搜：插件已更新时优先保留同平台的重新解析结果，必要时才切换其它源
        const exclude: string = changedPlatforms.includes(item.platform) ? '' : item.platform;
        const alt: MusicItem | null = await LxmcImport.resolveSourceCandidates(item, exclude, 1)
          .then((list: Array<MusicItem>): MusicItem | null => list.length > 0 ? list[0] : null);
        if (alt !== null && (alt.platform !== item.platform || alt.id !== item.id)) {
          musicSheet.replaceMusicEverywhere(item, alt);
          trackPlayer.replaceInQueue(item, alt);
          matched++;
        }
      } catch (_e) {
        // 单首失败继续
      }
      // 控制节奏：每首间休 120ms，避免集中请求触发接口限流
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 120);
      });
    }
    if (matched > 0) {
      Log.info('音源绑定同步：已重新匹配并写回 ' + matched.toString() + ' 首');
    }
  }
}
