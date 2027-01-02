import { MusicItem } from '../common/model/MediaTypes';
import { SearchResult, SupportMediaType, AlbumItem, ArtistItem, SheetItem } from '../common/model/SheetTypes';
import {
  ROUTE_SHEET_DETAIL, SheetDetailNavParams,
  ROUTE_ALBUM_DETAIL, ROUTE_ARTIST_DETAIL, MediaDetailNavParams
} from '../common/model/NavModels';
import { NavPathUtils } from '../utils/NavPathUtils';
import { ArtworkCache } from '../utils/ArtworkCache';
import { pluginManager } from '../plugin/PluginManager';
import { Plugin } from '../plugin/Plugin';
import { trackPlayer } from '../core/TrackPlayer';
import { musicSheet } from '../core/MusicSheet';
import { CommonNav, ScrollToTopYOffset, titleBarOf } from '../view/CommonNav';
import {
  SongActionPopupContent, SongActionSheets, SongActionOps, songActionPopupOptions, SongActionContext,
  SongActionMenuVariant
} from '../view/SongActionPopup';
import { BatchSheetPicker } from '../view/BatchSheetPicker';
import { sheetPreferType } from '../utils/BreakpointUtils';
import { MusicDataSource } from '../common/model/MusicDataSource';
import { AlbumDataSource } from '../common/model/AlbumDataSource';
import { ArtistDataSource } from '../common/model/ArtistDataSource';
import { SheetDataSource } from '../common/model/SheetDataSource';
import { appState } from '../entryability/AppState';
import { MediaUtils } from '../utils/MediaUtils';
import { CommonSearch, ListLoadingRow, ListEndRow, CommonBlur } from '../view/CommonCom';
import { MenuOptionEntry, OptionsMenuBuilder } from '../view/OptionsMenu';
import { showUiToast, formatDuration, formatArtistStats, thickImmersiveMaterial } from '../utils/UiUtils';
import { KVStore } from '../infra/KVStore';
import { JsonUtil } from '../utils/JsonUtil';
import { BottomBuilderShowType, HdsNavigationMenuItemOptions } from '@kit.UIDesignKit';

/** 搜索结果不足以铺满首屏时自动续拉的阈值 */
const AUTO_LOAD_MORE_THRESHOLD = 30;
/** 全部源模式单插件搜索超时（毫秒） */
const SEARCH_TIMEOUT_MS = 10000;
/** 筛选图标锚点 id（音源筛选菜单弹出定位用） */
const FILTER_ANCHOR_ID = 'search_filter_anchor';

/** 历史搜索词存储 */
const HISTORY_STORE = 'storage';
const HISTORY_KEY = 'searchHistory';
/** 历史搜索词最大保存数量 */
const MAX_HISTORY_SIZE = 20;

@ComponentV2
export struct SearchPage {
  /** 搜索结果分类标签（与 CATEGORY_TYPES 一一对应） */
  private static readonly CATEGORY_LABELS: Array<string> = ['单曲', '专辑', '歌手', '歌单'];
  private static readonly CATEGORY_TYPES: Array<SupportMediaType> = [
    SupportMediaType.Music, SupportMediaType.Album, SupportMediaType.Artist, SupportMediaType.Sheet
  ];

  scroller: Scroller = new Scroller();
  @Param bootReady: boolean = false;
  @Local keyword: string = '';
  @Local searchStatus: string = '';
  @Local searching: boolean = false;
  @Local loadingMore: boolean = false;
  @Local resultCount: number = 0;
  @Local pluginNames: Array<string> = [];
  @Local selectedPluginIndex: number = 0;
  // 音源筛选系统菜单开关（右上角 sx 图标）
  @Local showSourceMenu: boolean = false;
  /** 选中的插件名（空 = 全部）：按名称跨分类保持选中，避免分类切换后插件列表变化导致选源跳回「全部」 */
  private selectedPluginName: string = '';
  /** 单项操作悬浮弹窗（由被长按/点三点的结果行作为宿主弹出） */
  @Local showActionPopup: boolean = false;
  @Local actionItem: MusicItem = new MusicItem();
  /** 「了解歌曲相关」歌曲操作面板（单项） */
  @Local showActionInfo: boolean = false;
  @Local actionInfoItem: MusicItem = new MusicItem();
  /** 单项「复制到歌单」选择器 */
  @Local showActionPicker: boolean = false;
  /** 批量多选：已勾选的歌曲（键 = platform_id） */
  @Local batchSelected: Array<string> = [];
  /** 多选模式下长按已勾选行弹出的批量操作面板 */
  @Local showBatchSheet: boolean = false;
  /** 批量「添加到歌单」选择器 */
  @Local showBatchSheetPicker: boolean = false;
  /** 历史搜索词（最多 20 个，仅搜索前展示） */
  @Local searchHistory: Array<string> = [];
  /** 是否已执行过搜索（搜索后隐藏历史词、显示分类标签） */
  @Local hasSearched: boolean = false;
  /** 当前结果分类（下标对应 CATEGORY_LABELS / CATEGORY_TYPES） */
  @Local categoryIndex: number = 0;
  /** 搜索联想：实时搜到的歌曲候选（封面 + 歌名 + 歌手） */
  @Local suggestSongs: Array<MusicItem> = [];
  /** 联想面板是否展示（拿到候选才展示，避免空卡片闪一下） */
  @Local showSuggest: boolean = false;
  /** 联想候选上限 */
  private static readonly MAX_SUGGEST: number = 6;
  /** 联想输入防抖（毫秒）：输入停顿后才真正发请求 */
  private static readonly SUGGEST_DEBOUNCE_MS: number = 260;
  /** 联想单音源搜索超时（毫秒） */
  private static readonly SUGGEST_TIMEOUT_MS: number = 3000;
  /** 联想防抖定时器句柄（-1 表示无） */
  private suggestTimer: number = -1;
  /** 联想请求序号：输入变化 / 已提交搜索即递增，旧请求的结果直接丢弃 */
  private suggestSeq: number = 0;

  dataSource: MusicDataSource = new MusicDataSource();
  /** 非单曲分类的搜索结果懒加载数据源（单曲沿用 dataSource） */
  private albumSource: AlbumDataSource = new AlbumDataSource();
  private artistSource: ArtistDataSource = new ArtistDataSource();
  private sheetSource: SheetDataSource = new SheetDataSource();
  private searchPlugins: Array<Plugin> = [];
  private page: number = 1;
  private isEnd: boolean = false;
  /** 全部源模式：各插件已拉取的页码与结束标记（下标对应 searchPlugins） */
  private allPages: Array<number> = [];
  private allEnds: Array<boolean> = [];
  /** 全部源模式：当前轮尚未返回的插件数 */
  private pendingCount: number = 0;
  /** 搜索序号：点击标签时中断上一次搜索，旧异步回调按序号失配丢弃结果 */
  private searchSeq: number = 0;

