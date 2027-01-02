import { KVStore } from '../infra/KVStore';
import { MusicItem } from '../common/model/MediaTypes';
import { JsonUtil, JsonRecord } from '../utils/JsonUtil';

/**
 * 音源偏好存储（软偏好）：按「歌曲身份」记录最近稳定可用的音源。
 *
 * 规则（避免把偶然可用固化成永久绑定）：
 * - 同一音源连续成功 2 次才转为正式偏好（hit >= 2）；
 * - 7 天无成功记录自动过期；
 * - 近期失败 >= 2 次且晚于最近一次成功 → 不再优先使用；
 * - 手动换源 setPreferred 直接置为正式偏好（hit = 2），失败后同样会被降级。
 * 底层用 KVStore 持久化（字符串 JSON），纯同步、无 UI 状态。
 */
export class PreferredSourceStore {
  private static readonly STORE_NAME = 'MuWan.preferredSource';
  private static readonly VERSION = 2;
  private static readonly EXPIRE_MS = 7 * 24 * 60 * 60 * 1000;
  private static readonly TRUST_HITS = 2;
  private static readonly FAIL_LIMIT = 2;

  /** 歌曲身份键：归一化标题|歌手；标题或歌手为空时用 id 兜底避免误合并 */
  private static songKey(item: MusicItem): string {
    const title = (item.title ?? '').trim().toLowerCase();
    const artist = (item.artist ?? '').trim().toLowerCase();
    if (title.length > 0 && artist.length > 0) {
      return title + '|' + artist;
    }
    return (item.platform ?? '') + '@' + (item.id ?? '');
  }

  private static store(): KVStore {
    return KVStore.getOrCreate(PreferredSourceStore.STORE_NAME);
  }

  private static readRecord(key: string): JsonRecord | null {
    const raw: string = PreferredSourceStore.store().get(key);
    if (raw.length === 0) {
      return null;
    }
    return JsonUtil.parseRecord(raw);
  }

  private static write(key: string, platform: string, id: string, title: string, artist: string,
    hit: number, fail: number, lastOkAt: number, lastFailAt: number): void {
    const rec: Record<string, Object> = {
      'version': PreferredSourceStore.VERSION,
      'platform': platform,
      'id': id,
      'title': title,
      'artist': artist,
      'hit': hit,
      'fail': fail,
      'lastOkAt': lastOkAt,
      'lastFailAt': lastFailAt
    };
    PreferredSourceStore.store().set(key, JsonUtil.safeStringify(rec));
  }

  /** 手动换源确认后调用：直接记为正式偏好 */
  static setPreferred(item: MusicItem): void {
    const key = PreferredSourceStore.songKey(item);
    PreferredSourceStore.write(key, item.platform ?? '', item.id ?? '', item.title ?? '', item.artist ?? '',
      PreferredSourceStore.TRUST_HITS, 0, Date.now(), 0);
  }

  /**
   * 记录一次播放结果（成功/失败），用于软偏好升降级。
   * @param item 歌曲条目（title/artist 用于识别同一首歌）
   * @param platform 实际使用的音源插件名
   */
  static recordPlayResult(item: MusicItem, platform: string, ok: boolean): void {
    const name: string = (platform ?? '').trim();
    if (name.length === 0) {
      return;
    }
    const key = PreferredSourceStore.songKey(item);
    const rec: JsonRecord | null = PreferredSourceStore.readRecord(key);
    const now: number = Date.now();
    let hit: number = 0;
    let fail: number = 0;
    let lastOkAt: number = 0;
    let lastFailAt: number = 0;
    let storedPlatform: string = '';
    let storedId: string = '';
    let storedTitle: string = item.title ?? '';
    let storedArtist: string = item.artist ?? '';
    if (rec !== null) {
      storedPlatform = JsonUtil.recStr(rec, 'platform');
      storedId = JsonUtil.recStr(rec, 'id');
      hit = JsonUtil.recNum(rec, 'hit', 0);
      fail = JsonUtil.recNum(rec, 'fail', 0);
      lastOkAt = JsonUtil.recNum(rec, 'lastOkAt', 0);
      lastFailAt = JsonUtil.recNum(rec, 'lastFailAt', 0);
    }
    if (ok) {
      if (storedPlatform !== name || storedId.length === 0) {
        // 换到新音源：重新累计成功次数
        hit = 1;
        storedId = item.id ?? '';
      } else {
        hit++;
      }
      fail = 0;
      lastOkAt = now;
      PreferredSourceStore.write(key, name, storedId, storedTitle, storedArtist, hit, fail, lastOkAt, lastFailAt);
      return;
    }
    if (storedPlatform !== name) {
      // 记录的不是这个音源：只更新该音源的失败记录（新写入时 hit 置 0，不会被选中）
      PreferredSourceStore.write(key, name, item.id ?? '', storedTitle, storedArtist, 0, 1, lastOkAt, now);
      return;
    }
    fail++;
    lastFailAt = now;
    PreferredSourceStore.write(key, name, storedId, storedTitle, storedArtist, hit, fail, lastOkAt, lastFailAt);
  }

