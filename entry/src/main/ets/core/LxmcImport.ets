import { fileIo as fs } from '@kit.CoreFileKit';
import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { PathConst } from '../common/PathConst';
import { LX_IMPORT_PLATFORM } from '../common/Consts';
import { JsonUtil, JsonRecord } from '../utils/JsonUtil';
import { MusicItem } from '../common/model/MediaTypes';
import { SearchResult, SupportMediaType } from '../common/model/SheetTypes';
import { pluginManager } from '../plugin/PluginManager';
import { Plugin } from '../plugin/Plugin';
import { musicSheet } from './MusicSheet';
import { FileUtils } from '../utils/FileUtils';
import { MinDistance } from '../utils/MinDistance';
import { SourceHealthStore } from './SourceHealthStore';

/**
 * 洛雪音乐（.lxmc）歌单导入
 *
 * 文件格式：gzip 压缩的 JSON，结构为
 *   { type: 'playList_v2',     data: [ { id, name, list: [...] } ] }   ← 导出「全部歌单」，data 是数组
 *   { type: 'playListPart_v2', data:   { id, name, list: [...] }   }   ← 导出「单个子歌单」，data 是对象
 * 兼容：未压缩的同结构 JSON；单歌单 { type: 'playList', list: [...] }。
 *
 * 导入策略：
 * 1. 每个非空歌单建成一个自建歌单（保持原曲目顺序）；
 * 2. 曲目先以占位平台 LX_IMPORT_PLATFORM 入库，界面上可立即看到；
 * 3. 随后按「歌名 + 歌手」在所有已启用音源中搜索并取最优匹配（同曲复用缓存，避免反复请求），
 *    命中则替换为真实音源条目，未命中的保留占位平台 —— 播放时提示无法播放。
 */

/** 单首洛雪曲目的解析结果 */
export class LxSongMeta {
  name: string = '';
  singer: string = '';
  source: string = '';
  albumName: string = '';
  picUrl: string = '';
  songId: string = '';
  hash: string = '';
  duration: number = 0;
}

/** 洛雪歌单 */
export class LxPlaylist {
  name: string = '';
  items: Array<MusicItem> = [];
  metas: Array<LxSongMeta> = [];
}

/** 解析结果 */
export class LxParseResult {
  ok: boolean = false;
  message: string = '';
  playlists: Array<LxPlaylist> = [];
  songCount: number = 0;
}

/** 导入进度（供页面刷新用） */
export class LxImportProgress {
  total: number = 0;
  done: number = 0;
  matched: number = 0;
  failed: number = 0;
  sheetName: string = '';
  finished: boolean = false;
  cancelled: boolean = false;
}

/** 导入结果 */
export class LxImportResult {
  ok: boolean = false;
  message: string = '';
  sheetNames: Array<string> = [];
  songCount: number = 0;
  matched: number = 0;
  failed: number = 0;
}

/**
 * 全局导入状态：匹配是纯后台任务，进度写在这里，
 * 由独立的进度条组件订阅，避免每次进度变化都把整页重建一遍。
 */
@ObservedV2
export class LxImportState {
  /** 是否展示进度条（导入开始 → 结束后短暂保留） */
  @Trace visible: boolean = false;
  /** 是否正在匹配（false 且 visible 为 true 表示刚结束） */
  @Trace running: boolean = false;
  /** 用户点了「收起」，本次导入不再展示进度条 */
  @Trace minimized: boolean = false;
  @Trace title: string = '';
  @Trace text: string = '';
  @Trace done: number = 0;
  @Trace total: number = 0;
  @Trace matched: number = 0;
  @Trace failed: number = 0;
  /** 已建好的歌单数量（解析阶段先用） */
  @Trace sheetCount: number = 0;

  reset(): void {
    this.visible = false;
    this.running = false;
    this.minimized = false;
    this.title = '';
    this.text = '';
    this.done = 0;
    this.total = 0;
    this.matched = 0;
    this.failed = 0;
    this.sheetCount = 0;
  }
}

/** 全局单例（页面与进度条组件共用） */
export const lxImportState: LxImportState = new LxImportState();

export class LxmcImport {
  /** 用户点了「停止」（只停匹配，已导入的歌单保留） */
  private static cancelled: boolean = false;
  /** 匹配并发数（网络等待型任务，并发可开大一些） */
  private static readonly MATCH_CONCURRENCY = 6;
  /** 单插件搜索超时（毫秒）：正常音源 1~2s 内必有响应，超时基本等于挂了 */
  private static readonly SEARCH_TIMEOUT_MS = 4500;
  /** 每匹配多少首回写一次歌单（减少 KV 写入次数） */
  private static readonly FLUSH_EVERY = 40;
  /** 连续失败多少次后本次导入直接跳过该音源 */
  private static readonly BREAKER_LIMIT = 3;
  /** 进度上报节流间隔（毫秒） */
  private static readonly PUBLISH_INTERVAL_MS = 160;
  /** 单个音源连续失败计数（熔断用） */
  private static pluginFails: Map<string, number> = new Map<string, number>();
  /** 上次上报时间 */
  private static lastPublish: number = 0;
  /** 解压后文本上限（防御超大文件） */
  private static readonly MAX_TEXT_LENGTH = 64 * 1024 * 1024;