  /** 中断在途搜索：使旧回调失效并复位进行中标记（不清理已展示结果，随后 doSearch 会整体重置） */
  private cancelInFlightSearch(): void {
    this.searchSeq++;
    this.searching = false;
    this.loadingMore = false;
    this.pendingCount = 0;
  }

  aboutToAppear(): void {
    this.refreshPlugins();
    this.loadSearchHistory();
    this.consumePendingSearch();
    pluginManager.onOrderUpdated((): void => {
      this.refreshPlugins();
    });
    pluginManager.onPluginEnabled((_name: string, _enabled: boolean): void => {
      this.refreshPlugins();
    });
  }

  @Monitor('bootReady')
  onBootReadyChange(): void {
    if (this.bootReady) {
      this.refreshPlugins();
      this.consumePendingSearch();
    }
  }

  /** 消费外部分享带入的搜索词（分享歌曲文本接收 → 跳转搜索页自动搜索） */
  private consumePendingSearch(): void {
    const kw = appState.pendingSearchKeyword.trim();
    if (kw.length === 0) {
      return;
    }
    appState.pendingSearchKeyword = '';
    this.keyword = kw;
    if (this.bootReady) {
      this.doSearch();
    }
  }

  /** 当前分类对应的搜索类型 */
  private currentType(): SupportMediaType {
    const t = SearchPage.CATEGORY_TYPES[this.categoryIndex];
    return t !== undefined ? t : SupportMediaType.Music;
  }

  /** 插件是否支持指定类型搜索（supportedSearchType 为空视为全类型支持，与 PluginManager 口径一致） */
  private static supportsType(p: Plugin, type: SupportMediaType): boolean {
    return p.instanceInfo === null || p.instanceInfo.supportedSearchType.length === 0 ||
      p.instanceInfo.supportedSearchType.indexOf(type) !== -1;
  }

  private refreshPlugins(): void {
    // 插件标签列表不按分类过滤（保持跨分类恒定），选中插件按名称跨分类保持；
    // 分类支持性在搜索时按插件各自判断，避免声明不全的插件在切分类后被挤出列表
    const prevName = this.selectedPluginName;
    const plugins = pluginManager.getSortedSearchablePlugins();
    this.searchPlugins = plugins;
    const names: Array<string> = ['全部'];
    for (const p of plugins) {
      names.push(p.name);
    }
    this.pluginNames = names;
    let index = 0;
    if (prevName.length > 0) {
      for (let i = 0; i < plugins.length; i++) {
        if (plugins[i].name === prevName) {
          index = i + 1;
          break;
        }
      }
    }
    if (index === 0) {
      this.selectedPluginName = '';
    }
    this.selectedPluginIndex = index;
  }

  private showToast(message: string): void {
    showUiToast(this.getUIContext(), message);
  }

  /** 当前选中插件（选源下标 0 为「全部」，返回 null） */
  private currentPlugin(): Plugin | null {
    if (this.selectedPluginIndex <= 0) {
      return null;
    }
    const plugin = this.searchPlugins[this.selectedPluginIndex - 1];
    return plugin !== undefined ? plugin : null;
  }

  private doSearch(): void {
    const kw = this.keyword.trim();
    if (kw.length === 0 || this.searching) {
      return;
    }
    // 已提交搜索：收起联想面板，作废在途联想请求（否则慢源返回后面板会自己弹回来）
    this.suggestSeq++;
    if (this.suggestTimer >= 0) {
      clearTimeout(this.suggestTimer);
      this.suggestTimer = -1;
    }
    this.showSuggest = false;
    // 结果即将整体替换，多选状态一并清空，避免残留旧的勾选
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    const seq = ++this.searchSeq;
    this.refreshPlugins();
    if (this.searchPlugins.length === 0) {
      this.dataSource.clear();
      this.resultCount = 0;
      this.searchStatus = '无可用音乐插件，请先在插件管理中安装';
      return;
    }
    this.hasSearched = true;
    this.saveSearchHistory(kw);
    this.searching = true;
    this.loadingMore = false;
    this.page = 1;
    this.isEnd = false;
    this.dataSource.clear();
    this.albumSource.clear();
    this.artistSource.clear();
    this.sheetSource.clear();
    this.resultCount = 0;
    this.searchStatus = '搜索中...';
    if (this.selectedPluginIndex === 0) {
      // 全部源：清空分页状态，由 fetchAllRound 重建（不支持当前分类的插件直接标记结束）
      this.allPages = [];
      this.allEnds = [];
      this.fetchAllRound(kw, seq);
      return;
    }
    const plugin = this.currentPlugin();
    if (plugin === null) {
      this.searching = false;
      return;
    }
    plugin.methods.search(kw, 1, this.currentType()).then((r: SearchResult): void => {
      if (seq !== this.searchSeq) {
        return;
      }
      this.searching = false;
      this.isEnd = r.isEnd;
      this.appendSearchResult(r);
      this.searchStatus = this.resultCount === 0 ? '未找到相关结果' : '共 ' + this.resultCount.toString() + ' 条结果';
      if (!this.isEnd && this.resultCount < AUTO_LOAD_MORE_THRESHOLD) {
        this.loadMore();
      }
    }).catch((_e: Object): void => {
      if (seq !== this.searchSeq) {
        return;
      }
      this.searching = false;
      this.searchStatus = '搜索失败，请重试';
    });
  }

  /** 按当前分类追加搜索结果并刷新计数/状态文本 */
  private appendSearchResult(r: SearchResult): void {
    const type = this.currentType();
    if (type === SupportMediaType.Music) {
      this.dataSource.appendData(r.musicData);
      this.resultCount = this.dataSource.totalCount();
    } else if (type === SupportMediaType.Album) {
      this.albumSource.appendData(r.albumData);
      this.resultCount = this.albumSource.totalCount();
    } else if (type === SupportMediaType.Artist) {
      this.artistSource.appendData(r.artistData);
      this.resultCount = this.artistSource.totalCount();
    } else {
      this.sheetSource.appendData(r.sheetData);
      this.resultCount = this.sheetSource.totalCount();
    }
    if (this.resultCount > 0) {
      this.searchStatus = '共 ' + this.resultCount.toString() + ' 条结果';
    }
  }

  /** 当前分类在该结果中的条数 */
  private resultDataLength(r: SearchResult): number {
    const type = this.currentType();
    if (type === SupportMediaType.Music) {
      return r.musicData.length;
    }
    if (type === SupportMediaType.Album) {
      return r.albumData.length;
    }
    if (type === SupportMediaType.Artist) {
      return r.artistData.length;
    }
    return r.sheetData.length;
  }