  /** 读取当前可用的偏好源；不存在/过期/近期失败过多返回 null */
  static getPreferred(item: MusicItem): MusicItem | null {
    const key = PreferredSourceStore.songKey(item);
    const rec: JsonRecord | null = PreferredSourceStore.readRecord(key);
    if (rec === null) {
      return null;
    }
    const version: number = JsonUtil.recNum(rec, 'version', 1);
    // v1 为永久偏好（无时间与失败信息），已废弃：不直接沿用，让新逻辑重新累计可信度
    if (version !== PreferredSourceStore.VERSION) {
      return null;
    }
    const platform = JsonUtil.recStr(rec, 'platform');
    const id = JsonUtil.recStr(rec, 'id');
    if (platform.length === 0 || id.length === 0) {
      return null;
    }
    const hit: number = JsonUtil.recNum(rec, 'hit', 0);
    const fail: number = JsonUtil.recNum(rec, 'fail', 0);
    const lastOkAt: number = JsonUtil.recNum(rec, 'lastOkAt', 0);
    const lastFailAt: number = JsonUtil.recNum(rec, 'lastFailAt', 0);
    if (hit < PreferredSourceStore.TRUST_HITS) {
      return null;
    }
    if (lastOkAt <= 0 || Date.now() - lastOkAt > PreferredSourceStore.EXPIRE_MS) {
      return null;
    }
    if (fail >= PreferredSourceStore.FAIL_LIMIT && lastFailAt >= lastOkAt) {
      return null;
    }
    const result = new MusicItem();
    result.platform = platform;
    result.id = id;
    result.title = JsonUtil.recStr(rec, 'title', item.title);
    result.artist = JsonUtil.recStr(rec, 'artist', item.artist);
    result.album = item.album;
    result.artwork = item.artwork;
    result.duration = item.duration;
    result.rawLrc = item.rawLrc;
    result.lrc = item.lrc;
    result.qualities = item.qualities;
    result.source = item.source;
    result.extras = item.extras;
    result.url = item.url;
    return result;
  }

  /** 移除某首歌的偏好源（恢复默认行为） */
  static removePreferred(item: MusicItem): void {
    PreferredSourceStore.store().delete(PreferredSourceStore.songKey(item));
  }

  /** 插件内容更新/删除后失效其相关偏好源（下次播放重新累计可信度） */
  static invalidatePlatforms(platforms: Array<string>): void {
    if (platforms.length === 0) {
      return;
    }
    const set: Set<string> = new Set<string>();
    for (const p of platforms) {
      set.add(p);
    }
    const keys: Array<string> = PreferredSourceStore.store().getAllKeys();
    for (const key of keys) {
      const rec: JsonRecord | null = PreferredSourceStore.readRecord(key);
      if (rec === null) {
        continue;
      }
      const platform: string = JsonUtil.recStr(rec, 'platform');
      if (set.has(platform)) {
        PreferredSourceStore.store().delete(key);
      }
    }
  }
}