  static cancel(): void {
    LxmcImport.cancelled = true;
  }

  static isCancelled(): boolean {
    return LxmcImport.cancelled;
  }

  // ───────────────────────── 播放期实时匹配 ─────────────────────────

  /** 播放期匹配成功缓存（同一首不重复搜；键 = 归一化 歌名|歌手） */
  private static playCache: Map<string, MusicItem> = new Map();
  /** 播放期匹配成功缓存时间（命中结果带 TTL，避免一次偶然命中长期固化） */
  private static playCacheAt: Map<string, number> = new Map();
  /** 播放期匹配失败负缓存（键 → 时间戳）；TTL 内不重复搜索，避免每次点播放都等数秒 */
  private static missCache: Map<string, number> = new Map();
  private static readonly MISS_TTL_MS = 5 * 60 * 1000;
  private static readonly HIT_TTL_MS = 10 * 60 * 1000;

  /**
   * 播放期实时匹配：为「导入时未匹配到音源」的占位条目、或拉源失败的条目
   * 临时搜一次可用音源。命中返回真实音源条目（不写歌单，由调用方决定是否回写），
   * 全部失败返回 null。
   * @param excludePlatform 排除的平台（拉源失败自动换源时排除当前平台，保证真的换了源）
   */
  static async resolveSource(item: MusicItem, excludePlatform: string = ''): Promise<MusicItem | null> {
    if (item.title.length === 0 || LxmcImport.isLocalDummy(item)) {
      return null;
    }
    const key = LxmcImport.cacheKey(item.title, item.artist) + '#' + excludePlatform;
    const cached: MusicItem | undefined = LxmcImport.playCache.get(key);
    const cachedAt: number | undefined = LxmcImport.playCacheAt.get(key);
    if (cached !== undefined && cachedAt !== undefined && Date.now() - cachedAt < LxmcImport.HIT_TTL_MS) {
      return LxmcImport.withFallback(cached.clone(), item);
    }
    const missedAt: number | undefined = LxmcImport.missCache.get(key);
    if (missedAt !== undefined && Date.now() - missedAt < LxmcImport.MISS_TTL_MS) {
      return null;
    }
    const hit = await LxmcImport.searchBest(item, true, excludePlatform);
    if (hit === null) {
      LxmcImport.missCache.set(key, Date.now());
      return null;
    }
    LxmcImport.playCache.set(key, hit.clone());
    LxmcImport.playCacheAt.set(key, Date.now());
    LxmcImport.missCache.delete(key);
    return LxmcImport.withFallback(hit.clone(), item);
  }

  /**
   * 播放期换源候选链：并发搜索各音源，按「匹配分 + 健康度惩罚」排序返回多个候选，
   * 供自动换源逐个验证与尝试；健康度差的音源降权，冷却中的音源在有健康候选时跳过。
   * @param excludePlatform 排除的当前平台
   * @param maxCount 最多返回候选数
   */
  static async resolveSourceCandidates(item: MusicItem, excludePlatform: string = '',
    maxCount: number = 3): Promise<Array<MusicItem>> {
    const out: Array<MusicItem> = [];
    if (item.title.length === 0 || LxmcImport.isLocalDummy(item)) {
      return out;
    }
    const keywords: Array<string> = LxmcImport.keywordList(item);
    if (keywords.length === 0) {
      return out;
    }
    const plugins: Array<Plugin> = LxmcImport.sortedAlivePlugins();
    if (plugins.length === 0) {
      return out;
    }
    const tasks: Array<Promise<Array<MusicItem> | null>> = [];
    for (const plugin of plugins) {
      tasks.push(LxmcImport.searchPluginTimed(plugin, keywords[0]));
    }
    const groups: Array<Array<MusicItem> | null> = await Promise.all(tasks);
    const candidates: Array<MusicItem> = [];
    for (let i = 0; i < plugins.length; i++) {
      const group: Array<MusicItem> | null = groups[i];
      if (group === null) {
        LxmcImport.notePlugin(plugins[i], true);
        continue;
      }
      LxmcImport.notePlugin(plugins[i], false);
      let best: MusicItem | null = null;
      let bestScore: number = Number.POSITIVE_INFINITY;
      for (const cand of group) {
        if (excludePlatform.length > 0 && cand.platform === excludePlatform) {
          continue;
        }
        const sc: number = LxmcImport.scoreOf(item, cand);
        if (sc < 0) {
          continue;
        }
        if (sc < bestScore) {
          bestScore = sc;
          best = cand;
        }
      }
      if (best !== null) {
        candidates.push(best);
      }
    }
    if (candidates.length === 0) {
      return out;
    }
    candidates.sort((a: MusicItem, b: MusicItem): number => {
      const sa: number = LxmcImport.scoreOf(item, a) + SourceHealthStore.penalty(a.platform) * 2;
      const sb: number = LxmcImport.scoreOf(item, b) + SourceHealthStore.penalty(b.platform) * 2;
      return sa - sb;
    });
    for (const cand of candidates) {
      out.push(cand);
      if (out.length >= maxCount) {
        break;
      }
    }
    return out;
  }