  private loadMore(): void {
    if (this.searching || this.loadingMore || this.isEnd) {
      return;
    }
    if (this.keyword.trim().length === 0) {
      return;
    }
    if (this.selectedPluginIndex === 0) {
      // 全部源：向未结束的插件并行拉取下一页
      this.loadingMore = true;
      this.fetchAllRound(this.keyword.trim(), this.searchSeq);
      return;
    }
    if (this.dataSource.totalCount() === 0) {
      return;
    }
    const plugin = this.currentPlugin();
    if (plugin === null) {
      return;
    }
    this.loadingMore = true;
    const seq = this.searchSeq;
    const nextPage = this.page + 1;
    plugin.methods.search(this.keyword.trim(), nextPage, this.currentType()).then((r: SearchResult): void => {
      if (seq !== this.searchSeq) {
        return;
      }
      this.loadingMore = false;
      this.page = nextPage;
      this.isEnd = r.isEnd;
      this.appendSearchResult(r);
    }).catch((_e: Object): void => {
      if (seq !== this.searchSeq) {
        return;
      }
      this.loadingMore = false;
    });
  }

  /**
   * 全部源模式：向所有未结束的插件并行请求其下一页；
   * 单个插件失败/超时按该源结束处理，不影响其他源；
   * 每个插件结果到达即增量展示，整轮结束后不足首屏则自动续拉
   */
  private fetchAllRound(kw: string, seq: number): void {
    const plugins = this.searchPlugins;
    const type = this.currentType();
    if (this.allPages.length !== plugins.length) {
      this.allPages = [];
      this.allEnds = [];
      for (let i = 0; i < plugins.length; i++) {
        this.allPages.push(0);
        this.allEnds.push(!SearchPage.supportsType(plugins[i], type));
      }
    }
    let pending = 0;
    for (let i = 0; i < plugins.length; i++) {
      if (!this.allEnds[i]) {
        pending++;
      }
    }
    if (pending === 0) {
      this.searching = false;
      this.loadingMore = false;
      this.isEnd = true;
      if (this.resultCount === 0) {
        this.searchStatus = '未找到相关结果';
      }
      return;
    }
    this.pendingCount = pending;
    for (let i = 0; i < plugins.length; i++) {
      if (this.allEnds[i]) {
        continue;
      }
      const idx = i;
      const nextPage = this.allPages[idx] + 1;
      SearchPage.searchWithTimeout(plugins[idx], kw, nextPage, type, SEARCH_TIMEOUT_MS)
        .then((r: SearchResult): void => {
          if (seq !== this.searchSeq) {
            return;
          }
          this.allPages[idx] = nextPage;
          this.allEnds[idx] = r.isEnd;
          if (this.resultDataLength(r) > 0) {
            this.appendSearchResult(r);
          }
          this.afterPluginRound();
        })
        .catch((_e: Object): void => {
          if (seq !== this.searchSeq) {
            return;
          }
          this.allEnds[idx] = true;
          this.afterPluginRound();
        });
    }
  }

  /** 全部源一轮中单个插件完成：全部完成后收尾并按需自动续拉 */
  private afterPluginRound(): void {
    this.pendingCount--;
    if (this.pendingCount > 0) {
      return;
    }
    this.searching = false;
    this.loadingMore = false;
    let allEnded = true;
    for (const e of this.allEnds) {
      if (!e) {
        allEnded = false;
        break;
      }
    }
    this.isEnd = allEnded;
    if (this.resultCount === 0) {
      this.searchStatus = allEnded ? '未找到相关结果' : '搜索中...';
    }
    if (!this.isEnd && this.resultCount < AUTO_LOAD_MORE_THRESHOLD) {
      this.loadMore();
    }
  }

