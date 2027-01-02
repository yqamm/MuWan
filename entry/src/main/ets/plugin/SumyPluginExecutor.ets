// SumyPluginExecutor.ets — 融合版插件执行器路由器（蓝图 3.0 / 方案丁）
//
// 唯一的协议翻译点。MFOH 的 PluginManager 只认 IPluginExecutor 这两个方法，
// 本路由器按插件形态把请求分派到正确的内核：
//
//   ┌─ MusicFree 格式 ────→ MFOH WebPluginExecutor（plugin_host.html）── 零翻译直通
//   │                        保住 MFOH 的用户变量 / cacheControl / hints 等特性
//   ├─ LX v1（module.exports）─→ Sumy JsPluginEngine（js_engine.html）
//   │                        该沙箱自带 MusicFree 适配器（js_engine.html L1325）
//   ├─ LX v3（globalThis.lx）──→ Sumy JsPluginEngine（js_engine.html，内含 lx v3 事件兼容层）
//   │                        QuickJS 版的 SHIM_* 目前是占位符，v3 无法执行，统一走 WebView 引擎
//   └─ 自建 API（json 配置）──→ 走 SourceManager 注册表（后续阶段接入）
//
// 判定依据（复用 js_engine.html L1328 已验证的启发式）：
//   MusicFree 独有字段 primaryKey / supportedSearchType / srcUrl，且无 LX 原生取链方法
//   getMusicUrl / getMusicInfo。

import { IPluginExecutor, PluginInstanceInfo } from './PluginTypes';
import { WebPluginExecutor } from './WebPluginExecutor';
import { SupportMediaType } from '../common/model/SheetTypes';
import { JsPluginEngine } from '../utils/JsPluginEngine';
import type { SongInfo } from '../model/MusicModel';
import type { SourceConfig } from '../utils/SourceManager';

/** 音源内核类型 */
export type SourceKind = 'mf' | 'v1' | 'v3';

/** MusicItem.extras 中携带原始 SongInfo 的键；经 toPluginRecord 平铺到顶层，可无损往返 */
const SUMY_RAW_KEY = 'sumy_raw';

// MusicFree 协议返回值形状（显式声明，满足 arkts-no-untyped-obj-literals）
interface MfSearchResult {
  data: Object[];
  isEnd: boolean;
}
interface MfMediaSource {
  url: string;
  headers: Record<string, string>;
}
interface MfLyricResult {
  rawLrc: string;
  translation: string;
}

interface SourceState {
  kind: SourceKind;
  funcCode: string;
  config: SourceConfig;
}

export class SumyPluginExecutor implements IPluginExecutor {
  private static inst: SumyPluginExecutor | null = null;

  static getInstance(): SumyPluginExecutor {
    if (SumyPluginExecutor.inst === null) {
      SumyPluginExecutor.inst = new SumyPluginExecutor();
    }
    return SumyPluginExecutor.inst;
  }

  /** pluginKey → 内核状态 */
  private states: Map<string, SourceState> = new Map<string, SourceState>();

  private constructor() {}

  // ───────────────────── IPluginExecutor ─────────────────────