  /** 匹配结果缺封面/时长时用原条目补齐 */
  private static withFallback(matched: MusicItem, source: MusicItem): MusicItem {
    if (matched.artwork.length === 0) {
      matched.artwork = source.artwork;
    }
    if (matched.duration <= 0) {
      matched.duration = source.duration;
    }
    return matched;
  }

  // ───────────────────────── 解析 ─────────────────────────

  /** 读取选择器 URI → 复制到缓存 → 解压（gzip 或纯文本）→ 解析 */
  static async parseUri(uri: string): Promise<LxParseResult> {
    const ext = uri.toLowerCase().endsWith('.json') ? 'json' : 'lxmc';
    const tmpPath = PathConst.cachePath + 'lxmc_import_' + Date.now().toString() + '.' + ext;
    try {
      const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
      fs.copyFileSync(src.fd, dst.fd);
      fs.closeSync(src);
      fs.closeSync(dst);
    } catch (e) {
      const detail = e instanceof Error ? e.message : '';
      return LxmcImport.failed('读取文件失败' + (detail.length > 0 ? '：' + detail : ''));
    }

    let text = '';
    try {
      text = await LxmcImport.readAsText(tmpPath);
    } catch (e) {
      const detail = e instanceof Error ? e.message : '';
      FileUtils.unlink(tmpPath);
      return LxmcImport.failed('解析文件失败' + (detail.length > 0 ? '：' + detail : ''));
    }
    FileUtils.unlink(tmpPath);
    if (text.length === 0) {
      return LxmcImport.failed('文件内容为空');
    }
    if (text.length > LxmcImport.MAX_TEXT_LENGTH) {
      return LxmcImport.failed('文件过大');
    }
    return LxmcImport.parseText(text);
  }