  /** 插件搜索超时包装：超时按失败处理，避免单个挂起的源拖住整轮 */
  private static searchWithTimeout(plugin: Plugin, kw: string, page: number, type: SupportMediaType,
    timeoutMs: number): Promise<SearchResult> {
    return new Promise<SearchResult>((resolve: (r: SearchResult) => void,
      reject: (e: Object) => void): void => {
      let settled = false;
      const timer = setTimeout((): void => {
        if (!settled) {
          settled = true;
          reject(new Error('搜索超时'));
        }
      }, timeoutMs);
      plugin.methods.search(kw, page, type).then((r: SearchResult): void => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(r);
        }
      }).catch((e: Object): void => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          reject(e);
        }
      });
    });
  }

  private onSelectPlugin(index: number): void {
    if (index === this.selectedPluginIndex) {
      return;
    }
    this.selectedPluginIndex = index;
    const plugin = index > 0 ? this.searchPlugins[index - 1] : undefined;
    this.selectedPluginName = plugin !== undefined ? plugin.name : '';
    if (this.keyword.trim().length > 0) {
      // 在途搜索直接中断，用新选中的插件 + 当前文本重搜
      this.cancelInFlightSearch();
      this.doSearch();
    }
  }

  /** 切换结果分类：有搜索词时中断在途搜索并按新分类重新搜索 */
  private onSelectCategory(index: number): void {
    if (index === this.categoryIndex) {
      return;
    }
    // 分类切换会清空单曲结果，多选状态随之退出
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    this.categoryIndex = index;
    if (this.keyword.trim().length > 0) {
      // 在途搜索直接中断，用新选中的分类 + 当前文本重搜
      this.cancelInFlightSearch();
      this.doSearch();
    }
  }

  /** 歌单结果点击：进入歌单详情页 */
  private openSheetDetail(sheet: SheetItem): void {
    const current = this.currentPlugin();
    const pluginName = sheet.platform.length > 0 ? sheet.platform :
      (current !== null ? current.name : '');
    if (pluginName.length === 0) {
      this.showToast('插件不可用');
      return;
    }
    SheetDetailNavParams.pluginName = pluginName;
    SheetDetailNavParams.sheet = sheet;
    SheetDetailNavParams.isTopList = false;
    NavPathUtils.push(ROUTE_SHEET_DETAIL);
  }

  /** 专辑结果点击：进入专辑详情页 */
  private openAlbumDetail(album: AlbumItem): void {
    const current = this.currentPlugin();
    const pluginName = album.platform.length > 0 ? album.platform :
      (current !== null ? current.name : '');
    if (pluginName.length === 0) {
      this.showToast('插件不可用');
      return;
    }
    MediaDetailNavParams.pluginName = pluginName;
    MediaDetailNavParams.album = album;
    MediaDetailNavParams.artist = null;
    NavPathUtils.push(ROUTE_ALBUM_DETAIL);
  }

  /** 歌手结果点击：进入歌手详情页 */
  private openArtistDetail(artist: ArtistItem): void {
    const current = this.currentPlugin();
    const pluginName = artist.platform.length > 0 ? artist.platform :
      (current !== null ? current.name : '');
    if (pluginName.length === 0) {
      this.showToast('插件不可用');
      return;
    }
    MediaDetailNavParams.pluginName = pluginName;
    MediaDetailNavParams.album = null;
    MediaDetailNavParams.artist = artist;
    NavPathUtils.push(ROUTE_ARTIST_DETAIL);
  }

  /** 清除键：清空输入与结果，回到搜索前状态（恢复历史词展示） */
  private resetSearch(): void {
    // 先中断在途搜索：使尚未返回的旧搜索回调失效，避免清空后结果又被异步填回
    this.cancelInFlightSearch();
    this.isEnd = false;
    this.page = 1;
    this.keyword = '';
    this.dataSource.clear();
    this.albumSource.clear();
    this.artistSource.clear();
    this.sheetSource.clear();
    this.resultCount = 0;
    this.searchStatus = '';
    this.hasSearched = false;
    this.showSuggest = false;
    // 作废在途联想请求并撤掉防抖定时器
    this.suggestSeq++;
    if (this.suggestTimer >= 0) {
      clearTimeout(this.suggestTimer);
      this.suggestTimer = -1;
    }
    this.suggestSongs = [];
  }

  /** 从 KV 存储加载历史搜索词 */
  private loadSearchHistory(): void {
    const raw = KVStore.getOrCreate(HISTORY_STORE).get(HISTORY_KEY);
    const parsed = JsonUtil.parseStringArray(raw);
    if (parsed !== null) {
      this.searchHistory = parsed.length > MAX_HISTORY_SIZE ? parsed.slice(0, MAX_HISTORY_SIZE) : parsed;
    }
  }

  /** 保存搜索词：去重、新词置顶、最多 20 个 */
  private saveSearchHistory(kw: string): void {
    const next: Array<string> = [kw];
    for (const h of this.searchHistory) {
      if (h !== kw && next.length < MAX_HISTORY_SIZE) {
        next.push(h);
      }
    }
    this.searchHistory = next;
    KVStore.getOrCreate(HISTORY_STORE).set(HISTORY_KEY, JSON.stringify(next));
  }

  /** 清空历史搜索词 */
  private clearSearchHistory(): void {
    this.searchHistory = [];
    KVStore.getOrCreate(HISTORY_STORE).delete(HISTORY_KEY);
    this.showToast('已清空历史搜索');
  }

  // ---------- 搜索联想 ----------

  /**
   * 输入即联想：260ms 防抖后向所有已启用音源并发搜一次，
   * 哪个源先返回就先展示（不等奖源），最多 6 条；输入清空即收起
   */
  private refreshSuggest(value: string): void {
    const kw = value.trim();
    this.suggestSeq++;
    if (this.suggestTimer >= 0) {
      clearTimeout(this.suggestTimer);
      this.suggestTimer = -1;
    }
    if (kw.length === 0) {
      this.showSuggest = false;
      this.suggestSongs = [];
      return;
    }
    const seq = this.suggestSeq;
    this.suggestTimer = setTimeout(() => {
      this.suggestTimer = -1;
      if (seq === this.suggestSeq) {
        this.fetchSuggest(kw, seq);
      }
    }, SearchPage.SUGGEST_DEBOUNCE_MS);
  }

  /** 并发搜所有音源，边到边展示；结果去重后最多 MAX_SUGGEST 条 */
  private fetchSuggest(kw: string, seq: number): void {
    const plugins = pluginManager.getSearchablePlugins(SupportMediaType.Music);
    if (plugins.length === 0) {
      return;
    }
    const collected: Array<MusicItem> = [];
    const keys: Set<string> = new Set<string>();
    for (const plugin of plugins) {
      this.suggestOne(plugin, kw).then((group: Array<MusicItem> | null): void => {
        if (group === null || seq !== this.suggestSeq) {
          return;
        }
        let changed = false;
        for (const it of group) {
          if (collected.length >= SearchPage.MAX_SUGGEST) {
            break;
          }
          if (it.title.length === 0) {
            continue;
          }
          // 按歌名去重：同一首歌在多个音源都有，联想列表里不重复占位
          const key = it.title.trim().toLowerCase();
          if (keys.has(key)) {
            continue;
          }
          keys.add(key);
          collected.push(it);
          changed = true;
        }
        if (changed) {
          this.suggestSongs = collected.slice(0, SearchPage.MAX_SUGGEST);
          this.showSuggest = true;
        }
      }).catch((_e: Object): void => {
      });
    }
  }

  /** 单音源联想搜索（带超时）；超时 / 异常返回 null */
  private async suggestOne(plugin: Plugin, kw: string): Promise<Array<MusicItem> | null> {
    const task: Promise<Array<MusicItem> | null> = plugin.methods.search(kw, 1, SupportMediaType.Music)
      .then((r: SearchResult): Array<MusicItem> | null => r.musicData.slice(0, SearchPage.MAX_SUGGEST))
      .catch((_e: Object): Array<MusicItem> | null => null);
    const timeout: Promise<Array<MusicItem> | null> =
      new Promise<Array<MusicItem> | null>((resolve: (v: Array<MusicItem> | null) => void) => {
        setTimeout((): void => resolve(null), SearchPage.SUGGEST_TIMEOUT_MS);
      });
    const racers: Array<Promise<Array<MusicItem> | null>> = [task, timeout];
    return await Promise.race(racers);
  }

  /** 点选联想歌曲：回填歌名并直接搜索 */
  private pickSuggestSong(item: MusicItem): void {
    const kw = item.title.trim();
    if (kw.length === 0) {
      return;
    }
    this.suggestSeq++;
    this.showSuggest = false;
    this.keyword = kw;
    this.doSearch();
  }

  /** 联想面板纵向位置：紧贴搜索栏下方 5vp */
  private suggestTop(): number {
    return appState.topRect + 56 + 44 + 5;
  }

  /** 联想行副文本：歌手优先，歌手为空或只有标点（如「·」）时退回专辑名 */
  private suggestSubtitle(item: MusicItem): string {
    const artist = item.artist.trim();
    if (artist.length > 0 && artist !== '·' && artist !== '-' && artist !== '/') {
      return artist;
    }
    return item.album;
  }

  /** 点击历史词回填并搜索 */
  private searchFromHistory(kw: string): void {
    this.keyword = kw;
    this.doSearch();
  }

  private playResult(item: MusicItem): void {
    const playList = this.dataSource.getItems();
    if (playList.length === 0) {
      return;
    }
    trackPlayer.playWithReplacePlayList(item, playList).catch((_e: Object): void => {
      this.showToast('播放失败');
    });
  }

  private openActionPopup(item: MusicItem): void {
    this.actionItem = item.clone();
    this.showActionPopup = true;
  }

  // ---------- 批量多选（单曲结果分类） ----------

  private static itemKey(item: MusicItem): string {
    return item.platform + '_' + item.id;
  }

  /** 进入批量模式（全局状态：隐藏 tab 栏、返回键退出） */
  private enterBatchMode(): void {
    if (this.dataSource.getItems().length === 0) {
      this.showToast('暂无搜索结果');
      return;
    }
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut }, () => {
      appState.isBatchMode = true;
    });
    this.batchSelected = [];
  }

  /** 退出批量模式 */
  private exitBatchMode(): void {
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut }, () => {
      appState.isBatchMode = false;
    });
    this.batchSelected = [];
  }

  /** 行是否被勾选 */
  private isSelected(item: MusicItem): boolean {
    return this.batchSelected.indexOf(SearchPage.itemKey(item)) !== -1;
  }

  /** 批量模式下点击行：切换勾选状态 */
  private toggleBatchSelect(item: MusicItem): void {
    const key = SearchPage.itemKey(item);
    const next = this.batchSelected.slice();
    const idx = next.indexOf(key);
    if (idx === -1) {
      next.push(key);
    } else {
      next.splice(idx, 1);
    }
    this.batchSelected = next;
  }

  /** 全选 / 取消全选（当前已加载的单曲结果） */
  private toggleSelectAll(): void {
    const all: Array<string> = [];
    for (const item of this.dataSource.getItems()) {
      all.push(SearchPage.itemKey(item));
    }
    this.batchSelected = this.batchSelected.length === all.length ? [] : all;
  }

  /** 已勾选的歌曲对象 */
  private selectedItems(): Array<MusicItem> {
    const result: Array<MusicItem> = [];
    if (this.batchSelected.length === 0) {
      return result;
    }
    for (const item of this.dataSource.getItems()) {
      if (this.batchSelected.indexOf(SearchPage.itemKey(item)) !== -1) {
        result.push(item);
      }
    }
    return result;
  }

  /** 打开批量「添加到歌单」选择器 */
  private openBatchPicker(): void {
    if (this.selectedItems().length === 0) {
      this.showToast('请先勾选歌曲');
      return;
    }
    this.showBatchSheet = false;
    this.showBatchSheetPicker = true;
  }

  /** 批量添加到指定歌单（跳过已在歌单中的曲目） */
  private batchAddToSheet(sheet: SheetItem): void {
    const items = this.selectedItems();
    this.showBatchSheetPicker = false;
    if (items.length === 0) {
      this.showToast('请先勾选歌曲');
      return;
    }
    const fresh: Array<MusicItem> = [];
    const existing = musicSheet.getMusicList(sheet.id);
    for (const it of items) {
      let dup = false;
      for (const ex of existing) {
        if (MediaUtils.isSameMediaItem(ex, it)) {
          dup = true;
          break;
        }
      }
      if (!dup) {
        fresh.push(it);
      }
    }
    if (fresh.length === 0) {
      this.showToast('所选歌曲已在「' + sheet.title + '」中');
      return;
    }
    musicSheet.addMusic(sheet.id, fresh).then((): void => {
      this.showToast('已添加 ' + fresh.length.toString() + ' 首到「' + sheet.title + '」');
      this.exitBatchMode();
    }).catch((_e: Object): void => {
      this.showToast('操作失败');
    });
  }

  /** 批量加入播放列表 */
  private batchAddToPlaylist(): void {
    const items = this.selectedItems();
    this.showBatchSheet = false;
    if (items.length === 0) {
      this.showToast('请先勾选歌曲');
      return;
    }
    for (const it of items) {
      trackPlayer.addNext(it);
    }
    this.showToast('已加入 ' + items.length.toString() + ' 首歌曲到播放列表');
    this.exitBatchMode();
  }

  /** 可添加到歌单的候选（排除默认歌单） */
  private pickerSheets(): Array<SheetItem> {
    const result: Array<SheetItem> = [];
    for (const sheet of musicSheet.sheets) {
      if (sheet.id === musicSheet.defaultSheet.id) {
        continue;
      }
      result.push(sheet);
    }
    return result;
  }

  /** 悬浮卡片菜单条目点击：先收起卡片，再执行动作或弹出二级弹窗 */
  private handleSongAction(key: string): void {
    const item = this.actionItem;
    this.showActionPopup = false;
    const toast = (msg: string): void => {
      this.showToast(msg);
    };
    switch (key) {
      case 'a':
        this.playResult(item);
        break;
      case 'b':
        SongActionOps.addNext(item, toast);
        break;
      case 'd':
        this.actionItem = item;
        setTimeout((): void => {
          this.showActionPicker = true;
        }, 160);
        break;
      case 'f':
        SongActionOps.share(item, toast);
        break;
      case 'g':
        this.actionInfoItem = item.clone();
        setTimeout((): void => {
          this.showActionInfo = true;
        }, 160);
        break;
      case 'source':
        SongActionOps.changeSource(SongActionContext.SUBSCRIBED, item, toast);
        break;
      case 'multi':
        // 进入多选并勾选当前这一行
        this.enterBatchMode();
        this.toggleBatchSelect(item);
        break;
      case 'selectAll':
        this.enterBatchMode();
        this.toggleSelectAll();
        break;
      default:
        break;
    }
  }

  build() {
    CommonNav({
      titleBarOp: titleBarOf($r('app.string.search_title'), undefined, this.titleMenus(),
        { builder: (): void => { this.SearchBarBuilder() }, height: this.hasSearched ? 94 : 44 }),
      isShowPlayBar: true,
      scroller: this.scroller,
      doubleTapToTop: true,
      scrollToTopYOffset: ScrollToTopYOffset(),
      isSearchBarScroller: false,
      backPressed: (): boolean => {
        // 批量多选模式下返回键先退出多选
        if (appState.isBatchMode) {
          this.exitBatchMode();
          return true;
        }
        return false;
      }
    }) {
      Stack({ alignContent: Alignment.Top }) {
        List({ scroller: this.scroller }) {
          ListItem() {
            Column() {
              if (this.searchStatus.length > 0) {
                Text(this.searchStatus)
                  .fontSize(12)
                  .fontColor($r('sys.color.font_tertiary'))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .margin({ top: 8, bottom: 4 })
                  .maxLines(1)
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
          }
        // 历史搜索词（仅搜索前展示）
        if (!this.hasSearched && this.searchHistory.length > 0) {
          ListItem() {
            this.HistoryBuilder()
          }
        }
        // 单曲结果（懒加载）
        if (this.categoryIndex === 0) {
          LazyForEach(this.dataSource, (item: MusicItem, index: number) => {
            ListItem() {
              this.ResultRowBuilder(item, index)
            }
          }, (item: MusicItem, _index: number) =>
            item.platform + '_' + item.id +
            (appState.isBatchMode && this.isSelected(item) ? '_sel' : ''))
        } else if (this.categoryIndex === 1) {
          // 专辑结果（懒加载）
          LazyForEach(this.albumSource, (item: AlbumItem, index: number) => {
            ListItem() {
              this.AlbumRowBuilder(item, index)
            }
          }, (item: AlbumItem, _index: number) => item.platform + '_' + item.id)
        } else if (this.categoryIndex === 2) {
          // 歌手结果（懒加载）
          LazyForEach(this.artistSource, (item: ArtistItem, index: number) => {
            ListItem() {
              this.ArtistRowBuilder(item, index)
            }
          }, (item: ArtistItem, _index: number) => item.platform + '_' + item.id)
        } else {
          // 歌单结果（懒加载）
          LazyForEach(this.sheetSource, (item: SheetItem, index: number) => {
            ListItem() {
              this.SheetRowBuilder(item, index)
            }
          }, (item: SheetItem, _index: number) => item.platform + '_' + item.id)
        }
        if (this.loadingMore) {
          ListItem() {
            ListLoadingRow()
          }
        } else if (this.isEnd && this.resultCount > 0) {
          ListItem() {
            ListEndRow()
          }
        }
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .contentStartOffset(this.hasSearched ? 189 : appState.topRect + 114)
      .contentEndOffset(appState.bottomRect + 60)
      .padding({ left: 16, right: 16 })
      .onReachEnd(() => {
        this.loadMore();
      })
      .onTouch((event: TouchEvent) => {
        // 触摸列表即收起联想面板，避免面板浮在结果上无法关闭
        if (event.type === TouchType.Down && this.showSuggest) {
          this.showSuggest = false;
        }
      })

        // 搜索联想面板：输入过程中浮在结果列表之上，点词条直接搜索
        if (this.showSuggest && this.keyword.trim().length > 0) {
          this.SuggestPanelBuilder()
        }

        // 多选模式底栏：仅展示已选数量（全选在长按弹窗顶部，取消由返回手势完成）
        if (appState.isBatchMode) {
          CommonBlur({ heightValue: appState.bottomRect + 64 })
            .position({ bottom: 0 })
            .transition(TransitionEffect.OPACITY)

          Row() {
            Text('已选 ' + this.batchSelected.length.toString() + ' 首歌曲')
              .fontSize(13)
              .fontColor($r('sys.color.font_secondary'))
            Blank()
          }
          .width('100%')
          .position({ bottom: 0 })
          .padding({ top: 14, left: 16, right: 16, bottom: appState.bottomRect + 12 })
          .transition(TransitionEffect.OPACITY)
        }

        // 批量操作面板（多选模式下长按已勾选行弹出）
        Column()
          .width('100%')
          .height(0)
          .bindSheet(!!this.showBatchSheet, this.BatchPanelBuilder(), {
            scrollSizeMode: ScrollSizeMode.CONTINUOUS,
            detents: [SheetSize.FIT_CONTENT],
            dragBar: false,
            showClose: false,
            backgroundColor: Color.Transparent,
            preferType: sheetPreferType(),
            onWillDisappear: () => {
              this.showBatchSheet = false;
              appState.isForegroundBlur = false;
            },
            onWillAppear: () => {
              appState.isForegroundBlur = true;
            }
          })

        // 批量「添加到歌单」选择器
        Column()
          .width('100%')
          .height(0)
          .bindSheet(!!this.showBatchSheetPicker, this.BatchPickerBuilder(), {
            scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
            dragBar: true, preferType: sheetPreferType(),
            onWillDisappear: () => {
              this.showBatchSheetPicker = false;
              appState.isForegroundBlur = false;
            },
            onWillAppear: () => {
              appState.isForegroundBlur = true;
            }
          })

        // 单项操作的二级弹窗（常驻挂载：「了解歌曲相关」面板 + 「复制到歌单」选择器）
        SongActionSheets({
          item: this.actionItem,
          context: SongActionContext.SUBSCRIBED,
          showInfo: this.showActionInfo,
          infoItem: this.actionInfoItem,
          showPicker: this.showActionPicker,
          onInfoClose: (): void => {
            this.showActionInfo = false;
          },
          onPickerClose: (): void => {
            this.showActionPicker = false;
          },
          onToast: (msg: string): void => {
            this.showToast(msg);
          }
        })

        // 音源筛选菜单锚点（隐藏组件，仅用于 bindMenu 定位，位于标题栏右上角按钮下方）
        Row({ space: 12 }) {
          Column()
            .id(FILTER_ANCHOR_ID)
            .width(24)
            .height(24)
            .bindMenu(this.showSourceMenu, this.sourceMenu, {
              placement: Placement.BottomRight,
              systemMaterial: thickImmersiveMaterial(),
              onDisappear: (): void => {
                this.showSourceMenu = false;
              }
            })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .padding({ right: 16 })
        .margin({ top: appState.topRect + 20 })
      }
      .width('100%')
      .height('100%')
    }
  }

  @Builder
  SearchBarBuilder() {
    Column(){
      CommonSearch({
        searchValue: this.keyword,
        placeholderValue: $r('app.string.home_search_placeholder'),
        focusId: 'search_page_search',
        change: (v) => {
          this.keyword = v;
          this.refreshSuggest(v);
        },
        submit: () => {
          this.showSuggest = false;
          this.doSearch();
        },
        didDelete: ()=>{
          // 清除键：清空输入与结果，回到搜索前状态（恢复历史词展示）
          this.resetSearch()
        }
      })
      .width('100%')

      // 分类标签条（搜索后出现）
      if (this.hasSearched) {
        this.CategoryTabsBuilder()
      }
    }.padding({ left: 16, right: 16 })
    .width('100%')
    .height('100%')
  }

  /** titleBar 菜单按钮：音源筛选（右上角，使用系统沉浸光感材质） */
  private titleMenus(): Array<HdsNavigationMenuItemOptions> {
    const filter: HdsNavigationMenuItemOptions = {
      content: {
        icon: $r('app.media.sx'),
        label: '筛选',
        action: (): void => {
          this.openSourceFilterMenu();
        }
      }
    };
    return [filter];
  }

  /** 音源筛选系统菜单数据源（当前源带勾选标记） */
  private sourceMenuEntries(): Array<MenuOptionEntry> {
    const entries: Array<MenuOptionEntry> = [];
    for (let i = 0; i < this.pluginNames.length; i++) {
      entries.push(new MenuOptionEntry(i.toString(), this.pluginNames[i], i === this.selectedPluginIndex));
    }
    return entries;
  }

  /** 音源筛选系统菜单 */
  @Builder
  private sourceMenu(): void {
    OptionsMenuBuilder(this.sourceMenuEntries(), (value: string): void => {
      this.onSelectPlugin(parseInt(value, 10));
    })
  }

  /** 打开音源筛选菜单（替代原顶部插件标签条） */
  private openSourceFilterMenu(): void {
    if (this.pluginNames.length === 0) {
      this.showToast('无可用音乐插件，请先在「插件」中安装并启用');
      return;
    }
    this.showSourceMenu = true;
  }

  /** 搜索联想面板：直接展示实时搜到的 6 首歌曲（封面 + 歌名 + 歌手），点一条即按该歌名搜索 */
  @Builder
  SuggestPanelBuilder() {
    Column() {
      Column() {
        ForEach(this.suggestSongs, (item: MusicItem, index: number) => {
          Column() {
            if (index > 0) {
              Divider()
                .strokeWidth(0.5)
                .color($r('sys.color.comp_divider'))
                .margin({ left: 60, right: 14 })
            }
            Row({ space: 10 }) {
              // 插件搜索结果常常没有封面：有图才显示图片，否则用音符占位（避免一排空白灰块）
              if (item.artwork.length > 0) {
                Image(ArtworkCache.resolve(item.artwork))
                  .width(36)
                  .height(36)
                  .borderRadius(8)
                  .objectFit(ImageFit.Cover)
                  .backgroundColor($r('sys.color.comp_background_tertiary'))
              } else {
                Column() {
                  SymbolGlyph($r('sys.symbol.music'))
                    .fontSize(17)
                    .fontColor([$r('sys.color.icon_tertiary')])
                }
                .width(36)
                .height(36)
                .borderRadius(8)
                .justifyContent(FlexAlign.Center)
                .backgroundColor($r('sys.color.comp_background_tertiary'))
              }
              Column({ space: 2 }) {
                Text(item.title)
                  .fontSize(14)
                  .fontColor($r('sys.color.font_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .textAlign(TextAlign.Start)
                Text(this.suggestSubtitle(item))
                  .fontSize(11)
                  .fontColor($r('sys.color.font_tertiary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .textAlign(TextAlign.Start)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              SymbolGlyph($r('sys.symbol.magnifyingglass'))
                .fontSize(14)
                .fontColor([$r('sys.color.icon_tertiary')])
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 9, bottom: 9 })
            .onClick(() => {
              this.pickSuggestSong(item);
            })
          }
          .width('100%')
        }, (item: MusicItem, index: number) => item.platform + '_' + item.id + '_' + index.toString())
      }
      .width('100%')
      .backgroundColor($r('sys.color.background_secondary'))
      .borderRadius(16)
      .clip(true)
      .shadow({ radius: 24, color: '#1F000000', offsetY: 8 })
    }
    .width('100%')
    .padding({ left: 16, right: 16 })
    .margin({ top: this.suggestTop() })
  }

  /** 历史搜索词区块：标题 + 清空按钮 + 词标签 */
  @Builder
  HistoryBuilder() {
    Column() {
      Row() {
        Text('历史搜索')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_secondary'))
          .layoutWeight(1)
        SymbolGlyph($r('sys.symbol.trash'))
          .fontSize(18)
          .fontColor([$r('sys.color.icon_tertiary')])
          .onClick(() => {
            this.clearSearchHistory();
          })
      }
      .width('100%')
      .margin({ top: 18, bottom: 10 })

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(this.searchHistory, (kw: string) => {
          Text(kw)
            .fontSize(13)
            .fontColor($r('sys.color.font_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: '80%' })
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(16)
            .backgroundColor($r('sys.color.comp_background_tertiary'))
            .margin({ right: 8, bottom: 8 })
            .onClick(() => {
              this.searchFromHistory(kw);
            })
        }, (kw: string, index: number) => kw + '_' + index.toString())
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  /** 搜索结果行通用序号：前 3 名高亮 */
  @Builder
  RankIndex(index: number) {
    Text((index + 1).toString())
      .fontSize(14)
      .fontColor(index < 3 ? appState.accentColor : $r('sys.color.font_tertiary'))
      .width(24)
      .textAlign(TextAlign.Center)
  }

  /** 搜索结果行通用尾部分割线（条件由调用处以行内 if 控制，保证状态响应） */
  @Builder
  RowDivider(leftMargin: number) {
    Divider()
      .strokeWidth(0.5)
      .color($r('sys.color.comp_divider'))
      .margin({ left: leftMargin })
  }

  /** 批量操作面板内容（FIT_CONTENT 半模态，样式同歌单页批量面板） */
  @Builder
  BatchPanelBuilder() {
    Column() {
      Column() {
        Text('已选 ' + this.batchSelected.length.toString() + ' 首歌曲')
          .fontSize(13)
          .fontColor($r('sys.color.font_tertiary'))
          .width('100%')
          .padding({ bottom: 4 })

        this.BatchActionRow($r('sys.symbol.plus_square_on_square'), '添加到歌单', (): void => {
          this.openBatchPicker();
        })
        this.BatchActionRow($r('sys.symbol.plus'), '加入播放列表', (): void => {
          this.batchAddToPlaylist();
        })
      }
      .width(210)
      .backgroundColor($r('sys.color.background_secondary'))
      .borderRadius(18)
      .padding({ left: 12, right: 12, top: 12, bottom: 12 })
      .margin({ bottom: 12 + appState.bottomRect })
    }
    .width('100%')
  }

  /** 批量面板中的单行（文字左、图标右，与单项操作卡片一致） */
  @Builder
  BatchActionRow(icon: Resource, label: string, action: () => void) {
    Row() {
      Text(label)
        .fontSize(14)
        .fontColor($r('sys.color.font_primary'))
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([$r('sys.color.icon_secondary')])
    }
    .width('100%')
    .height(40)
    .justifyContent(FlexAlign.SpaceBetween)
    .onClick(() => {
      action();
    })
  }

  /** 批量「添加到歌单」选择器内容 */
  @Builder
  BatchPickerBuilder() {
    BatchSheetPicker({
      title: '添加到歌单',
      sheets: this.pickerSheets(),
      onPick: (sheet: SheetItem): void => {
        this.batchAddToSheet(sheet);
      }
    })
  }

  /** 悬浮卡片菜单内容：宿主为被长按/点三点的结果行，弹窗出现在该行正下方 */
  @Builder
  SongActionMenu() {
    SongActionPopupContent({
      item: this.actionItem,
      context: SongActionContext.SUBSCRIBED,
      multiSelectEnabled: true,
      variant: SongActionMenuVariant.SEARCH,
      onAction: (key: string): void => {
        this.handleSongAction(key);
      }
    })
  }

  @Builder
  ResultRowBuilder(item: MusicItem, index: number) {
    Column() {
      Row({ space: 12 }) {
        // 多选模式：行首勾选圈
        if (appState.isBatchMode) {
          SymbolGlyph(this.isSelected(item) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
            .fontSize(22)
            .fontColor([this.isSelected(item) ? appState.accentColor : $r('sys.color.icon_tertiary')])
            .transition(TransitionEffect.OPACITY)
        }
        this.RankIndex(index)
        Column({ space: 2 }) {
          Text(item.title)
            .fontSize(15)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            // 来源标签（位于副文本前，圆角同歌单详情页来源标签）
            if (item.platform.length > 0) {
              Text(item.platform)
                .fontSize(10)
                .fontColor($r('sys.color.font_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 84 })
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(3)
                .backgroundColor($r('sys.color.comp_background_tertiary'))
            }
            Text(item.artist + (item.album.length > 0 ? ' · ' + item.album : ''))
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(formatDuration(item.duration))
          .fontSize(12)
          .fontColor($r('sys.color.font_tertiary'))
        // 行尾三点已移除：操作统一走长按弹窗（多选模式长按已选行弹批量面板）
      }
      .width('100%')
      .height(56)
      .borderRadius(12)
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          LongPressGesture({ repeat: false, duration: 500 })
            .onAction((_event: GestureEvent) => {
              // 多选模式下长按已勾选行：弹出批量操作面板
              if (appState.isBatchMode) {
                if (this.isSelected(item)) {
                  this.showBatchSheet = true;
                }
                return;
              }
              this.openActionPopup(item);
            }),
          TapGesture({ count: appState.isBatchMode ? 1 : 2 })
            .onAction(() => {
              if (appState.isBatchMode) {
                this.toggleBatchSelect(item);
              } else {
                this.playResult(item);
              }
            })
        )
      )
      if (index < this.resultCount - 1) {
        this.RowDivider(33)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .bindPopup(this.showActionPopup && MediaUtils.isSameMediaItem(this.actionItem, item),
      songActionPopupOptions((): void => { this.SongActionMenu(); }, (): void => {
        this.showActionPopup = false;
      }))
    // 插件/分类标签切换时渐隐过渡，避免闪烁突兀
    .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.Smooth }))
  }

  /** 结果分类标签条（搜索后出现于插件选择条下方）：四项均分一排，中间竖向分割线 */
  @Builder
  CategoryTabsBuilder() {
    Row() {
      ForEach(SearchPage.CATEGORY_LABELS, (label: string, index: number) => {
        Column({ space: 4 }) {
          Text(label)
            .fontSize(15)
            .fontWeight(this.categoryIndex === index ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.categoryIndex === index ?
              $r('sys.color.font_primary') : $r('sys.color.font_tertiary'))
          Divider()
            .strokeWidth(2)
            .width(18)
            .color(this.categoryIndex === index ? appState.accentColor : 'transparent')
        }
        .alignItems(HorizontalAlign.Center)
        .onClick(() => {
          this.onSelectCategory(index);
        })
      }, (label: string, index: number) => label + '_' + index.toString())
    }
    .justifyContent(FlexAlign.SpaceAround)
    .width('100%')
    .margin({ top: 10 })
  }

  /** 专辑结果行：封面 + 标题/歌手 + 歌曲数 */
  @Builder
  AlbumRowBuilder(item: AlbumItem, index: number) {
    Column() {
      Row({ space: 12 }) {
        this.RankIndex(index)
        Image(ArtworkCache.resolve(item.artwork))
          .width(48)
          .height(48)
          .borderRadius(8)
          .objectFit(ImageFit.Cover)
          .alt($r('app.media.altImage'))
          .draggable(false)
        Column({ space: 2 }) {
          Text(item.title)
            .fontSize(15)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.artist + (item.date.length > 0 ? ' · ' + item.date : ''))
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(item.worksNum > 0 ? item.worksNum.toString() + '首' : '')
          .fontSize(12)
          .fontColor($r('sys.color.font_tertiary'))
      }
      .width('100%')
      .height(64)
      .onClick(() => {
        this.openAlbumDetail(item);
      })
      if (index < this.albumSource.totalCount() - 1) {
        this.RowDivider(96)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    // 标签切换时渐隐过渡
    .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.Smooth }))
  }

  /** 歌手结果行：头像 + 名称 + 作品/粉丝数 */
  @Builder
  ArtistRowBuilder(item: ArtistItem, index: number) {
    Column() {
      Row({ space: 12 }) {
        this.RankIndex(index)
        Image(ArtworkCache.resolve(item.avatar))
          .width(44)
          .height(44)
          .borderRadius(22)
          .objectFit(ImageFit.Cover)
          .alt($r('app.media.altImage'))
          .draggable(false)
        Column({ space: 2 }) {
          Text(item.name)
            .fontSize(15)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(formatArtistStats(item))
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height(60)
      .onClick(() => {
        this.openArtistDetail(item);
      })
      if (index < this.artistSource.totalCount() - 1) {
        this.RowDivider(92)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    // 标签切换时渐隐过渡
    .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.Smooth }))
  }

  /** 歌单结果行：封面 + 标题/作者 + 歌曲数，点击进入歌单详情 */
  @Builder
  SheetRowBuilder(item: SheetItem, index: number) {
    Column() {
      Row({ space: 12 }) {
        this.RankIndex(index)
        Image(ArtworkCache.resolve(item.coverUrl()))
          .width(48)
          .height(48)
          .borderRadius(8)
          .objectFit(ImageFit.Cover)
          .alt($r('app.media.altImage'))
          .draggable(false)
        Column({ space: 2 }) {
          Text(item.title)
            .fontSize(15)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.artist + (item.worksNum > 0 ? ' · ' + item.worksNum.toString() + '首' : ''))
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([$r('sys.color.icon_tertiary')])
      }
      .width('100%')
      .height(64)
      .onClick(() => {
        this.openSheetDetail(item);
      })
      if (index < this.sheetSource.totalCount() - 1) {
        this.RowDivider(96)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    // 标签切换时渐隐过渡
    .transition(TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.Smooth }))
  }
}