  async mount(pluginKey: string, funcCode: string, appVersion: string): Promise<PluginInstanceInfo> {
    const kind: SourceKind = SumyPluginExecutor.detectKind(funcCode);
    console.info(`[SumyPluginExecutor] mount key=${pluginKey} kind=${kind} len=${funcCode.length}`);

    if (kind === 'mf') {
      // MusicFree：直接委托 MFOH 沙箱，零翻译
      const info: PluginInstanceInfo = await WebPluginExecutor.getInstance().mount(
        pluginKey, funcCode, appVersion);
      console.info(`[SumyPluginExecutor] mounted mf platform=${info.platform} methods=${info.supportedMethods.join(',')}`);
      // 仍登记一份状态，callMethod 时据此直通
      this.states.set(pluginKey, {
        kind: 'mf',
        funcCode: funcCode,
        config: SumyPluginExecutor.buildConfig(pluginKey, funcCode, 'mf'),
      });
      return info;
    }

    // LX v1/v3：插件名必须取自脚本自身的 @name / platform 字段，
    // 不能把 pluginKey（实为脚本内容 hash）当成音源平台名——否则歌单里记录的
    // 音源名（如“元力MG”）与 pluginManager 中注册的 hash 对不上，播放时取不到插件。
    const config: SourceConfig = SumyPluginExecutor.buildConfig(pluginKey, funcCode, kind);
    console.info(`[SumyPluginExecutor] mounted lx platform=${config.name} kind=${kind} version=${config.jsVersion ?? ''}`);
    this.states.set(pluginKey, { kind: kind, funcCode: funcCode, config: config });

    const info: PluginInstanceInfo = new PluginInstanceInfo();
    info.platform = config.name;
    const jsVer: string | undefined = config.jsVersion;
    info.version = jsVer !== undefined && jsVer.length > 0 ? jsVer : '1.0.0';
    info.appVersion = appVersion;
    info.cacheControl = 'no-cache';
    info.supportedSearchType = [SupportMediaType.Music];
    info.supportedMethods = ['search', 'getMediaSource', 'getLyric'];
    return info;
  }

  async callMethod(pluginKey: string, method: string, argsJson: string,
    timeoutMs?: number): Promise<string> {
    const state: SourceState | undefined = this.states.get(pluginKey);
    if (state === undefined) {
      throw new Error('插件未挂载: ' + pluginKey);
    }

    if (state.kind === 'mf') {
      // MusicFree：零翻译直通 MFOH 沙箱
      return await WebPluginExecutor.getInstance().callMethod(pluginKey, method, argsJson, timeoutMs);
    }

    // LX v1/v3：翻译 MusicFree 协议 → Sumy 引擎调用 → 回吐 MusicFree 协议
    return await this.callLx(state, method, argsJson);
  }

  // ───────────────────── 类型判定 ─────────────────────