  /** 读文件为文本：gzip 魔数则先解压 */
  private static async readAsText(path: string): Promise<string> {
    const head = LxmcImport.readHead(path);
    const isGzip = head.length >= 2 && head[0] === 0x1f && head[1] === 0x8b;
    if (!isGzip) {
      const raw = FileUtils.readFileText(path);
      return raw === null ? '' : raw;
    }
    const gz = zlib.createGZipSync();
    await gz.gzopen(path, 'rb');
    const chunks: Array<Uint8Array> = [];
    let total = 0;
    try {
      while (total < LxmcImport.MAX_TEXT_LENGTH) {
        const buf = new ArrayBuffer(256 * 1024);
        const read = await gz.gzread(buf);
        if (read <= 0) {
          break;
        }
        chunks.push(new Uint8Array(buf, 0, read).slice());
        total += read;
      }
    } finally {
      await gz.gzcloser();
    }
    const all = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) {
      all.set(chunk, offset);
      offset += chunk.length;
    }
    const decoder = util.TextDecoder.create('utf-8');
    return decoder.decodeToString(all);
  }

  /** 读取文件头两个字节（判断 gzip 魔数） */
  private static readHead(path: string): Uint8Array {
    let file: fs.File | null = null;
    try {
      file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const buf = new ArrayBuffer(2);
      const read = fs.readSync(file.fd, buf);
      return new Uint8Array(buf, 0, read);
    } catch (e) {
      return new Uint8Array(0);
    } finally {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (e) {
        }
      }
    }
  }

  private static failed(message: string): LxParseResult {
    const r = new LxParseResult();
    r.ok = false;
    r.message = message;
    return r;
  }

  /** 解析洛雪歌单 JSON 文本 */
  static parseText(text: string): LxParseResult {
    let rootKind = '';
    const root = JsonUtil.parseRecord(text);
    if (root !== null) {
      rootKind = JsonUtil.recStr(root, 'type');
      const list = LxmcImport.buildFromRoot(root);
      if (list.length > 0) {
        return LxmcImport.finishParse(list);
      }
    }
    // 兜底：顶层直接是歌单数组
    const arr = JsonUtil.parseRecordArray(text);
    if (arr !== null) {
      const playlists: Array<LxPlaylist> = [];
      for (let i = 0; i < arr.length; ++i) {
        const pl = LxmcImport.buildPlaylist(arr[i], '歌单 ' + (i + 1).toString());
        if (pl !== null) {
          playlists.push(pl);
        }
      }
      if (playlists.length > 0) {
        return LxmcImport.finishParse(playlists);
      }
    }
    if (rootKind.length > 0) {
      return LxmcImport.failed('不支持的洛雪歌单格式（type = ' + rootKind + '）');
    }
    return LxmcImport.failed('不是有效的洛雪歌单文件');
  }

  private static finishParse(playlists: Array<LxPlaylist>): LxParseResult {
    const r = new LxParseResult();
    r.ok = true;
    r.playlists = playlists;
    let count = 0;
    for (const pl of playlists) {
      count += pl.items.length;
    }
    r.songCount = count;
    if (count === 0) {
      r.ok = false;
      r.message = '歌单内没有歌曲';
    }
    return r;
  }

  /** 从根对象取歌单数组 */
  private static buildFromRoot(root: JsonRecord): Array<LxPlaylist> {
    const playlists: Array<LxPlaylist> = [];
    const dataArr = JsonUtil.objToRecordArray(root['data']);
    if (dataArr !== null) {
      for (let i = 0; i < dataArr.length; ++i) {
        const pl = LxmcImport.buildPlaylist(dataArr[i], '歌单 ' + (i + 1).toString());
        if (pl !== null) {
          playlists.push(pl);
        }
      }
      return playlists;
    }
    // 单个子歌单：{ type: 'playListPart_v2', data: { name, list: [...] } }
    const dataRec = JsonUtil.objToRecord(root['data']);
    if (dataRec !== null) {
      const singlePart = LxmcImport.buildPlaylist(dataRec, LxmcImport.pickName(dataRec, root));
      if (singlePart !== null) {
        playlists.push(singlePart);
      }
      return playlists;
    }
    // 单歌单：{ type: 'playList', name?, list: [...] }
    const single = LxmcImport.buildPlaylist(root, '洛雪歌单');
    if (single !== null) {
      playlists.push(single);
    }
    return playlists;
  }

  /** 歌单名：优先 data.name，其次根节点 name，最后「导入歌单」 */
  private static pickName(rec: JsonRecord, root: JsonRecord): string {
    const inner = JsonUtil.recStr(rec, 'name').trim();
    if (inner.length > 0) {
      return inner;
    }
    const outer = JsonUtil.recStr(root, 'name').trim();
    return outer.length > 0 ? outer : '导入歌单';
  }

  /** 单个歌单对象 → LxPlaylist（无歌曲返回 null） */
  private static buildPlaylist(rec: JsonRecord, fallbackName: string): LxPlaylist | null {
    const songsArr = JsonUtil.objToRecordArray(rec['list']);
    if (songsArr === null || songsArr.length === 0) {
      return null;
    }
    const pl = new LxPlaylist();
    const name = JsonUtil.recStr(rec, 'name').trim();
    pl.name = name.length > 0 ? name : fallbackName;
    const usedIds: Set<string> = new Set<string>();
    for (let i = 0; i < songsArr.length; ++i) {
      const meta = LxmcImport.readSong(songsArr[i]);
      if (meta === null) {
        continue;
      }
      let id = 'lx_' + meta.source + '_' + meta.songId;
      if (meta.songId.length === 0) {
        id = 'lx_' + meta.source + '_' + i.toString();
      }
      id = LxmcImport.safeId(id);
      let uniqueId = id;
      let seq = 2;
      while (usedIds.has(uniqueId)) {
        uniqueId = id + '#' + seq.toString();
        seq++;
      }
      usedIds.add(uniqueId);

      const item = new MusicItem();
      item.id = uniqueId;
      item.platform = LX_IMPORT_PLATFORM;
      item.title = meta.name;
      item.artist = meta.singer;
      item.album = meta.albumName;
      item.artwork = meta.picUrl;
      item.duration = meta.duration;
      const extras: JsonRecord = {};
      extras['lx_source'] = meta.source;
      extras['lx_song_id'] = meta.songId;
      if (meta.hash.length > 0) {
        extras['lx_hash'] = meta.hash;
      }
      if (meta.picUrl.length > 0) {
        extras['lx_pic'] = meta.picUrl;
      }
      item.extras = extras;
      pl.items.push(item);
      pl.metas.push(meta);
    }
    return pl.items.length > 0 ? pl : null;
  }

  /** 曲目 id 只保留安全字符（本地文件来源的 id 是 content:// 或绝对路径，带 / 和 :） */
  private static safeId(id: string): string {
    let out = '';
    for (let i = 0; i < id.length; ++i) {
      const ch = id.charAt(i);
      const isDigit = ch >= '0' && ch <= '9';
      const isLower = ch >= 'a' && ch <= 'z';
      const isUpper = ch >= 'A' && ch <= 'Z';
      if (isDigit || isLower || isUpper || ch === '_' || ch === '-' || ch === '.') {
        out += ch;
      } else {
        out += '_';
      }
    }
    if (out.length > 120) {
      out = out.substring(0, 120);
    }
    return out;
  }

  /** 单曲对象 → LxSongMeta */
  private static readSong(rec: JsonRecord): LxSongMeta | null {
    const name = JsonUtil.recStr(rec, 'name').trim();
    if (name.length === 0) {
      return null;
    }
    const metaRec = JsonUtil.recRecord(rec, 'meta');
    const m = new LxSongMeta();
    m.name = name;
    m.singer = JsonUtil.recStr(rec, 'singer');
    m.source = JsonUtil.recStr(rec, 'source');
    m.duration = LxmcImport.parseInterval(JsonUtil.recStr(rec, 'interval'));
    if (metaRec !== null) {
      m.albumName = JsonUtil.recStr(metaRec, 'albumName');
      m.picUrl = JsonUtil.recStr(metaRec, 'picUrl');
      m.songId = JsonUtil.recStr(metaRec, 'songId');
      m.hash = JsonUtil.recStr(metaRec, 'hash');
      if (m.hash.length === 0) {
        m.hash = LxmcImport.firstQualityHash(metaRec);
      }
    }
    if (m.songId.length === 0) {
      m.songId = JsonUtil.recStr(rec, 'id');
    }
    if (m.source.length === 0) {
      m.source = 'unknown';
    }
    return m;
  }

  /** 酷狗旧格式把 hash 放在 qualitys[0] 里 */
  private static firstQualityHash(metaRec: JsonRecord): string {
    const qualities = JsonUtil.objToRecordArray(metaRec['qualitys']);
    if (qualities === null) {
      return '';
    }
    for (const q of qualities) {
      const hash = JsonUtil.recStr(q, 'hash');
      if (hash.length > 0) {
        return hash;
      }
    }
    return '';
  }

  /** '04:14' → 254 秒 */
  private static parseInterval(time: string): number {
    const t = time.trim();
    const colon = t.indexOf(':');
    if (colon < 0) {
      return 0;
    }
    const mm = parseInt(t.substring(0, colon), 10);
    const ss = parseInt(t.substring(colon + 1), 10);
    if (isNaN(mm) || isNaN(ss)) {
      return 0;
    }
    return mm * 60 + ss;
  }

  // ───────────────────────── 入库 + 自动匹配 ─────────────────────────

  /**
   * 导入并自动匹配音源（后台任务：进度写 lxImportState，不阻塞界面，
   * 用户可随时切走做别的事；点「停止」只结束匹配，已导入的歌单保留）
   */
  static async run(uri: string): Promise<LxImportResult> {
    LxmcImport.cancelled = false;
    LxmcImport.pluginFails.clear();
    LxmcImport.lastPublish = 0;
    lxImportState.reset();
    const parsed = await LxmcImport.parseUri(uri);
    if (!parsed.ok) {
      const f = new LxImportResult();
      f.message = parsed.message;
      return f;
    }

    // 1. 建歌单（保持原顺序）—— 这一步很快，完成后曲目已全部可见可播
    const sheetIds: Array<string> = [];
    const result = new LxImportResult();
    for (const pl of parsed.playlists) {
      const title = LxmcImport.uniqueSheetTitle(pl.name);
      const sheetId = await musicSheet.addSheet(title);
      musicSheet.replaceMusicList(sheetId, pl.items);
      sheetIds.push(sheetId);
      result.sheetNames.push(title);
    }
    result.songCount = parsed.songCount;
    result.ok = true;

    // 2. 转后台匹配（跨歌单共享匹配缓存，同曲不重复搜索）
    lxImportState.visible = true;
    lxImportState.running = true;
    lxImportState.title = '正在后台匹配音源';
    lxImportState.text = '已导入 ' + result.sheetNames.length.toString() + ' 个歌单，可继续使用其他功能';
    lxImportState.total = parsed.songCount;
    lxImportState.sheetCount = result.sheetNames.length;

    const progress = new LxImportProgress();
    progress.total = parsed.songCount;
    const cache: Map<string, MusicItem | null> = new Map<string, MusicItem | null>();
    for (let i = 0; i < parsed.playlists.length; ++i) {
      progress.sheetName = result.sheetNames[i];
      await LxmcImport.matchPlaylist(sheetIds[i], parsed.playlists[i], progress, cache);
      if (LxmcImport.cancelled) {
        break;
      }
    }
    progress.finished = true;
    progress.cancelled = LxmcImport.cancelled;
    LxmcImport.publish(progress, true);
    lxImportState.running = false;
    result.matched = progress.matched;
    result.failed = progress.failed;
    // 结束后进度条再停留一会儿，让用户看到结果
    setTimeout((): void => {
      if (!lxImportState.running) {
        lxImportState.visible = false;
      }
    }, 2200);
    return result;
  }

  /** 进度写入全局状态（节流，避免高频重绘） */
  private static publish(p: LxImportProgress, force: boolean = false): void {
    const now = Date.now();
    if (!force && now - LxmcImport.lastPublish < LxmcImport.PUBLISH_INTERVAL_MS) {
      return;
    }
    LxmcImport.lastPublish = now;
    lxImportState.done = p.done;
    lxImportState.total = p.total;
    lxImportState.matched = p.matched;
    lxImportState.failed = p.failed;
    if (p.finished) {
      lxImportState.title = p.cancelled ? '已停止匹配' : '音源匹配完成';
      lxImportState.text = '已匹配 ' + p.matched.toString() + ' 首，无法播放 ' + p.failed.toString() +
        ' 首（播放时会再自动尝试换源）';
      return;
    }
    lxImportState.title = '正在后台匹配音源';
    lxImportState.text = '《' + p.sheetName + '》 ' + p.done.toString() + '/' + p.total.toString() +
      '　已匹配 ' + p.matched.toString() + ' 首';
  }

  /** 同名歌单自动加序号，避免与已有歌单混在一起 */
  private static uniqueSheetTitle(title: string): string {
    const exists: Set<string> = new Set<string>();
    for (const s of musicSheet.sheets) {
      exists.add(s.title);
    }
    if (!exists.has(title)) {
      return title;
    }
    let seq = 2;
    while (exists.has(title + ' ' + seq.toString())) {
      seq++;
    }
    return title + ' ' + seq.toString();
  }

  /** 匹配单个歌单：逐批并发搜索，命中即回写 */
  private static async matchPlaylist(sheetId: string, pl: LxPlaylist, progress: LxImportProgress,
    cache: Map<string, MusicItem | null>): Promise<void> {
    const list = pl.items;
    let sinceFlush = 0;
    let index = 0;
    while (index < list.length && !LxmcImport.cancelled) {
      const batch: Array<Promise<void>> = [];
      for (let k = 0; k < LxmcImport.MATCH_CONCURRENCY && index + k < list.length; ++k) {
        batch.push(LxmcImport.matchOne(list, index + k, cache, progress));
      }
      await Promise.all(batch);
      index += LxmcImport.MATCH_CONCURRENCY;
      sinceFlush += LxmcImport.MATCH_CONCURRENCY;
      if (sinceFlush >= LxmcImport.FLUSH_EVERY) {
        sinceFlush = 0;
        musicSheet.replaceMusicList(sheetId, list);
      }
      LxmcImport.publish(progress);
    }
    musicSheet.replaceMusicList(sheetId, list);
    LxmcImport.publish(progress, true);
  }

  /** 匹配单首：命中则原地替换为真实音源条目，未命中保留占位平台 */
  private static async matchOne(list: Array<MusicItem>, index: number,
    cache: Map<string, MusicItem | null>, progress: LxImportProgress): Promise<void> {
    const item = list[index];
    if (LxmcImport.isLocalDummy(item)) {
      progress.failed++;
      progress.done++;
      return;
    }
    const key = LxmcImport.cacheKey(item.title, item.artist);
    let hit: MusicItem | null = null;
    if (cache.has(key)) {
      const cached: MusicItem | null | undefined = cache.get(key);
      hit = cached === undefined ? null : cached;
    } else {
      hit = await LxmcImport.searchBest(item, false);
      cache.set(key, hit);
    }
    if (hit !== null) {
      const matched = hit.clone();
      if (matched.artwork.length === 0) {
        matched.artwork = item.artwork;
      }
      if (matched.duration <= 0) {
        matched.duration = item.duration;
      }
      matched.timeStamp = item.timeStamp;
      matched.sortIndex = item.sortIndex;
      list[index] = matched;
      progress.matched++;
    } else {
      progress.failed++;
    }
    progress.done++;
  }

  private static cacheKey(title: string, artist: string): string {
    return LxmcImport.norm(title) + '|' + LxmcImport.norm(artist);
  }

  // ───────────────────────── 搜索匹配 ─────────────────────────

  /**
   * 在所有已启用音源中搜索并取最优匹配（无合适结果返回 null）
   *
   * 提速要点：**不再等所有音源都返回**。原来用 Promise.all 收集全部分组再打分，
   * 一首歌的耗时被最慢的音源决定（经常是某个挂掉的源拖满超时）；
   * 现在各音源并发发出，谁先给出「歌名 + 歌手都合格」的候选就用谁，其余结果丢弃。
   *
   * @param parallelKeywords 播放期实时匹配用：两个关键词（歌名+歌手 / 歌名）并发，
   *                         导入期用串行，命中即止更省流量
   */
  private static async searchBest(item: MusicItem, parallelKeywords: boolean,
    excludePlatform: string = ''): Promise<MusicItem | null> {
    const keywords = LxmcImport.keywordList(item);
    if (keywords.length === 0) {
      return null;
    }
    const alive: Array<Plugin> = LxmcImport.sortedAlivePlugins();
    if (alive.length === 0) {
      return null;
    }
    if (!parallelKeywords) {
      for (const kw of keywords) {
        const hit = await LxmcImport.raceSearch(item, alive, kw, excludePlatform);
        if (hit !== null) {
          return hit;
        }
      }
      return null;
    }
    const tasks: Array<Promise<MusicItem | null>> = [];
    for (const kw of keywords) {
      tasks.push(LxmcImport.raceSearch(item, alive, kw, excludePlatform));
    }
    return await LxmcImport.firstHit(tasks);
  }

  /** 多个搜索任务并发，谁先返回可用候选就用谁；全部落空才返回 null */
  private static async firstHit(tasks: Array<Promise<MusicItem | null>>): Promise<MusicItem | null> {
    return await new Promise<MusicItem | null>((resolve: (v: MusicItem | null) => void) => {
      let pending = tasks.length;
      let done = false;
      for (const task of tasks) {
        task.then((v: MusicItem | null): void => {
          pending--;
          if (v !== null && !done) {
            done = true;
            resolve(v);
            return;
          }
          if (pending <= 0 && !done) {
            done = true;
            resolve(null);
          }
        }).catch((_e: Object): void => {
          pending--;
          if (pending <= 0 && !done) {
            done = true;
            resolve(null);
          }
        });
      }
    });
  }

  /** 搜索关键词序列：「歌名 + 首歌手」优先，「歌名」兜底（部分音源对长关键词不友好） */
  private static keywordList(item: MusicItem): Array<string> {
    const out: Array<string> = [];
    const title = LxmcImport.cleanTitle(item.title);
    if (title.length === 0) {
      return out;
    }
    if (item.artist.length > 0) {
      out.push(title + ' ' + LxmcImport.firstArtist(item.artist));
    }
    out.push(title);
    return out;
  }

  /** 去掉标题里的装饰性引号（本地文件来源的歌名常带 “ ” 之类），避免影响搜索命中 */
  private static cleanTitle(title: string): string {
    let out = '';
    const drop = '“”‘’「」『』';
    for (let i = 0; i < title.length; ++i) {
      const ch = title.charAt(i);
      if (drop.indexOf(ch) >= 0) {
        continue;
      }
      out += ch;
    }
    return out.trim();
  }

  /**
   * 本地文件来源、且歌名只是纯数字（如 2023092102.mp3）的条目：
   * 线上音源不可能搜到，直接判为无法播放，省掉每首最多十几秒的空搜。
   */
  private static isLocalDummy(item: MusicItem): boolean {
    if (JsonUtil.recStr(item.extras, 'lx_source') !== 'local') {
      return false;
    }
    const title = LxmcImport.cleanTitle(item.title);
    if (title.length === 0) {
      return true;
    }
    for (let i = 0; i < title.length; ++i) {
      const ch = title.charAt(i);
      if (ch < '0' || ch > '9') {
        return false;
      }
    }
    return true;
  }

  /** 音源熔断：本音源是否已连续失败到该跳过 */
  private static isPluginBroken(plugin: Plugin): boolean {
    const n: number | undefined = LxmcImport.pluginFails.get(plugin.name);
    return n !== undefined && n >= LxmcImport.BREAKER_LIMIT;
  }

  /**
   * 可用音源排序：去掉本次会话熔断的，冷却中的音源在存在健康音源时跳过，
   * 其余按健康度惩罚值升序（健康好的排前，搜索竞速时优先命中）。
   */
  private static sortedAlivePlugins(): Array<Plugin> {
    const plugins: Array<Plugin> = pluginManager.getSearchablePlugins(SupportMediaType.Music);
    const healthy: Array<Plugin> = [];
    const cooling: Array<Plugin> = [];
    for (const p of plugins) {
      if (LxmcImport.isPluginBroken(p)) {
        continue;
      }
      if (SourceHealthStore.isCooling(p.name)) {
        cooling.push(p);
      } else {
        healthy.push(p);
      }
    }
    const out: Array<Plugin> = healthy.length > 0 ? healthy : cooling;
    out.sort((a: Plugin, b: Plugin): number => {
      return SourceHealthStore.penalty(a.name) - SourceHealthStore.penalty(b.name);
    });
    return out;
  }

  /** 记录音源健康度：成功清零，超时/异常累加（连续失败到阈值本次导入不再请求它） */
  private static notePlugin(plugin: Plugin, failed: boolean): void {
    if (!failed) {
      LxmcImport.pluginFails.delete(plugin.name);
      return;
    }
    const n: number | undefined = LxmcImport.pluginFails.get(plugin.name);
    LxmcImport.pluginFails.set(plugin.name, (n === undefined ? 0 : n) + 1);
  }

  /**
   * 单关键词并发搜索：各音源同时发出，第一个合格候选立刻返回（不等最慢的音源）
   * @returns 命中的候选条目；全部不合格或超时返回 null
   */
  private static async raceSearch(item: MusicItem, plugins: Array<Plugin>, keyword: string,
    excludePlatform: string): Promise<MusicItem | null> {
    return await new Promise<MusicItem | null>((resolve: (v: MusicItem | null) => void) => {
      let pending = plugins.length;
      let settled = false;
      const settle = (): void => {
        pending--;
        if (pending <= 0 && !settled) {
          settled = true;
          resolve(null);
        }
      };
      for (const plugin of plugins) {
        LxmcImport.searchPluginTimed(plugin, keyword).then((group: Array<MusicItem> | null): void => {
          if (group === null) {
            LxmcImport.notePlugin(plugin, true);
            settle();
            return;
          }
          LxmcImport.notePlugin(plugin, false);
          for (const cand of group) {
            if (settled) {
              return;
            }
            if (excludePlatform.length > 0 && cand.platform === excludePlatform) {
              continue;
            }
            if (LxmcImport.scoreOf(item, cand) < 0) {
              continue;
            }
            // 已有首个合格候选：立即收工（其余音源结果不再等待）
            settled = true;
            resolve(cand);
            return;
          }
          settle();
        }).catch((_e: Object): void => {
          LxmcImport.notePlugin(plugin, true);
          settle();
        });
      }
    });
  }

  /** 单音源搜索（带超时）；超时/异常返回 null，空结果返回空数组 */
  private static async searchPluginTimed(plugin: Plugin, keyword: string): Promise<Array<MusicItem> | null> {
    const task: Promise<Array<MusicItem> | null> = plugin.methods.search(keyword, 1, SupportMediaType.Music)
      .then((r: SearchResult): Array<MusicItem> | null => r.musicData.slice(0, 5))
      .catch((_e: Object): Array<MusicItem> | null => null);
    const timeout: Promise<Array<MusicItem> | null> =
      new Promise<Array<MusicItem> | null>((resolve: (v: Array<MusicItem> | null) => void) => {
        setTimeout((): void => resolve(null), LxmcImport.SEARCH_TIMEOUT_MS);
      });
    const racers: Array<Promise<Array<MusicItem> | null>> = [task, timeout];
    return await Promise.race(racers);
  }

  /**
   * 候选打分：-1 表示不可用；越小越好
   * 歌名必须近似一致；双方都有歌手时要求至少一个歌手名近似一致
   */
  private static scoreOf(target: MusicItem, cand: MusicItem): number {
    const t1 = LxmcImport.norm(target.title);
    const t2 = LxmcImport.norm(cand.title);
    if (t1.length === 0 || t2.length === 0) {
      return -1;
    }
    const titleDist = MinDistance.compute(t1, t2);
    if (t1 !== t2 && titleDist > (t1.length <= 4 ? 1 : 2)) {
      return -1;
    }
    const a1 = LxmcImport.norm(target.artist);
    const a2 = LxmcImport.norm(cand.artist);
    if (a1.length > 0 && a2.length > 0) {
      if (!LxmcImport.artistMatches(target.artist, cand.artist)) {
        return -1;
      }
    }
    // 时长相差过大视为不同版本（Live/翻唱/伴奏），避免重匹配写错歌
    if (target.duration > 0 && cand.duration > 0) {
      const durDiff: number = Math.abs(target.duration - cand.duration);
      if (durDiff > 8) {
        return -1;
      }
    }
    return titleDist * 2 + (a1 === a2 ? 0 : 1);
  }

  /** 歌手串是否匹配（多歌手按分隔符拆开，任一组近似一致即算命中） */
  private static artistMatches(artist1: string, artist2: string): boolean {
    const list1 = LxmcImport.splitArtists(artist1);
    const list2 = LxmcImport.splitArtists(artist2);
    for (const a of list1) {
      const na = LxmcImport.norm(a);
      if (na.length === 0) {
        continue;
      }
      for (const b of list2) {
        const nb = LxmcImport.norm(b);
        if (nb.length === 0) {
          continue;
        }
        if (na === nb || na.indexOf(nb) >= 0 || nb.indexOf(na) >= 0) {
          return true;
        }
        if (MinDistance.compute(na, nb) <= 1) {
          return true;
        }
      }
    }
    return false;
  }

  /** 拆分多歌手串 */
  private static splitArtists(artist: string): Array<string> {
    const out: Array<string> = [];
    const seps = ['、', '/', '&', ';', '；', ',', '，', '|'];
    let buf = '';
    for (let i = 0; i < artist.length; ++i) {
      const ch = artist.charAt(i);
      if (seps.indexOf(ch) >= 0) {
        if (buf.trim().length > 0) {
          out.push(buf.trim());
        }
        buf = '';
        continue;
      }
      buf += ch;
    }
    if (buf.trim().length > 0) {
      out.push(buf.trim());
    }
    return out;
  }

  private static firstArtist(artist: string): string {
    const parts = LxmcImport.splitArtists(artist);
    return parts.length > 0 ? parts[0] : artist;
  }

  /** 归一化：小写 + 去掉空白与常见标点，便于比较 */
  private static norm(text: string): string {
    let out = '';
    const lower = text.toLowerCase();
    for (let i = 0; i < lower.length; ++i) {
      const ch = lower.charAt(i);
      if (ch === ' ' || ch === '\t' || ch === '\n' || ch === '　') {
        continue;
      }
      if ('()（）[]【】{}<>《》「」『』“”‘’·.,;:!?\'"~-—&/\\|'.indexOf(ch) >= 0) {
        continue;
      }
      out += ch;
    }
    return out;
  }
}
