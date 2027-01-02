import { KVStore } from '../infra/KVStore';
import { JsonUtil, JsonRecord } from '../utils/JsonUtil';
import { SortType } from '../common/Consts';
import { MusicItem } from '../common/model/MediaTypes';
import { SheetItem } from '../common/model/SheetTypes';
import { MediaUtils } from '../utils/MediaUtils';
import { CLOUD_PLUGIN_PLATFORM, LOCAL_PLUGIN_PLATFORM } from '../common/Consts';

/**
 * 歌单存储层（移植自 musicSheet/storage.ts）
 * 每个数据域独立 KVStore：LocalSheet.<key>
 */
export class MusicSheetStorage {
  private static storeOf(key: string): KVStore {
    return KVStore.getOrCreate('LocalSheet.' + key);
  }

  private static getData(key: string): Object | null {
    return JsonUtil.parseAny(MusicSheetStorage.storeOf(key).get('data'));
  }

  private static setData(key: string, value: JsonRecord | Array<JsonRecord>): void {
    MusicSheetStorage.storeOf(key).set('data', JSON.stringify(value));
  }

  private static removeData(key: string): void {
    MusicSheetStorage.storeOf(key).clearAll();
  }

  /** 存储歌单基本信息 */
  static setSheets(sheets: Array<SheetItem>): void {
    const arr: Array<JsonRecord> = [];
    for (const s of sheets) {
      arr.push(s.toRecord());
    }
    MusicSheetStorage.setData('music-sheets', arr);
  }

  /** 获取歌单基本信息 */
  static getSheets(): Array<SheetItem> | null {
    const raw = MusicSheetStorage.getData('music-sheets');
    const arr = JsonUtil.objToRecordArray(raw);
    if (arr === null) {
      return null;
    }
    const result: Array<SheetItem> = [];
    for (const rec of arr) {
      result.push(SheetItem.fromRecord(rec));
    }
    return result;
  }

  /** 存储收藏的歌单 */
  static setStarredSheets(sheets: Array<SheetItem>): void {
    const arr: Array<JsonRecord> = [];
    for (const s of sheets) {
      arr.push(s.toRecord());
    }
    MusicSheetStorage.setData('starred-sheets', arr);
  }

  /** 获取收藏的歌单 */
  static getStarredSheets(): Array<SheetItem> | null {
    const raw = MusicSheetStorage.getData('starred-sheets');
    const arr = JsonUtil.objToRecordArray(raw);
    if (arr === null) {
      return null;
    }
    const result: Array<SheetItem> = [];
    for (const rec of arr) {
      result.push(SheetItem.fromRecord(rec));
    }
    return result;
  }

  /**
   * 歌单持久化前的清洗：网络歌曲只保存「歌曲身份 + 平台/id 绑定」，
   * 不落盘播放直链与解析缓存（url / source / 相关 extras）。
   * 直链有有效期且会随插件更新失效，统一由 MediaCache/AudioCacheProxy（带 TTL 与插件 hash）管理，
   * 播放时再按当前插件实时取链；本地/云端等稳定直链保留。
   */
  private static toPlaylistRecord(it: MusicItem): JsonRecord {
    const stable: boolean = it.platform === LOCAL_PLUGIN_PLATFORM ||
      it.platform === CLOUD_PLUGIN_PLATFORM ||
      it.platform === 'webdav' || it.platform === 'local' ||
      MediaUtils.getLocalPath(it) !== null;
    if (stable) {
      return it.toPersistRecord();
    }
    const copy: MusicItem = it.clone();
    copy.url = '';
    copy.source = {};
    const cleanExtras: Record<string, Object> = {};
    for (const k of Object.keys(copy.extras)) {
      const v: Object | null | undefined = copy.extras[k];
      if (v !== undefined && v !== null && (k === 'headers' || k === 'userAgent' || k === '__lxLocalPath' ||
        k === 'lyricOffset' || k === 'sumy_raw' || k.startsWith('lx_'))) {
        cleanExtras[k] = v;
      }
    }
    copy.extras = cleanExtras;
    // qualities 里可能带搜索时返回的临时直链，不落盘（保留字段形态但清空 url）
    const cleanQualities: JsonRecord = {};
    for (const q of Object.keys(copy.qualities)) {
      const qRec = JsonUtil.objToRecord(copy.qualities[q]);
      if (qRec !== null && JsonUtil.recStr(qRec, 'url').length === 0) {
        cleanQualities[q] = qRec;
      }
    }
    copy.qualities = cleanQualities;
    return copy.toPersistRecord();
  }

  /** 存储歌单内的歌曲 */
  static setMusicList(sheetId: string, musicList: Array<MusicItem>): void {
    const arr: Array<JsonRecord> = [];
    for (const it of musicList) {
      arr.push(MusicSheetStorage.toPlaylistRecord(it));
    }
    MusicSheetStorage.setData(sheetId, arr);
  }

  /** 获取歌单内的歌曲 */
  static getMusicList(sheetId: string): Array<MusicItem> {
    const raw = MusicSheetStorage.getData(sheetId);
    const arr = JsonUtil.objToRecordArray(raw);
    if (arr === null) {
      return [];
    }
    const result: Array<MusicItem> = [];
    for (const rec of arr) {
      result.push(MusicItem.fromRecord(rec));
    }
    return result;
  }

  /** 清空歌单内的歌曲/其他信息 */
  static removeMusicList(sheetId: string): void {
    MusicSheetStorage.removeData(sheetId);
  }

  /** 设置歌单元信息 */
  static setSheetMeta(sheetId: string, key: string, value: string): void {
    MusicSheetStorage.storeOf(sheetId).set('meta.' + key, value);
  }

  /** 读取歌单元信息 */
  static getSheetMeta(sheetId: string, key: string): string | null {
    const v = MusicSheetStorage.storeOf(sheetId).get('meta.' + key);
    return v.length > 0 ? v : null;
  }

  /** 读取歌单排序类型 */
  static getSheetSortType(sheetId: string): SortType {
    const v = MusicSheetStorage.getSheetMeta(sheetId, 'sort');
    return MusicSheetStorage.sortTypeFromStr(v);
  }

  static sortTypeFromStr(s: string | null): SortType {
    if (s === null) {
      return SortType.None;
    }
    if (s === SortType.Title) {
      return SortType.Title;
    }
    if (s === SortType.Artist) {
      return SortType.Artist;
    }
    if (s === SortType.Album) {
      return SortType.Album;
    }
    if (s === SortType.Newest) {
      return SortType.Newest;
    }
    if (s === SortType.Oldest) {
      return SortType.Oldest;
    }
    return SortType.None;
  }
}