  /**
   * 判定插件形态。顺序很关键：
   *   v3 必须先判（现代 LX 插件无 module.exports，用 globalThis.lx / EVENT_NAMES）；
   *   再用 js_engine.html 已验证的启发式区分 MusicFree 与原生 LX v1。
   */
  static detectKind(funcCode: string): SourceKind {
    if (funcCode.length === 0) {
      return 'mf';
    }
    // LX 原生取链方法（v1 插件如 xiaogou.js 有；MusicFree 没有，MusicFree 用 getMediaSource）
    // 放在 v3 判定之前：带 module.exports 且导出 getMusicUrl 的插件即使引用了 lx.request 也是 v1
    const hasLxGetMethod: boolean = /(?:getMusicUrl|getMusicInfo)\s*[:=(]/.test(funcCode);
    if (hasLxGetMethod) {
      return 'v1';
    }
    // v3：LX 现代事件驱动格式
    if (/globalThis\s*\.\s*lx/.test(funcCode)) {
      return 'v3';
    }
    if (/\bEVENT_NAMES\b/.test(funcCode)) {
      return 'v3';
    }
    if (/\blx\s*\.\s*(request|send|on)\b/.test(funcCode)) {
      return 'v3';
    }
    // MusicFree 独有字段（js_engine.html 的 isMusicFree 判定）
    const hasMfMarker: boolean = /(?:primaryKey|supportedSearchType|srcUrl|hints)\s*:/.test(funcCode);
    if (hasMfMarker) {
      return 'mf';
    }
    // 兜底：有 module.exports 且无任何 v3 特征 → 交 MFOH 沙箱尝试
    //（MFOH 沙箱挂载失败会抛错，调用方据此可改走 LX 路径）
    return 'mf';
  }

  private static buildConfig(pluginKey: string, funcCode: string, kind: SourceKind): SourceConfig {
    const name: string = kind === 'mf'
      ? pluginKey
      : SumyPluginExecutor.detectPlatformName(funcCode, kind, pluginKey);
    const config: SourceConfig = {
      name: name,
      type: 'lx_plugin',
      jsSource: funcCode,
      jsPlatform: name,
      jsVersion: SumyPluginExecutor.detectPluginVersion(funcCode),
      jsMode: kind,
    };
    return config;
  }

  /** 从 LX 脚本元信息提取音源平台名：v3 用 @name，v1 用 platform 字段；找不到才回退 hash */
  private static detectPlatformName(funcCode: string, kind: SourceKind, fallback: string): string {
    if (kind === 'v3') {
      const nm = funcCode.match(/@name\s+([^\r\n]+)/);
      if (nm !== null) {
        let name: string = nm[1].trim();
        const bi: number = name.search(/[\[（(]/);
        if (bi > 0) {
          name = name.substring(0, bi).trim();
        }
        if (name.length > 0) {
          return name;
        }
      }
    }
    const pm = funcCode.match(/\bplatform\s*:\s*['"]([^'"]+)['"]/);
    if (pm !== null && pm[1].trim().length > 0) {
      return pm[1].trim();
    }
    return fallback;
  }

  private static detectPluginVersion(funcCode: string): string {
    const vm = funcCode.match(/@version\s+([^\r\n]+)/);
    if (vm !== null) {
      return vm[1].trim();
    }
    const v2 = funcCode.match(/\bversion\s*:\s*['"](\d[^'"]*)['"]/);
    return v2 !== null ? v2[1] : '';
  }

  // ───────────────────── LX 引擎调用 + 协议翻译 ─────────────────────

  private async callLx(state: SourceState, method: string, argsJson: string): Promise<string> {
    let args: Object[] = [];
    try {
      const parsed: Object = JSON.parse(argsJson);
      if (parsed instanceof Array) {
        args = parsed as Object[];
      }
    } catch (e) {
      throw new Error('参数解析失败: ' + (e instanceof Error ? e.message : String(e)));
    }

    switch (method) {
      case 'search':
        return await this.lxSearch(state, args);
      case 'getMediaSource':
        return await this.lxGetMediaSource(state, args);
      case 'getLyric':
        return await this.lxGetLyric(state, args);
      default:
        // 其余方法（歌单/排行榜/评论等）LX 引擎暂不支持，返回空结果
        console.info(`[SumyPluginExecutor] LX 不支持的方法: ${method}（返回空）`);
        return '{}';
    }
  }

  /** search(query, page, type) → SongInfo[] → MusicFree 的 {data, isEnd} */
  private async lxSearch(state: SourceState, args: Object[]): Promise<string> {
    const keyword: string = args.length > 0 ? String(args[0]) : '';
    if (keyword.length === 0) {
      const empty: MfSearchResult = { data: [], isEnd: true };
      return JSON.stringify(empty);
    }
    const songs: SongInfo[] = await JsPluginEngine.search(state.config, keyword);
    if (songs.length === 0) {
      const err: string = JsPluginEngine.lastError;
      if (err.length > 0) {
        throw new Error(err);
      }
      const empty: MfSearchResult = { data: [], isEnd: true };
      return JSON.stringify(empty);
    }
    const data: Object[] = [];
    for (let i = 0; i < songs.length; i++) {
      data.push(SumyPluginExecutor.songToRecord(songs[i], state.config.name));
    }
    const result: MfSearchResult = { data: data, isEnd: true };
    return JSON.stringify(result);
  }

  /** getMediaSource(musicItem, quality) → 播放 URL → MusicFree 的 {url, headers} */
  private async lxGetMediaSource(state: SourceState, args: Object[]): Promise<string> {
    if (args.length === 0) {
      throw new Error('getMediaSource 缺少 musicItem 参数');
    }
    const song: SongInfo = SumyPluginExecutor.recordToSong(args[0], state.config.name);
    const url: string = await JsPluginEngine.getPlayUrl(state.config, song);
    if (url.length === 0) {
      const err: string = JsPluginEngine.lastError;
      throw new Error(err.length > 0 ? err : '取链失败');
    }
    const emptyHeaders: Record<string, string> = {};
    const ms: MfMediaSource = { url: url, headers: emptyHeaders };
    return JSON.stringify(ms);
  }

  /** getLyric(musicItem) → 歌词文本 → MusicFree 的 {rawLrc} */
  private async lxGetLyric(state: SourceState, args: Object[]): Promise<string> {
    if (args.length === 0) {
      const empty: MfLyricResult = { rawLrc: '', translation: '' };
      return JSON.stringify(empty);
    }
    const song: SongInfo = SumyPluginExecutor.recordToSong(args[0], state.config.name);
    const lrc: string = await JsPluginEngine.getLyric(state.config, song);
    const lr: MfLyricResult = { rawLrc: lrc, translation: '' };
    return JSON.stringify(lr);
  }

  // ───────────────────── 数据模型翻译（蓝图 3.5） ─────────────────────

  /** SongInfo → MusicFree 搜索条目 Record；原始条目经 sumy_raw 无损携带 */
  private static songToRecord(song: SongInfo, platform: string): Record<string, Object> {
    const rec: Record<string, Object> = {
      'id': song.songId,
      'platform': platform,
      'title': song.songName,
      'artist': song.artist,
      'album': song.album,
      'artwork': song.coverUrl,
      'duration': SumyPluginExecutor.parseDurationSec(song),
    };
    if (song.playUrl.length > 0) {
      rec['url'] = song.playUrl;
    }
    // 关键：整包携带 SongInfo。其 rawData 字段含 LX 原始搜索条目，
    // 而 getPlayUrl 的 buildSongInfoJson（JsPluginEngine L784）在 rawData 存在时
    // 直接把 rawData 回传给插件取链——所以必须保证 rawData 无损往返。
    // MusicItem 序列化时 sumy_raw 平铺到顶层（字符串值），回传时再取出。
    rec[SUMY_RAW_KEY] = JSON.stringify(song);
    return rec;
  }

  /** MusicFree musicItem Record → SongInfo；优先从 sumy_raw 恢复完整原始条目 */
  private static recordToSong(arg: Object, platform: string): SongInfo {
    const rec: Record<string, Object> = arg as Record<string, Object>;
    // 优先从 sumy_raw 恢复（含 LX 取链所需的 hash/mid/albumId 等）
    const rawCarrier: Object | undefined = rec[SUMY_RAW_KEY];
    if (rawCarrier !== undefined && typeof rawCarrier === 'string' && (rawCarrier as string).length > 0) {
      try {
        const restored: SongInfo = JSON.parse(rawCarrier as string) as SongInfo;
        if (restored.songId.length > 0) {
          // 以 MusicItem 侧的最新字段覆盖可变字段（标题/封面可能被用户编辑）
          if (rec['title'] !== undefined) {
            restored.songName = String(rec['title']);
          }
          if (rec['artwork'] !== undefined) {
            restored.coverUrl = String(rec['artwork']);
          }
          return restored;
        }
      } catch (_e) {
        // 降级到字段重建
      }
    }
    // 降级：从 MusicItem 字段重建
    const song: SongInfo = {
      songId: rec['id'] !== undefined ? String(rec['id']) : '',
      songName: rec['title'] !== undefined ? String(rec['title']) : '',
      artist: rec['artist'] !== undefined ? String(rec['artist']) : '',
      album: rec['album'] !== undefined ? String(rec['album']) : '',
      coverUrl: rec['artwork'] !== undefined ? String(rec['artwork']) : '',
      source: platform,
      playUrl: rec['url'] !== undefined ? String(rec['url']) : '',
      rawData: JSON.stringify(rec),
    };
    return song;
  }

  /**
   * 从 quality（'128kbps/3:45'）解析时长（**秒**，与 MusicItem.duration 口径一致）；
   * 不用 RegExp.exec（其返回类型 ArkTS 不支持）
   */
  private static parseDurationSec(song: SongInfo): number {
    const quality: string | undefined = song.quality;
    if (quality === undefined || quality.length === 0) {
      return 0;
    }
    const slash: number = quality.lastIndexOf('/');
    const time: string = slash >= 0 ? quality.substring(slash + 1) : quality;
    const colon: number = time.indexOf(':');
    if (colon < 0) {
      return 0;
    }
    const mm: number = parseInt(time.substring(0, colon), 10);
    const ss: number = parseInt(time.substring(colon + 1), 10);
    if (isNaN(mm) || isNaN(ss)) {
      return 0;
    }
    return mm * 60 + ss;
  }
}
