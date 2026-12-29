import { CommonNav, ScrollToTopYOffset, titleBarOf } from '../view/CommonNav';
import { ArtworkCache } from '../utils/ArtworkCache';
import { ShareUtils } from '../utils/ShareUtils';
import { CommonBlur, CommonLoading, MenuItemParams } from '../view/CommonCom';
import { MenuUtils } from '../utils/MenuUtils';
import { musicSheet, SheetBasePatch } from '../core/MusicSheet';
import { localMusicSheet } from '../core/LocalMusicSheet';
import { trackPlayer } from '../core/TrackPlayer';
import { subscribedSheets, SubscribedSheetRecord, SubscribedSheetsDataSource, SubscribedMediaType } from '../core/SubscribedSheets';
import { pluginManager } from '../plugin/PluginManager';
import { Plugin } from '../plugin/Plugin';
import { PluginState } from '../plugin/PluginTypes';
import { MusicItem } from '../common/model/MediaTypes';
import { SheetItem, SheetInfoResult } from '../common/model/SheetTypes';
import { appState, cardBgColor } from '../entryability/AppState';
import { sheetPreferType, sheetTopAvoidVp } from '../utils/BreakpointUtils';
import { HdsListItem, HdsSwipeActionOptions, HdsNavigationMenuItemOptions } from '@kit.UIDesignKit';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { AccountManager, AccountLoginResult } from '../utils/AccountManager';
import { SheetDetailNavParams, ROUTE_SHEET_DETAIL, MediaDetailNavParams, ROUTE_ALBUM_DETAIL, ROUTE_ARTIST_DETAIL, ROUTE_SETTINGS, ROUTE_LOCAL_MUSIC, ROUTE_CLOUD_SHEET, ROUTE_CACHE, ROUTE_SCHEDULE_CLOSE, CloudSheetNavParams } from '../common/model/NavModels';
import { NavPathUtils } from '../utils/NavPathUtils';
import { WebDav, CloudPlaylistInfo } from '../core/WebDav';
import { BarScrollHelper, IsApiVersion_24 } from '../utils/BarScrollHelper';
import { JsonUtil } from '../utils/JsonUtil';
import { DialogManager } from '../utils/DialogUtils';
import { listeningLevel, buildLevelTable, getLevelColor, LevelRangeInfo, LEVEL_TEXT_COLOR, LevelInfo } from '../utils/ListeningLevel';
import { musicHistory } from '../core/MusicHistory';
import { PathConst } from '../common/PathConst';
import { fileUri, fileIo as fs, picker } from '@kit.CoreFileKit';
import { ContextHolder } from '../common/ContextHolder';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { IMPORT_TIMEOUT_MS_OPTIONS, IMPORT_TIMEOUT_LABELS } from '../common/Consts';
import { showUiToast, thickImmersiveMaterial } from '../utils/UiUtils';
import { LxmcImport, LxImportResult, lxImportState } from '../core/LxmcImport';
import { LxImportBar } from '../view/LxImportBar';

/** 添加菜单锚点 id（openMenu 在锚点处弹出） */
const ADD_ANCHOR_ID = 'mysheets_add_anchor';
const MORE_ANCHOR_ID = 'mysheets_more_anchor';

/** 自建歌单行高（内容 56 + 上下内边距 8×2；长按拖动排序按此步长与相邻条目对调） */
const SHEET_ROW_HEIGHT = 72;

/** 我的歌单页条目 */
interface SheetRow {
  id: string;
  title: string;
  description: string;
  coverUrl: string;
  worksNum: number;
  createAt: number;
  isDefault: boolean;
}

/**
 * 我的歌单页：顶部「我的歌单/订阅歌单」分段滑块切换两个列表
 * 我的歌单：展示全部本地歌单（含默认歌单「我的收藏」）
 *   顶部右侧：添加菜单（新建歌单 / 导入歌单 / 导入单曲）+ 批量操作（全选/分享/删除，UI 同歌单详情页批量底栏）
 *   条目 UI 同插件页；左滑呼出 编辑/删除（HdsListItem，默认歌单与批量模式下不提供横滑）
 *   点击进入歌单详情页（本地歌单模式），长按进入批量模式
 * 订阅歌单：展示插件歌单/榜单/专辑/歌手订阅（详情页心形按钮订阅），进入页面/手动同步拉取更新（同步中列表上层显示 loading）；
 *   左滑 分享/更新/排序/取消订阅，点击进入详情页并清除「有更新」标记；
 *   右上角菜单：订阅排序/批量操作/歌单说明；长按进入批量模式（全选/更新/分享/删除，UI 同我的歌单批量底栏）
 */
@ComponentV2
export struct MySheetsPage {
  scroller: Scroller = new Scroller();
  @Local sheetRows: Array<SheetRow> = [];
  /** 分段滑块：当前是否展示订阅歌单 tab */
  @Local showSubscribed: boolean = false;
  /** 订阅歌单记录 */
  @Local subscribedItems: Array<SubscribedSheetRecord> = [];
  /** 订阅同步进行中 */
  @Local syncing: boolean = false;
  /** 批量更新订阅进行中 */
  @Local batchUpdating: boolean = false;
  /** 订阅列表懒加载数据源（搜索过滤后整体替换） */
  private subscribedSource: SubscribedSheetsDataSource = new SubscribedSheetsDataSource();
  @Local batchSelected: Array<string> = [];
  /** 新建歌单半模态 */
  @Local showCreateSheet: boolean = false;
  @Local newSheetTitle: string = '';
  @Local newSheetDesc: string = '';
  @Local creating: boolean = false;
  /** 编辑歌单半模态 */
  @Local showEditSheet: boolean = false;
  @Local editSheetId: string = '';
  @Local editSheetTitle: string = '';
  @Local editSheetDesc: string = '';
  /** 新建/编辑歌单的封面预览（file:// 沙箱路径或歌曲封面地址） */
  @Local sheetCoverUri: string = '';
  /** 用户是否重新选择了封面（未重选时不覆盖原封面） */
  private sheetCoverPicked: boolean = false;
  @Local pickingSheetCover: boolean = false;
  private sheetFormVersion: number = 0;
  /** 导入半模态（导入歌单/导入单曲共用，importSingleMode 区分） */
  @Local showImportSheet: boolean = false;
  @Local importSingleMode: boolean = false;
  @Local importUrl: string = '';
  /** 支持导入的已启用插件名列表 */
  @Local importPluginNames: Array<string> = [];
  @Local importPluginIndex: number = 0;
  /** 导入单曲：目标歌单（id/标题，取当前全部本地歌单） */
  @Local importTargetSheetIds: Array<string> = [];
  @Local importTargetSheetTitles: Array<string> = [];
  @Local importTargetIndex: number = 0;
  @Local importing: boolean = false;
  /** 导入歌单：超时时长选项序号（默认 5 分钟，大歌单导入耗时较长） */
  @Local importTimeoutIndex: number = 0;
  /** 说明文本刷新标记：懒加载插件挂载完成后 +1 触发重绘 */
  @Local importHintRev: number = 0;
  /** 洛雪（.lxmc）歌单导入 + 音源匹配进度：状态在 lxImportState 全局单例里，进度条组件自行订阅 */
  /** 标题栏搜索框：开启后按关键词过滤歌单条目（点搜索/回车才应用关键词） */
  @Local showSearchBox: boolean = false;
  @Local searchKeyword: string = '';
  /** 搜索框实时输入内容（未提交，不参与过滤） */
  @Local searchInput: string = '';
  /** 歌单排序半模态（默认歌单固定首位，仅排序其余歌单） */
  @Local showSortSheet: boolean = false;
  @Local sortSheetIds: Array<string> = [];
  /** 订阅排序半模态（按全量订阅列表顺序） */
  @Local showSubscribedSortSheet: boolean = false;
  @Local subscribedSortKeys: Array<string> = [];
  /** 当前所处 tab 序号（由 Index 传入，切走时收起搜索框） */
  @Param hostTabIndex: number = 3;
  /** 华为账号登录态 */
  @Local isLoggedIn: boolean = false;
  @Local userName: string = '';
  @Local avatarUrl: string = '';
  @Local loggingIn: boolean = false;
  /** 本地音乐数量（本地歌单区块展示） */
  @Local localMusicCount: number = 0;
  /** 本地音乐首曲封面（本地歌单区块展示，可为空） */
  @Local localMusicCover: string = '';
  /** 云端（WebDAV）歌单列表 */
  @Local cloudPlaylists: Array<CloudPlaylistInfo> = [];
  /** 云端歌单加载中 */
  @Local cloudLoading: boolean = false;
  /** 云端歌单加载失败原因（非空时展示错误态） */
  @Local cloudError: string = '';
  /** 是否已配置 WebDAV 服务器地址 */
  @Local cloudConfigured: boolean = false;

  /** 听歌等级（累计听歌时长换算） */
  @Local levelInfo: LevelInfo = { level: 1, current: 0, need: 1000, totalSeconds: 0, percent: 0 };
  /** 个性签名 */
  @Local signature: string = '';
  /** 听歌统计卡：歌单数 / 听歌时长（分钟）/ 听歌曲目 */
  @Local sheetCount: number = 0;
  @Local listenMinutes: number = 0;
  @Local songCount: number = 0;
  /** 等级明示半模态 */
  @Local showLevelSheet: boolean = false;
  /** 个性签名编辑半模态 */
  @Local showSignatureSheet: boolean = false;
  @Local signatureInput: string = '';
  /** 等级明示表（LV1-LV8 累计时长区间，静态配置） */
  private levelRows: Array<LevelRangeInfo> = buildLevelTable();
  /** 长按拖动排序：正在拖动的歌单 id / 拖动像素偏移 / 已累计的对调距离 */
  @Local draggingSheetId: string = '';
  @Local dragSheetOffset: number = 0;
  private dragAccumulated: number = 0;
  /** 拖动结束时刻（抑制拖动松手误触发的点击跳转） */
  private dragEndAt: number = 0;
  /** 长按拖动排序的手指追踪：onTouch 自行判定长按（避免与列表滚动/横滑抢手势） */
  private dragTouchActive: boolean = false;
  private dragTouchId: number = -1;
  private dragTouchStartY: number = 0;
  private dragTouchStartX: number = 0;
  private dragTouchStartAt: number = 0;

  /** 切换到其他 tab 时收起搜索框并清空关键词 */
  @Monitor('hostTabIndex')
  onTabIndexChanged(): void {
    if (this.hostTabIndex !== 3 && this.showSearchBox) {
      this.showSearchBox = false;
      this.searchKeyword = '';
      this.searchInput = '';
      appState.tabSearchClose = null;
    }
    // 回到本页时刷新听歌时长等统计
    this.refreshStats();
  }

  aboutToAppear(): void {
    this.refreshAccount();
    this.refreshSheets();
    this.refreshStats();
    musicSheet.onSheetBasicUpdated((): void => {
      this.refreshSheets();
    });
    // 本地音乐变化（导入/删除） → 刷新本地歌单区块
    this.refreshLocalMusicCard();
    localMusicSheet.onLocalSheetUpdated((): void => {
      this.refreshLocalMusicCard();
    });
    this.refreshSubscribed();
    subscribedSheets.onUpdated((): void => {
      this.refreshSubscribed();
    });
    // 云端歌单（WebDAV 已配置时拉取目录）
    this.refreshCloudPlaylists();
    // 进入页面时拉取式同步订阅（每条 10 分钟节流）
    this.syncSubscribed(false);
  }

  /** 刷新订阅列表 */
  private refreshSubscribed(): void {
    this.subscribedItems = subscribedSheets.getAll().slice();
    this.rebuildSubscribedSource();
  }

  /** 按当前关键词重建订阅列表数据源 */
  private rebuildSubscribedSource(): void {
    this.subscribedSource.reload(this.displaySubscribed());
  }

  /** 同步订阅歌单（force=true 忽略节流强制刷新，完成后提示） */
  private syncSubscribed(force: boolean): void {
    if (this.syncing) {
      return;
    }
    this.syncing = true;
    subscribedSheets.syncAll(force).then((): void => {
      this.syncing = false;
      if (force) {
        this.showToast('订阅歌单已同步');
      }
    }).catch((_e: Object): void => {
      this.syncing = false;
      if (force) {
        this.showToast('同步失败');
      }
    });
  }

  /** 手动同步订阅歌单 */
  private manualSyncSubscribed(): void {
    if (this.syncing) {
      this.showToast('正在同步，请稍候');
      return;
    }
    if (this.subscribedItems.length === 0) {
      this.showToast('暂无订阅歌单');
      return;
    }
    this.syncSubscribed(true);
  }

  /** 分段滑块切换 我的歌单/订阅歌单（退出批量模式并回顶；单一状态源，滑块位移由 animateTo 驱动） */
  private switchTab(showSubscribed: boolean): void {
    if (this.showSubscribed === showSubscribed) {
      return;
    }
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut }, () => {
      this.showSubscribed = showSubscribed;
    });
    // 回顶目标为内容区起点（contentStartOffset 的负偏移处，首条目位于标题栏下方）；
    // 滚到 0 会把首条目顶进标题栏下方被遮挡（短列表切长列表时无法被钳制复位）
    const top = -(appState.topRect + 66 + 44 + (this.showSearchBox ? 56 : 0));
    if (this.scroller.currentOffset().yOffset !== top) {
      this.scroller.scrollTo({ xOffset: 0, yOffset: top, animation: { duration: 250, curve: Curve.EaseOut } });
    }
  }

  /** 刷新歌单列表 */
  private refreshSheets(): void {
    const rows: Array<SheetRow> = [];
    for (const sheet of musicSheet.sheets) {
      const row: SheetRow = {
        id: sheet.id,
        title: sheet.title,
        description: sheet.description,
        coverUrl: sheet.coverUrl(),
        worksNum: sheet.worksNum,
        createAt: sheet.createAt,
        isDefault: sheet.id === musicSheet.defaultSheet.id
      };
      rows.push(row);
    }
    this.sheetRows = rows;
    this.refreshStats();
  }

  /** 刷新听歌等级 / 个签 / 统计卡（歌单数、听歌时长分钟、听歌曲目） */
  private refreshStats(): void {
    this.levelInfo = listeningLevel.getLevelInfo();
    this.signature = listeningLevel.getSignature();
    this.sheetCount = musicSheet.sheets.length;
    this.listenMinutes = Math.floor(listeningLevel.getTotalSeconds() / 60);
    this.songCount = musicHistory.history.length;
  }

  /** 打开等级明示半模态 */
  private openLevelSheet(): void {
    this.showLevelSheet = true;
  }

  /** 打开个性签名编辑半模态（预填当前签名） */
  private openSignatureSheet(): void {
    this.signatureInput = this.signature;
    this.showSignatureSheet = true;
  }

  /** 保存个性签名 */
  private confirmSignature(): void {
    const value = this.signatureInput.trim();
    listeningLevel.setSignature(value);
    this.signature = value;
    this.showSignatureSheet = false;
    this.showToast('已保存');
  }

  /** 千分位格式化（等级明示区间，最大 160000） */
  private formatNum(n: number): string {
    const s: string = n.toString();
    if (s.length <= 3) {
      return s;
    }
    return s.substring(0, s.length - 3) + ',' + s.substring(s.length - 3);
  }

  /** 刷新本地歌单区块（数量 + 首曲封面） */
  private refreshLocalMusicCard(): void {
    const items = localMusicSheet.getMusicList();
    this.localMusicCount = items.length;
    this.localMusicCover = items.length > 0 ? items[0].artwork : '';
  }

  /** 播放本地音乐（从第一首开始，整列表进入播放队列） */
  private playLocalMusic(): void {
    const items = localMusicSheet.getMusicList();
    if (items.length === 0) {
      this.showToast('本地音乐为空，请先导入本地音频');
      return;
    }
    trackPlayer.playWithReplacePlayList(items[0], items).catch((_e: Object): void => {
      this.showToast('播放失败');
    });
  }

  /** 刷新云端歌单（未配置 WebDAV 时展示配置入口，不发起请求） */
  private refreshCloudPlaylists(): void {
    if (!WebDav.isConfigured()) {
      this.cloudConfigured = false;
      this.cloudPlaylists = [];
      this.cloudError = '';
      this.cloudLoading = false;
      return;
    }
    this.cloudConfigured = true;
    this.cloudLoading = true;
    this.cloudError = '';
    WebDav.listCloudPlaylists().then((list: Array<CloudPlaylistInfo>): void => {
      this.cloudLoading = false;
      this.cloudPlaylists = list;
    }).catch((e: Object): void => {
      this.cloudLoading = false;
      this.cloudPlaylists = [];
      this.cloudError = e instanceof Error ? e.message : '加载失败';
    });
  }

  /** 进入云端歌单详情页 */
  private openCloudSheet(p: CloudPlaylistInfo): void {
    CloudSheetNavParams.title = p.name;
    CloudSheetNavParams.dirPath = p.dirPath;
    NavPathUtils.push(ROUTE_CLOUD_SHEET);
  }

  private static formatDate(ts: number): string {
    if (ts <= 0) {
      return '';
    }
    const d = new Date(ts);
    const m = d.getMonth() + 1;
    const day = d.getDate();
    const mStr = m < 10 ? '0' + m.toString() : m.toString();
    const dStr = day < 10 ? '0' + day.toString() : day.toString();
    return d.getFullYear().toString() + '/' + mStr + '/' + dStr;
  }

  /** 条目副标题：共 N 首 · 创建日期 */
  private rowSubtitle(row: SheetRow): string {
    const countText = '共 ' + row.worksNum.toString() + ' 首';
    const date = MySheetsPage.formatDate(row.createAt);
    return date.length > 0 ? countText + ' · ' + date : countText;
  }

  /** 按关键词过滤歌单条目（名称/简介，不区分大小写；空关键词返回全部） */
  private displayRows(): Array<SheetRow> {
    const kw = this.searchKeyword.trim().toLowerCase();
    if (kw.length === 0) {
      return this.sheetRows;
    }
    const rows: Array<SheetRow> = [];
    for (const row of this.sheetRows) {
      if (row.title.toLowerCase().indexOf(kw) >= 0 ||
        row.description.toLowerCase().indexOf(kw) >= 0) {
        rows.push(row);
      }
    }
    return rows;
  }

  /** 按关键词过滤订阅条目（名称，不区分大小写；空关键词返回全部） */
  private displaySubscribed(): Array<SubscribedSheetRecord> {
    const kw = this.searchKeyword.trim().toLowerCase();
    if (kw.length === 0) {
      return this.subscribedItems;
    }
    const rows: Array<SubscribedSheetRecord> = [];
    for (const rec of this.subscribedItems) {
      if (rec.title.toLowerCase().indexOf(kw) >= 0) {
        rows.push(rec);
      }
    }
    return rows;
  }

  /** 订阅条目副标题：来源插件 · 共 N 首 */
  private subscribedRowSubtitle(rec: SubscribedSheetRecord): string {
    let text = rec.platform;
    if (rec.worksNum > 0) {
      text += ' · 共 ' + rec.worksNum.toString() + ' 首';
    }
    return text;
  }

  /** 进入订阅条目详情页（歌单/榜单/专辑/歌手按类型路由），并清除「有更新」标记 */
  private openSubscribedDetail(rec: SubscribedSheetRecord): void {
    if (rec.mediaType === SubscribedMediaType.ALBUM) {
      MediaDetailNavParams.pluginName = rec.platform;
      MediaDetailNavParams.album = rec.albumItem();
      MediaDetailNavParams.artist = null;
      NavPathUtils.push(ROUTE_ALBUM_DETAIL);
    } else if (rec.mediaType === SubscribedMediaType.ARTIST) {
      MediaDetailNavParams.pluginName = rec.platform;
      MediaDetailNavParams.album = null;
      MediaDetailNavParams.artist = rec.artistItem();
      NavPathUtils.push(ROUTE_ARTIST_DETAIL);
    } else {
      SheetDetailNavParams.pluginName = rec.platform;
      SheetDetailNavParams.sheet = rec.sheetItem();
      SheetDetailNavParams.isTopList = rec.mediaType === SubscribedMediaType.TOP_LIST;
      NavPathUtils.push(ROUTE_SHEET_DETAIL);
    }
    subscribedSheets.markViewed(rec.platform, rec.id);
  }

  /** 订阅条目横滑操作（左滑 分享/更新/排序/取消订阅）；批量模式下不提供 */
  private subscribedSwipeOptions(rec: SubscribedSheetRecord): HdsSwipeActionOptions | undefined {
    if (appState.isBatchMode) {
      return undefined;
    }
    const options: HdsSwipeActionOptions = {
      icons: [
        {
          icon: new SymbolGlyphModifier($r('sys.symbol.share'))
            .fontColor([Color.White]).fontSize(20),
          backgroundColor: appState.accentColor,
          onAction: (): void => {
            this.shareSubscribed(rec);
          }
        },
        {
          icon: new SymbolGlyphModifier($r('sys.symbol.arrow_clockwise'))
            .fontColor([Color.White]).fontSize(20),
          backgroundColor: appState.accentColor,
          onAction: (): void => {
            this.updateSubscribed(rec);
          }
        },
        {
          icon: new SymbolGlyphModifier($r('sys.symbol.arrow_left_arrow_right'))
            .fontColor([Color.White]).fontSize(20),
          backgroundColor: appState.accentColor,
          onAction: (): void => {
            this.editSubscribedSort(rec);
          }
        }
      ],
      deleteIconOptions: {
        onAction: (): void => {
          this.confirmUnsubscribe(rec);
        }
      }
    };
    return options;
  }

  /** 订阅类型文案（分享内容用） */
  private static mediaTypeLabel(mediaType: string): string {
    if (mediaType === SubscribedMediaType.TOP_LIST) {
      return '榜单';
    }
    if (mediaType === SubscribedMediaType.ALBUM) {
      return '专辑';
    }
    if (mediaType === SubscribedMediaType.ARTIST) {
      return '歌手';
    }
    return '歌单';
  }

  /** 分享单个订阅（文本：名称/类型/来源插件） */
  private shareSubscribed(rec: SubscribedSheetRecord): void {
    const content = '「' + rec.title + '」（' + MySheetsPage.mediaTypeLabel(rec.mediaType) +
      '）· 来源插件：' + rec.platform;
    ShareUtils.shareText(rec.title, content, (message: string): void => {
      this.showToast(message);
    });
  }

  /** 手动更新单个订阅（同步期间列表上层显示 loading，完成后气泡提示结果） */
  private updateSubscribed(rec: SubscribedSheetRecord): void {
    if (rec.mediaType === SubscribedMediaType.ARTIST) {
      this.showToast('歌手订阅暂不支持更新');
      return;
    }
    if (this.syncing) {
      this.showToast('正在同步，请稍候');
      return;
    }
    this.syncing = true;
    subscribedSheets.syncRecord(rec.platform, rec.id).then((success: boolean): void => {
      this.syncing = false;
      this.showToast(success ? '已更新「' + rec.title + '」' : '更新失败');
    }).catch((_e: Object): void => {
      this.syncing = false;
      this.showToast('更新失败');
    });
  }

  /** 订阅排序：弹「跳转排序」对话框，确认后移动并保存（按全量订阅列表顺序） */
  private editSubscribedSort(rec: SubscribedSheetRecord): void {
    const index = subscribedSheets.indexOf(rec.platform, rec.id);
    if (index < 0 || this.subscribedItems.length === 0) {
      return;
    }
    DialogManager.sortJumpValue = (index + 1).toString();
    DialogManager.sortJumpMax = this.subscribedItems.length;
    DialogManager.sortJumpConfirm = (target: number): void => {
      subscribedSheets.moveRecordTo(rec.platform, rec.id, target);
      this.showToast('已移动到第 ' + (target + 1).toString() + ' 位');
    };
    DialogManager.OpenDialog('跳转排序');
  }

  /** 取消订阅（弹窗确认，取消不移除） */
  private confirmUnsubscribe(rec: SubscribedSheetRecord): void {
    DialogManager.ConfirmDelete('确定取消订阅「' + rec.title + '」吗？', (): void => {
      subscribedSheets.unsubscribe(rec.platform, rec.id);
      this.showToast('已取消订阅');
    });
  }

  /** 展开/收起标题栏搜索框（展开时列表回顶；收起时清空关键词恢复全部） */
  private toggleSearchBox(): void {
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut }, () => {
      this.showSearchBox = !this.showSearchBox;
    });

    if (!this.showSearchBox) {
      this.searchKeyword = '';
      this.searchInput = '';
      appState.tabSearchClose = null;
      this.rebuildSubscribedSource();
      return;
    }
    // 登记收起回调：tab 页的返回手势由 Index 统一拦截，优先收起搜索框
    appState.tabSearchClose = (): void => {
      this.toggleSearchBox();
    };
    // 展开后请求焦点呼出软键盘（延时等待插槽挂载与展开过渡完成）
    const focusController = this.getUIContext().getFocusController();
    setTimeout((): void => {
      try {
        focusController.requestFocus('my_sheets_search');
      } catch (e) {
        // 组件未挂载时忽略
      }
    }, 320);
    if (this.scroller.currentOffset().yOffset !== 0) {
      this.scroller.scrollTo({ xOffset: 0, yOffset: -(appState.topRect + 66 + 44 + 56), animation: { duration: 250, curve: Curve.EaseOut } });
    }
  }

  private showToast(message: string): void {
    showUiToast(this.getUIContext(), message);
  }

  /** 读取本地保存的华为账号登录态 */
  private refreshAccount(): void {
    const info = AccountManager.loadSavedUserInfo();
    if (info !== null) {
      this.isLoggedIn = true;
      this.userName = info.displayName;
      this.avatarUrl = info.avatarUri;
    } else {
      this.isLoggedIn = false;
      this.userName = '';
      this.avatarUrl = '';
    }
  }

  /** 华为账号登录（authentication 授权获取头像昵称；Client ID 见 module.json5） */
  private async doLogin(): Promise<void> {
    if (this.loggingIn) {
      return;
    }
    this.loggingIn = true;
    try {
      const context = this.getUIContext().getHostContext() as common.Context;
      const result: AccountLoginResult = await AccountManager.login(context);
      if (result.success && result.userInfo !== undefined) {
        this.userName = result.userInfo.displayName;
        this.avatarUrl = result.userInfo.avatarUri;
        this.isLoggedIn = true;
        this.showToast('登录成功');
      } else {
        this.showToast(result.error !== undefined ? result.error : '登录失败');
      }
    } catch (e) {
      this.showToast('登录失败');
    } finally {
      this.loggingIn = false;
    }
  }

  /** 退出登录（清除本地账号信息） */
  private doLogout(): void {
    DialogManager.ConfirmDelete('确定退出当前华为账号吗？', (): void => {
      AccountManager.logout();
      this.isLoggedIn = false;
      this.userName = '';
      this.avatarUrl = '';
      this.showToast('已退出登录');
    });
  }

  /** titleBar 菜单按钮（添加 + 设置）：添加直接新建自建歌单，设置进入设置页 */
  private titleMenus(): Array<HdsNavigationMenuItemOptions> {
    // 定时关闭：从设置页搬到我的页标题栏（点击直达设置-定时关闭）
    const schedule: HdsNavigationMenuItemOptions = {
      content: {
        icon: $r('sys.symbol.hourglass'),
        label: '定时关闭',
        action: (): void => {
          NavPathUtils.push(ROUTE_SCHEDULE_CLOSE);
        }
      }
    };
    const add: HdsNavigationMenuItemOptions = {
      content: {
        icon: $r('sys.symbol.plus'),
        label: '添加',
        action: (): void => {
          // 展开添加菜单（新建歌单 / 导入歌单 / 插件导入歌单 / 导入单曲），不再直接进新建
          this.openAddMenu();
        }
      }
    };
    const settings: HdsNavigationMenuItemOptions = {
      content: {
        icon: $r('sys.symbol.gearshape'),
        label: '设置',
        action: (): void => {
          NavPathUtils.push(ROUTE_SETTINGS);
        }
      }
    };
    return [schedule, add, settings];
  }

  private openMoreMenu(): void {
    const batchItem = new MenuItemParams();
    batchItem.icon = $r('sys.symbol.arrow_clockwise');
    batchItem.label = '批量操作';
    batchItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.enterBatchMode();
      });
    };
    const sortItem = new MenuItemParams();
    sortItem.icon = $r('sys.symbol.line_3_horizontal');
    sortItem.label = '歌单排序';
    sortItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.openSortSheet()
      });
    };
    const introItem = new MenuItemParams();
    introItem.icon = $r('sys.symbol.info_circle');
    introItem.label = '歌单说明';
    introItem.onAction = (): void => {
      this.runMenuAction((): void => {
        DialogManager.OpenDialog('歌单说明');
      });
    };
    MenuUtils.Open(this.getUIContext(), MORE_ANCHOR_ID, [sortItem, batchItem, introItem], {
      placement: Placement.BottomRight,
      systemMaterial: thickImmersiveMaterial()
    });
  }

  /** 订阅 tab 菜单：订阅排序 / 批量操作 / 歌单说明 */
  private openSubscribedMenu(): void {
    const sortItem = new MenuItemParams();
    sortItem.icon = $r('sys.symbol.line_3_horizontal');
    sortItem.label = '订阅排序';
    sortItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.openSubscribedSortSheet();
      });
    };
    const batchItem = new MenuItemParams();
    batchItem.icon = $r('sys.symbol.dot_grid_2x2');
    batchItem.label = '批量操作';
    batchItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.openSubscribedBatch();
      });
    };
    const introItem = new MenuItemParams();
    introItem.icon = $r('sys.symbol.info_circle');
    introItem.label = '歌单说明';
    introItem.onAction = (): void => {
      this.runMenuAction((): void => {
        DialogManager.OpenDialog('歌单说明');
      });
    };
    MenuUtils.Open(this.getUIContext(), MORE_ANCHOR_ID, [sortItem, batchItem, introItem], {
      placement: Placement.BottomRight,
      systemMaterial: thickImmersiveMaterial()
    });
  }

  private runMenuAction(action: () => void): void {
    MenuUtils.Dismiss();
    action();
  }

  /** 进入订阅批量操作模式（空列表提示） */
  private openSubscribedBatch(): void {
    if (this.subscribedItems.length === 0) {
      this.showToast('暂无订阅歌单');
      return;
    }
    this.enterBatchMode();
  }

  /** 添加菜单：新建歌单 / 导入歌单（本地 .lxmc 文件）/ 插件导入歌单 / 导入单曲 */
  private openAddMenu(): void {
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    const newItem = new MenuItemParams();
    newItem.icon = $r('sys.symbol.plus');
    newItem.label = '新建歌单';
    newItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.openCreateSheet();
      });
    };
    const lxImportItem = new MenuItemParams();
    lxImportItem.icon = $r('sys.symbol.list_bullet');
    lxImportItem.label = '导入歌单';
    lxImportItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.pickLxmcFile();
      });
    };
    const importSheetItem = new MenuItemParams();
    importSheetItem.icon = $r('sys.symbol.square_and_arrow_down');
    importSheetItem.label = '插件导入歌单';
    importSheetItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.openImportSheet(false);
      });
    };
    const importMusicItem = new MenuItemParams();
    importMusicItem.icon = $r('sys.symbol.music');
    importMusicItem.label = '导入单曲';
    importMusicItem.onAction = (): void => {
      this.runMenuAction((): void => {
        this.openImportSheet(true);
      });
    };
    MenuUtils.Open(this.getUIContext(), ADD_ANCHOR_ID, [newItem, lxImportItem, importSheetItem, importMusicItem], {
      placement: Placement.BottomRight,
      systemMaterial: thickImmersiveMaterial()
    });
  }

  /** 导入歌单：选择本地洛雪歌单文件（.lxmc / .json） */
  private pickLxmcFile(): void {
    if (lxImportState.visible) {
      this.showToast('正在导入中，请稍候');
      return;
    }
    try {
      const documentPicker = new picker.DocumentViewPicker(ContextHolder.get());
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.lxmc', '.json'];
      documentPicker.select(options).then((uris: Array<string>) => {
        if (uris.length === 0) {
          return;
        }
        this.startLxmcImport(uris[0]);
      }).catch((_e: Object): void => {
        this.showToast('选择文件失败');
      });
    } catch (e) {
      this.showToast('无法打开文件选择器');
    }
  }

  /**
   * 洛雪歌单导入：解析 → 建歌单（很快，曲目立即可见）→ 音源匹配转后台
   * 匹配期间界面完全可用，进度在底部悬浮条（可收起 / 停止），不再挡操作。
   */
  private async startLxmcImport(uri: string): Promise<void> {
    try {
      const result = await LxmcImport.run(uri);
      this.refreshSheets();
      if (!result.ok) {
        this.showToast(result.message.length > 0 ? result.message : '导入失败');
        return;
      }
      const failed = result.failed;
      let message = '已导入 ' + result.sheetNames.length.toString() + ' 个歌单，共 ' +
        result.songCount.toString() + ' 首';
      if (failed > 0) {
        message += '；匹配成功 ' + result.matched.toString() + ' 首，' + failed.toString() + ' 首无法播放';
      } else {
        message += '；全部匹配成功';
      }
      this.showToast(message);
    } catch (e) {
      this.refreshSheets();
      this.showToast('导入失败');
    }
  }

  /** 打开新建歌单半模态 */
  private openCreateSheet(): void {
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    this.newSheetTitle = '';
    this.newSheetDesc = '';
    this.sheetCoverUri = '';
    this.sheetFormVersion += 1;
    this.sheetCoverPicked = false;
    this.showCreateSheet = true;
  }

  /** 确认新建歌单（名称必填，简介可选） */
  private confirmCreateSheet(): void {
    const title = this.newSheetTitle.trim();
    if (title.length === 0) {
      this.showToast('请输入歌单名称');
      return;
    }
    if (this.creating) {
      return;
    }
    this.creating = true;
    musicSheet.addSheet(title).then((sheetId: string): void => {
      const desc = this.newSheetDesc.trim();
      const patch = new SheetBasePatch();
      if (desc.length > 0) {
        patch.description = desc;
      }
      if (this.sheetCoverPicked) {
        patch.coverImg = this.sheetCoverUri;
      }
      if (desc.length > 0 || this.sheetCoverPicked) {
        musicSheet.updateMusicSheetBase(sheetId, patch);
      }
      this.creating = false;
      this.showCreateSheet = false;
      this.showToast('已创建歌单');
    }).catch((_e: Object): void => {
      this.creating = false;
      this.showToast('创建失败');
    });
  }

  /** 打开导入半模态：收集支持导入的已启用插件（importSingleMode 区分单曲/歌单） */
  private openImportSheet(singleMode: boolean): void {
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    const method: string = singleMode ? 'importMusicItem' : 'importMusicSheet';
    const names: Array<string> = [];
    for (const p of pluginManager.getEnabledPlugins()) {
      if (p.hasMethod(method)) {
        names.push(p.name);
      }
    }
    this.importSingleMode = singleMode;
    this.importPluginNames = names;
    this.importPluginIndex = names.length > 0 ? 0 : -1;
    if (singleMode) {
      const ids: Array<string> = [];
      const titles: Array<string> = [];
      for (const sheet of musicSheet.sheets) {
        ids.push(sheet.id);
        titles.push(sheet.title);
      }
      this.importTargetSheetIds = ids;
      this.importTargetSheetTitles = titles;
      this.importTargetIndex = ids.length > 0 ? 0 : -1;
    }
    this.importUrl = '';
    this.importing = false;
    this.showImportSheet = true;
    this.refreshImportHintFor(this.selectedImportPluginName());
  }

  /** 懒加载插件挂载完成后刷新说明文本 */
  private refreshImportHintFor(name: string): void {
    const plugin = pluginManager.getByName(name);
    if (plugin !== null && plugin.state === PluginState.Initializing) {
      plugin.ensureMounted().then((): void => {
        this.importHintRev++;
      }).catch((_e: Object): void => {
      });
    }
  }

  /** Select 选项（无可用插件时给出占位项） */
  private importSelectOptions(): Array<SelectOption> {
    const opts: Array<SelectOption> = [];
    for (const name of this.importPluginNames) {
      opts.push({ value: name });
    }
    if (opts.length === 0) {
      opts.push({ value: '暂无支持导入的插件' });
    }
    return opts;
  }

  /** Select 当前展示值 */
  private selectedImportPluginName(): string {
    if (this.importPluginIndex >= 0 && this.importPluginIndex < this.importPluginNames.length) {
      return this.importPluginNames[this.importPluginIndex];
    }
    return '暂无支持导入的插件';
  }

  /** 目标歌单 Select 选项 */
  private importTargetOptions(): Array<SelectOption> {
    const opts: Array<SelectOption> = [];
    for (const title of this.importTargetSheetTitles) {
      opts.push({ value: title });
    }
    if (opts.length === 0) {
      opts.push({ value: '暂无可加入的歌单' });
    }
    return opts;
  }

  /** 目标歌单 Select 当前展示值 */
  private selectedImportTargetName(): string {
    if (this.importTargetIndex >= 0 && this.importTargetIndex < this.importTargetSheetTitles.length) {
      return this.importTargetSheetTitles[this.importTargetIndex];
    }
    return '暂无可加入的歌单';
  }

  /** 超时时长 Select 选项 */
  private importTimeoutOptions(): Array<SelectOption> {
    const opts: Array<SelectOption> = [];
    for (const label of IMPORT_TIMEOUT_LABELS) {
      opts.push({ value: label });
    }
    return opts;
  }

  /** 超时时长 Select 当前展示值 */
  private selectedImportTimeoutLabel(): string {
    if (this.importTimeoutIndex >= 0 && this.importTimeoutIndex < IMPORT_TIMEOUT_LABELS.length) {
      return IMPORT_TIMEOUT_LABELS[this.importTimeoutIndex];
    }
    return IMPORT_TIMEOUT_LABELS[0];
  }

  /** 当前选中的超时时长（毫秒） */
  private importTimeoutMs(): number {
    if (this.importTimeoutIndex >= 0 && this.importTimeoutIndex < IMPORT_TIMEOUT_MS_OPTIONS.length) {
      return IMPORT_TIMEOUT_MS_OPTIONS[this.importTimeoutIndex];
    }
    return IMPORT_TIMEOUT_MS_OPTIONS[0];
  }

  /** 底部说明文字：与 RN 原版一致，取插件 hints（string[]），逐条 ￮ 前缀显示；未提供则不显示 */
  private importHintText(): string {
    const pluginName = this.selectedImportPluginName();
    const plugin = pluginManager.getByName(pluginName);
    if (plugin !== null && plugin.instanceInfo !== null && plugin.instanceInfo.hints !== null) {
      const arr = JsonUtil.recArray(plugin.instanceInfo.hints,
        this.importSingleMode ? 'importMusicItem' : 'importMusicSheet');
      if (arr !== null) {
        const parts: Array<string> = [];
        for (const it of arr) {
          if (typeof it === 'string' && it.length > 0) {
            parts.push('· ' + it);
          }
        }
        return parts.join('\n');
      }
    }
    return '';
  }

  /** 确认导入：歌单 → 建新歌单并写入全部歌曲；单曲 → 导入后加入所选歌单 */
  private confirmImport(): void {
    if (this.importing) {
      return;
    }
    if (this.importPluginNames.length === 0 || this.importPluginIndex < 0) {
      this.showToast('暂无支持导入的插件');
      return;
    }
    if (this.importSingleMode &&
      (this.importTargetSheetIds.length === 0 || this.importTargetIndex < 0 ||
        this.importTargetIndex >= this.importTargetSheetIds.length)) {
      this.showToast('暂无可加入的歌单');
      return;
    }
    const url = this.importUrl.trim();
    if (url.length === 0) {
      this.showToast(this.importSingleMode ? '请输入目标歌曲' : '请输入目标歌单');
      return;
    }
    const plugin = pluginManager.getByName(this.importPluginNames[this.importPluginIndex]);
    if (plugin === null) {
      this.showToast('插件不存在');
      return;
    }
    this.importing = true;
    if (this.importSingleMode) {
      const targetId = this.importTargetSheetIds[this.importTargetIndex];
      const targetTitle = this.importTargetSheetTitles[this.importTargetIndex];
      plugin.methods.importMusicItem(url).then((item: MusicItem | null): void => {
        this.importing = false;
        if (item === null) {
          this.showToast('导入歌曲失败');
          return;
        }
        musicSheet.addMusic(targetId, item).then((): void => {
          this.showImportSheet = false;
          this.showToast('已将「' + item.title + '」加入「' + targetTitle + '」');
        }).catch((_e: Object): void => {
          this.showToast('加入歌单失败');
        });
      }).catch((_e: Object): void => {
        this.importing = false;
        this.showToast('导入歌曲失败');
      });
    } else {
      plugin.methods.importMusicSheet(url, this.importTimeoutMs()).then((items: Array<MusicItem>): void => {
        if (items.length === 0) {
          this.importing = false;
          this.showToast('链接有误或目标歌单为空');
          return;
        }
        this.resolveImportTitle(plugin).then((title: string): Promise<void> => {
          return musicSheet.addSheet(title).then((sheetId: string): Promise<void> => {
            return musicSheet.addMusic(sheetId, items);
          });
        }).then((): void => {
          this.importing = false;
          this.showImportSheet = false;
          this.showToast('已导入 ' + items.length.toString() + ' 首歌曲');
        }).catch((_e: Object): void => {
          this.importing = false;
          this.showToast('创建歌单失败');
        });
      }).catch((_e: Object): void => {
        this.importing = false;
        this.showToast('导入歌单失败');
      });
    }
  }

  /** 解析导入歌单的标题：优先通过 getMusicSheetInfo 取原歌单名，失败回退「导入歌单(插件名)」 */
  private resolveImportTitle(plugin: Plugin): Promise<string> {
    const fallback = '导入歌单(' + plugin.name + ')';
    if (!plugin.hasMethod('getMusicSheetInfo')) {
      return Promise.resolve(fallback);
    }
    const query = new SheetItem();
    query.id = this.importUrl.trim();
    query.platform = plugin.name;
    query.title = this.importUrl.trim();
    return plugin.methods.getMusicSheetInfo(query, 1).then((info: SheetInfoResult | null): string => {
      if (info !== null && info.sheetItem !== null && info.sheetItem.title.trim().length > 0) {
        return info.sheetItem.title.trim();
      }
      return fallback;
    }).catch((_e: Object): string => {
      return fallback;
    });
  }

  /** 横滑操作（左滑呼出 编辑/删除；默认歌单与批量模式下不提供；排序改为长按拖动） */
  private swipeOptions(row: SheetRow): HdsSwipeActionOptions | undefined {
    if (row.isDefault || appState.isBatchMode) {
      return undefined;
    }
    const options: HdsSwipeActionOptions = {
      icons: [
        {
          icon: new SymbolGlyphModifier($r('sys.symbol.square_and_pencil'))
            .fontColor([Color.White]).fontSize(20),
          backgroundColor: appState.accentColor,
          onAction: (): void => {
            this.openEditSheet(row);
          }
        }
      ],
      deleteIconOptions: {
        onAction: (): void => {
          this.deleteSheet(row);
        }
      }
    };
    return options;
  }

  /** 歌单在当前列表中的下标（不存在返回 -1） */
  private rowIndexOf(id: string): number {
    for (let i: number = 0; i < this.sheetRows.length; i++) {
      if (this.sheetRows[i].id === id) {
        return i;
      }
    }
    return -1;
  }

  /** 开始长按拖动排序（默认歌单固定首位；搜索过滤/批量模式下不响应） */
  private beginSheetDrag(row: SheetRow): void {
    if (row.isDefault || appState.isBatchMode || this.searchKeyword.trim().length > 0) {
      return;
    }
    this.draggingSheetId = row.id;
    this.dragSheetOffset = 0;
    this.dragAccumulated = 0;
  }

  /** 长按拖动排序的手指判定：按下记点 → 原地停留 400ms 进入拖动态 → 拦截传播后按位移对调 */
  private handleRowTouch(row: SheetRow, event: TouchEvent): void {
    const touch = event.touches.length > 0 ? event.touches[0] : event.changedTouches[0];
    if (touch === undefined) {
      return;
    }
    if (event.type === TouchType.Down) {
      this.dragTouchId = touch.id;
      this.dragTouchStartY = touch.windowY;
      this.dragTouchStartX = touch.windowX;
      this.dragTouchStartAt = Date.now();
      this.dragTouchActive = false;
      return;
    }
    if (touch.id !== this.dragTouchId) {
      return;
    }
    if (event.type === TouchType.Move) {
      const dy = touch.windowY - this.dragTouchStartY;
      const dx = touch.windowX - this.dragTouchStartX;
      if (!this.dragTouchActive) {
        // 尚未进入拖动态：位移超出容忍范围即判定为滚动/横滑，放弃本次长按
        if (Math.abs(dy) > 8 || Math.abs(dx) > 12) {
          this.dragTouchId = -1;
          return;
        }
        if (Date.now() - this.dragTouchStartAt < 400) {
          return;
        }
        this.beginSheetDrag(row);
        if (this.draggingSheetId.length === 0) {
          // 该行不可拖动（默认歌单 / 批量模式 / 搜索过滤）
          this.dragTouchId = -1;
          return;
        }
        this.dragTouchActive = true;
        // 以进入拖动态的位置为位移零点
        this.dragTouchStartY = touch.windowY;
        this.dragTouchStartX = touch.windowX;
      }
      // 拖动态：拦截传播避免列表滚动，按位移对调
      event.stopPropagation();
      this.updateSheetDragByDelta(row, touch.windowY - this.dragTouchStartY);
      return;
    }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      if (this.dragTouchActive) {
        event.stopPropagation();
        this.finishSheetDrag();
      }
      this.dragTouchId = -1;
      this.dragTouchActive = false;
    }
  }

  /** 拖动中：以位移 dy（vp，相对进入拖动态的位置）越过一个行高即与相邻歌单对调（默认歌单占首位，不可被顶下去） */
  private updateSheetDragByDelta(row: SheetRow, dy: number): void {
    if (this.draggingSheetId !== row.id) {
      return;
    }
    this.dragSheetOffset = dy - this.dragAccumulated;
    let moved = true;
    while (moved) {
      moved = false;
      const idx = this.rowIndexOf(row.id);
      if (idx < 0) {
        return;
      }
      const next = this.sheetRows.slice();
      if (this.dragSheetOffset > SHEET_ROW_HEIGHT && idx < next.length - 1) {
        const tmp = next[idx];
        next[idx] = next[idx + 1];
        next[idx + 1] = tmp;
        this.sheetRows = next;
        this.dragAccumulated += SHEET_ROW_HEIGHT;
        this.dragSheetOffset -= SHEET_ROW_HEIGHT;
        moved = true;
      } else if (this.dragSheetOffset < -SHEET_ROW_HEIGHT && idx > 1) {
        const tmp = next[idx];
        next[idx] = next[idx - 1];
        next[idx - 1] = tmp;
        this.sheetRows = next;
        this.dragAccumulated -= SHEET_ROW_HEIGHT;
        this.dragSheetOffset += SHEET_ROW_HEIGHT;
        moved = true;
      }
    }
  }

  /** 结束拖动：按当前顺序落盘并复位拖动状态 */
  private finishSheetDrag(): void {
    if (this.draggingSheetId.length === 0) {
      return;
    }
    this.draggingSheetId = '';
    this.dragSheetOffset = 0;
    this.dragAccumulated = 0;
    this.dragEndAt = Date.now();
    const ids: Array<string> = [];
    for (const r of this.sheetRows) {
      ids.push(r.id);
    }
    musicSheet.setSheetOrder(ids);
  }

    /** 按 id 查歌单实体 */
  private sheetById(id: string): SheetItem | null {
    for (const sheet of musicSheet.sheets) {
      if (sheet.id === id) {
        return sheet;
      }
    }
    return null;
  }

  /** 左滑分享单个歌单（可导入的 json 文件，接收端 MusicFreeOH 打开后自动导入） */
  private shareRowSheet(row: SheetRow): void {
    const sheet = this.sheetById(row.id);
    if (sheet === null) {
      return;
    }
    ShareUtils.shareSheets(sheet.title, [sheet], (message: string): void => {
      this.showToast(message);
    });
  }

  /** 打开编辑歌单半模态（预填当前名称/简介/封面） */
  private openEditSheet(row: SheetRow): void {
    this.editSheetId = row.id;
    this.editSheetTitle = row.title;
    this.editSheetDesc = row.description;
    this.sheetCoverUri = row.coverUrl;
    this.sheetFormVersion += 1;
    this.sheetCoverPicked = false;
    this.showEditSheet = true;
  }

  /** 选择歌单封面（图片选择器 → 拷贝到沙箱，避免选择器临时授权失效后封面丢失） */
  private async pickSheetCover(): Promise<void> {
    if (this.pickingSheetCover) {
      return;
    }
    this.pickingSheetCover = true;
    const version: number = this.sheetFormVersion;
    try {
      const photoPicker = new photoAccessHelper.PhotoViewPicker();
      const selectOptions = new photoAccessHelper.PhotoSelectOptions();
      selectOptions.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      selectOptions.maxSelectNumber = 1;
      const result = await photoPicker.select(selectOptions);
      if (result.photoUris.length === 0) {
        return;
      }
      const destDir = PathConst.dataPath + 'sheetCover/';
      if (!await fs.access(destDir)) {
        await fs.mkdir(destDir, true);
      }
      const destPath = destDir + 'sheet_' + Date.now().toString() + '.jpg';
      const src: fs.File = await fs.open(result.photoUris[0], fs.OpenMode.READ_ONLY);
      try {
        const dst: fs.File = await fs.open(destPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
        try {
          await fs.copyFile(src.fd, dst.fd);
        } finally {
          try {
            await fs.close(dst);
          } catch (e) {
            // 忽略关闭错误，保留原始异常。
          }
        }
      } finally {
        try {
          await fs.close(src);
        } catch (e) {
          // 忽略关闭错误，保留原始异常。
        }
      }
      // 拷贝期间可能已关闭表单并打开另一张歌单。
      if (version !== this.sheetFormVersion) {
        return;
      }
      this.sheetCoverUri = fileUri.getUriFromPath(destPath);
      this.sheetCoverPicked = true;
    } catch (e) {
      // 用户取消选择或拷贝失败：保持原有封面
    } finally {
      this.pickingSheetCover = false;
    }
  }

  /** 确认保存歌单编辑（名称+简介+封面） */
  private confirmEditSheet(): void {
    const title = this.editSheetTitle.trim();
    if (title.length === 0) {
      this.showToast('请输入歌单名称');
      return;
    }
    const patch = new SheetBasePatch();
    patch.title = title;
    patch.description = this.editSheetDesc.trim();
    if (this.sheetCoverPicked) {
      patch.coverImg = this.sheetCoverUri;
    }
    musicSheet.updateMusicSheetBase(this.editSheetId, patch);
    this.showEditSheet = false;
    this.showToast('已保存');
  }

  /** 删除歌单条目（弹窗确认，取消不删除） */
  private deleteSheet(row: SheetRow): void {
    if (row.isDefault) {
      this.showToast('默认歌单无法删除');
      return;
    }
    DialogManager.ConfirmDelete('确定删除歌单「' + row.title + '」吗？', (): void => {
      musicSheet.removeSheet(row.id);
      this.showToast('已删除「' + row.title + '」');
    });
  }

  /** 收集可排序歌单 id（排除默认歌单，保持当前顺序） */
  private collectSortableSheetIds(): Array<string> {
    const ids: Array<string> = [];
    for (const sheet of musicSheet.sheets) {
      if (sheet.id !== musicSheet.defaultSheet.id) {
        ids.push(sheet.id);
      }
    }
    return ids;
  }

  /** 歌单排序标题（按 id 查找） */
  private sortSheetTitle(id: string): string {
    for (const sheet of musicSheet.sheets) {
      if (sheet.id === id) {
        return sheet.title;
      }
    }
    return '';
  }

  /** 打开歌单排序半模态 */
  private openSortSheet(): void {
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    const ids = this.collectSortableSheetIds();
    if (ids.length === 0) {
      this.showToast('暂无可排序的歌单');
      return;
    }
    this.sortSheetIds = ids;
    this.showSortSheet = true;
  }

  private moveSortItem(index: number, delta: number): void {
    const target = index + delta;
    if (index < 0 || index >= this.sortSheetIds.length || target < 0 || target >= this.sortSheetIds.length) {
      return;
    }
    const ids = this.sortSheetIds.slice();
    const tmp = ids[index];
    ids[index] = ids[target];
    ids[target] = tmp;
    this.sortSheetIds = ids;
  }

  /** 打开「跳转排序」弹窗：将当前条目直接移动到输入的序号位置 */
  private openSortJump(index: number): void {
    DialogManager.sortJumpValue = (index + 1).toString();
    DialogManager.sortJumpMax = this.sortSheetIds.length;
    DialogManager.sortJumpConfirm = (target: number): void => {
      this.moveSortItemTo(index, target);
    };
    DialogManager.OpenDialog('跳转排序');
  }

  /** 将排序条目从 from 移动到 to（0 基索引） */
  private moveSortItemTo(from: number, to: number): void {
    if (from === to || from < 0 || from >= this.sortSheetIds.length ||
      to < 0 || to >= this.sortSheetIds.length) {
      return;
    }
    const ids = this.sortSheetIds.slice();
    const item = ids.splice(from, 1)[0];
    ids.splice(to, 0, item);
    this.sortSheetIds = ids;
    this.showToast('已移动到第 ' + (to + 1).toString() + ' 位');
  }

  private saveSortOrder(): void {
    musicSheet.setSheetOrder(this.sortSheetIds);
    this.showSortSheet = false;
    this.showToast('歌单排序已保存');
  }

  /** 行内排序：弹「跳转排序」对话框，确认后直接改序并保存 */
  private editRowSort(row: SheetRow): void {
    const ids = this.collectSortableSheetIds();
    const index = ids.indexOf(row.id);
    if (index < 0) {
      this.showToast('默认歌单不支持排序');
      return;
    }
    this.sortSheetIds = ids;
    DialogManager.sortJumpValue = (index + 1).toString();
    DialogManager.sortJumpMax = ids.length;
    DialogManager.sortJumpConfirm = (target: number): void => {
      this.moveSortItemTo(index, target);
      this.saveSortOrder();
    };
    DialogManager.OpenDialog('跳转排序');
  }

  /** 打开订阅排序半模态 */
  private openSubscribedSortSheet(): void {
    if (appState.isBatchMode) {
      this.exitBatchMode();
    }
    if (this.subscribedItems.length === 0) {
      this.showToast('暂无可排序的订阅');
      return;
    }
    const keys: Array<string> = [];
    for (const rec of this.subscribedItems) {
      keys.push(this.subscribedKey(rec));
    }
    this.subscribedSortKeys = keys;
    this.showSubscribedSortSheet = true;
  }

  /** 订阅排序条目标题（按勾选键查找） */
  private subscribedSortTitle(key: string): string {
    for (const rec of this.subscribedItems) {
      if (this.subscribedKey(rec) === key) {
        return rec.title;
      }
    }
    return '';
  }

  private moveSubscribedSortItem(index: number, delta: number): void {
    const target = index + delta;
    if (index < 0 || index >= this.subscribedSortKeys.length ||
      target < 0 || target >= this.subscribedSortKeys.length) {
      return;
    }
    const keys = this.subscribedSortKeys.slice();
    const tmp = keys[index];
    keys[index] = keys[target];
    keys[target] = tmp;
    this.subscribedSortKeys = keys;
  }

  /** 打开订阅「跳转排序」弹窗：将当前条目直接移动到输入的序号位置 */
  private openSubscribedSortJump(index: number): void {
    DialogManager.sortJumpValue = (index + 1).toString();
    DialogManager.sortJumpMax = this.subscribedSortKeys.length;
    DialogManager.sortJumpConfirm = (target: number): void => {
      this.moveSubscribedSortItemTo(index, target);
    };
    DialogManager.OpenDialog('跳转排序');
  }

  /** 将订阅排序条目从 from 移动到 to（0 基索引） */
  private moveSubscribedSortItemTo(from: number, to: number): void {
    if (from === to || from < 0 || from >= this.subscribedSortKeys.length ||
      to < 0 || to >= this.subscribedSortKeys.length) {
      return;
    }
    const keys = this.subscribedSortKeys.slice();
    const item = keys.splice(from, 1)[0];
    keys.splice(to, 0, item);
    this.subscribedSortKeys = keys;
    this.showToast('已移动到第 ' + (to + 1).toString() + ' 位');
  }

  private saveSubscribedSortOrder(): void {
    subscribedSheets.setOrder(this.subscribedSortKeys);
    this.showSubscribedSortSheet = false;
    this.showToast('订阅排序已保存');
  }

  /** 进入批量模式（全局状态：隐藏 tab 栏、返回键退出；显式动画包裹避免突兀） */
  private enterBatchMode(): void {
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
  private isSelected(row: SheetRow): boolean {
    return this.batchSelected.indexOf(row.id) !== -1;
  }

  /** 批量模式下点击行：切换勾选状态（默认歌单不可选） */
  private toggleBatchSelect(row: SheetRow): void {
    if (row.isDefault) {
      this.showToast('默认歌单不支持批量操作');
      return;
    }
    const next = this.batchSelected.slice();
    const idx = next.indexOf(row.id);
    if (idx === -1) {
      next.push(row.id);
    } else {
      next.splice(idx, 1);
    }
    this.batchSelected = next;
  }

  /** 全选/取消全选（不含默认歌单） */
  private toggleSelectAll(): void {
    const all: Array<string> = [];
    for (const row of this.sheetRows) {
      if (!row.isDefault) {
        all.push(row.id);
      }
    }
    this.batchSelected = this.batchSelected.length === all.length ? [] : all;
  }

  /** 订阅条目勾选键（platform_id） */
  private subscribedKey(rec: SubscribedSheetRecord): string {
    return rec.platform + '_' + rec.id;
  }

  /** 订阅条目是否被勾选 */
  private isSubscribedSelected(rec: SubscribedSheetRecord): boolean {
    return this.batchSelected.indexOf(this.subscribedKey(rec)) !== -1;
  }

  /** 批量模式下点击订阅条目：切换勾选状态 */
  private toggleSubscribedSelect(rec: SubscribedSheetRecord): void {
    const key = this.subscribedKey(rec);
    const next = this.batchSelected.slice();
    const idx = next.indexOf(key);
    if (idx === -1) {
      next.push(key);
    } else {
      next.splice(idx, 1);
    }
    this.batchSelected = next;
  }

  /** 订阅 tab 全选/取消全选（按全量订阅列表） */
  private toggleSelectAllSubscribed(): void {
    if (this.subscribedItems.length > 0 && this.batchSelected.length === this.subscribedItems.length) {
      this.batchSelected = [];
      return;
    }
    const keys: Array<string> = [];
    for (const rec of this.subscribedItems) {
      keys.push(this.subscribedKey(rec));
    }
    this.batchSelected = keys;
  }

  /** 勾选的订阅记录列表 */
  private selectedSubscribedRecords(): Array<SubscribedSheetRecord> {
    const result: Array<SubscribedSheetRecord> = [];
    for (const key of this.batchSelected) {
      for (const rec of this.subscribedItems) {
        if (this.subscribedKey(rec) === key) {
          result.push(rec);
          break;
        }
      }
    }
    return result;
  }

  /** 批量更新选中订阅（逐条拉取源端对比；歌手订阅/插件不可用计入失败；同步期间列表上层显示 loading） */
  private async batchUpdateSubscribed(): Promise<void> {
    const recs = this.selectedSubscribedRecords();
    if (recs.length === 0) {
      this.showToast('请先勾选订阅');
      return;
    }
    if (this.batchUpdating) {
      this.showToast('正在更新，请稍候');
      return;
    }
    this.batchUpdating = true;
    this.syncing = true;
    let ok = 0;
    try {
      for (const rec of recs) {
        const success = await subscribedSheets.syncRecord(rec.platform, rec.id);
        if (success) {
          ok++;
        }
      }
    } catch (_e) {
      // 中途异常时保留已更新计数，最终统一气泡提示
    }
    this.batchUpdating = false;
    this.syncing = false;
    this.showToast('已更新 ' + ok.toString() + '/' + recs.length.toString() + ' 个订阅');
  }

  /** 批量分享选中订阅（文本清单：名称/类型/来源插件） */
  private batchShareSubscribed(): void {
    const recs = this.selectedSubscribedRecords();
    if (recs.length === 0) {
      this.showToast('请先勾选订阅');
      return;
    }
    const lines: Array<string> = [];
    for (const rec of recs) {
      lines.push('「' + rec.title + '」（' + MySheetsPage.mediaTypeLabel(rec.mediaType) +
        '）· 来源插件：' + rec.platform);
    }
    const title = recs.length === 1 ? recs[0].title : '订阅分享（' + recs.length.toString() + ' 个）';
    ShareUtils.shareText(title, lines.join('\n'), (message: string): void => {
      this.showToast(message);
    });
  }

  /** 批量取消订阅（弹窗确认，取消不删除） */
  private batchDeleteSubscribed(): void {
    const recs = this.selectedSubscribedRecords();
    if (recs.length === 0) {
      this.showToast('请先勾选订阅');
      return;
    }
    DialogManager.ConfirmDelete('确定取消订阅选中的 ' + recs.length.toString() + ' 个订阅吗？', (): void => {
      for (const rec of recs) {
        subscribedSheets.unsubscribe(rec.platform, rec.id);
      }
      this.exitBatchMode();
      this.showToast('已取消订阅 ' + recs.length.toString() + ' 个');
    });
  }

  /** 批量操作按钮文案（全部勾选后「全选」切换为「取消全选」；订阅 tab 为 全选/更新/分享/删除） */
  private batchButtonLabels(): Array<string> {
    if (this.showSubscribed) {
      const allSelected = this.subscribedItems.length > 0 &&
        this.batchSelected.length === this.subscribedItems.length;
      return [allSelected ? '取消全选' : '全选', this.batchUpdating ? '更新中…' : '更新', '分享', '删除'];
    }
    let selectable = 0;
    for (const row of this.sheetRows) {
      if (!row.isDefault) {
        selectable++;
      }
    }
    const allSelected = selectable > 0 && this.batchSelected.length === selectable;
    return [allSelected ? '取消全选' : '全选', '分享', '删除'];
  }

  /** 勾选的歌单实体列表 */
  private selectedSheets(): Array<SheetItem> {
    const result: Array<SheetItem> = [];
    for (const id of this.batchSelected) {
      for (const sheet of musicSheet.sheets) {
        if (sheet.id === id) {
          result.push(sheet);
          break;
        }
      }
    }
    return result;
  }

  /** 批量分享：系统分享面板分享选中歌单的曲目清单文本 */
  private batchShare(): void {
    const sheets = this.selectedSheets();
    if (sheets.length === 0) {
      this.showToast('请先勾选歌单');
      return;
    }
    const parts: Array<string> = [];
    for (const sheet of sheets) {
      const lines: Array<string> = ['「' + sheet.title + '」共 ' + sheet.worksNum.toString() + ' 首'];
      const list = musicSheet.getMusicList(sheet.id);
      for (let i = 0; i < list.length; i++) {
        lines.push((i + 1).toString() + '. ' + list[i].title + ' - ' + list[i].artist);
      }
      parts.push(lines.join('\n'));
    }
    const title = sheets.length === 1 ? sheets[0].title : '歌单曲目清单（' + sheets.length.toString() + ' 个歌单）';
    ShareUtils.shareText(title, parts.join('\n\n'), (message: string): void => {
      this.showToast(message);
    });
  }

  /** 批量分享选中歌单（可导入的 json 文件，接收端 MusicFreeOH 打开后自动导入；多歌单合并为一个文件） */
  private batchShareSheets(): void {
    const sheets = this.selectedSheets();
    if (sheets.length === 0) {
      this.showToast('请先勾选歌单');
      return;
    }
    const title = sheets.length === 1 ? sheets[0].title : '歌单分享（' + sheets.length.toString() + ' 个歌单）';
    ShareUtils.shareSheets(title, sheets, (message: string): void => {
      this.showToast(message);
    });
  }

  /** 批量删除选中歌单（弹窗确认，取消不删除） */
  private batchDelete(): void {
    const sheets = this.selectedSheets();
    if (sheets.length === 0) {
      this.showToast('请先勾选歌单');
      return;
    }
    DialogManager.ConfirmDelete('确定删除选中的 ' + sheets.length.toString() + ' 个歌单吗？', (): void => {
      let ok = 0;
      for (const sheet of sheets) {
        musicSheet.removeSheet(sheet.id);
        ok++;
      }
      this.exitBatchMode();
      this.refreshSheets();
      this.showToast('已删除 ' + ok.toString() + ' 个歌单');
    });
  }

  /** 进入歌单详情页（本地歌单模式） */
  private openSheetDetail(row: SheetRow): void {
    let target: SheetItem | null = null;
    for (const sheet of musicSheet.sheets) {
      if (sheet.id === row.id) {
        target = sheet;
        break;
      }
    }
    if (target === null) {
      return;
    }
    SheetDetailNavParams.pluginName = target.platform;
    SheetDetailNavParams.sheet = target;
    SheetDetailNavParams.isTopList = false;
    NavPathUtils.push(ROUTE_SHEET_DETAIL);
  }

  build() {
    CommonNav({
      titleBarOp: titleBarOf($r('app.string.tab_my_sheets'), undefined, this.titleMenus()),
      isHideBackButton: true,
      embedded: true,
      scroller: this.scroller,
      doubleTapToTop: true,
      scrollToTopYOffset: ScrollToTopYOffset()
    }) {
      Stack({ alignContent: Alignment.Top }) {
        List({ scroller: this.scroller, space: 0 }) {
          // 账号 + 听歌统计合并卡（渐变底，点击统计区进入音迹页）
          ListItem() {
            this.ProfileCardBuilder()
          }

          // 自建歌单区块（题头 + 歌单项同属一张卡片：块状）
          ListItem() {
            this.SectionHeaderBuilder('自建歌单', this.sheetRows.length)
          }
          if (this.sheetRows.length > 0) {
            // 我的歌单列表（ForEach 按 id 复用：长按拖动排序时条目随数据整体位移而非重建，手势不中断）
            // 卡片圆角置 0 + 同色卡背景，与题头/尾卡拼合为整块
            ForEach(this.displayRows(), (row: SheetRow, index: number) => {
              HdsListItem({
                customItemBuilder: (): void => {
                  this.SheetRowBuilder(row);
                },
                swipeActionOptions: this.swipeOptions(row)
              })
            }, (row: SheetRow, index: number) => row.id + '_' + row.title +
              '_' + row.coverUrl + '_' + row.worksNum.toString() +
              (appState.isBatchMode && this.isSelected(row) ? '_sel' : '') +
              '_' + appState.swipeResetTick.toString())
            // 块尾：补足底部圆角
            ListItem() {
              this.SectionFooterBuilder()
            }
          } else {
            ListItem() {
              this.SectionEmptyBuilder('暂无歌单，点击右上角「添加」新建歌单')
            }
          }

          // 订阅歌单区块（题头 + 订阅条目同属一张卡片：块状，样式同自建歌单）
          ListItem() {
            this.SectionHeaderBuilder('订阅歌单', this.subscribedItems.length)
          }
          if (this.subscribedItems.length > 0) {
            ForEach(this.displaySubscribed(), (rec: SubscribedSheetRecord, index: number) => {
              HdsListItem({
                customItemBuilder: (): void => {
                  this.SubscribedRowBuilder(rec);
                },
                swipeActionOptions: this.subscribedSwipeOptions(rec)
              })
            }, (rec: SubscribedSheetRecord, index: number) => 'sub_' + rec.platform + '_' + rec.id +
              '_' + appState.swipeResetTick.toString())
            // 块尾：补足底部圆角
            ListItem() {
              this.SectionFooterBuilder()
            }
          } else {
            ListItem() {
              this.SectionEmptyBuilder('暂无订阅，在歌单 / 专辑 / 歌手详情页点击订阅')
            }
          }

          // 本地歌单区块：单行入口卡（题头 + 封面/标题/数量/播放按钮/箭头）
          ListItem() {
            this.LocalMusicSectionBuilder()
          }

          // 云端歌单区块（题头 + 单行入口，登录华为账号后可同步）
          ListItem() {
            this.CloudMusicSectionBuilder()
          }
        }
        .ListStyle(0)
        .onScrollFrameBegin((offset: number) => {
          // 长按拖动排序进行中：锁定列表滚动，页面其余位置保持固定
          if (this.dragTouchActive) {
            return { offsetRemain: 0 };
          }
          BarScrollHelper.notifyScrollDelta(this.getUIContext(), offset)
          return { offsetRemain: offset }
        })
        .bindSheet(!!this.showCreateSheet, this.SheetMetaFormBuilder(true), {
          scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
          dragBar: true, preferType: sheetPreferType(),
          onWillDisappear: () => {
            this.showCreateSheet = false;
            appState.isForegroundBlur = false
          },
          onWillAppear: () => {
            appState.isForegroundBlur = true
          }
        })

        // 批量模式底栏（UI 同歌单详情页）：已选行 + 全选 / 分享 / 删除
        if (appState.isBatchMode) {
          CommonBlur({ heightValue: appState.bottomRect + 94 }).position({ bottom: 0 })
            .transition(TransitionEffect.OPACITY)

          Column({ space: 10 }) {
            Row() {
              Text('已选 ' + this.batchSelected.length.toString() + (this.showSubscribed ? ' 个订阅' : ' 个歌单'))
                .fontSize(13)
                .fontColor($r('sys.color.font_secondary'))
              Blank()
              Text('取消')
                .fontSize(16)
                .fontColor($r('sys.color.font_secondary'))
                .onClick(() => {
                  this.exitBatchMode();
                })
            }
            .width('100%')

            Row({ space: 8 }) {
              ForEach(this.batchButtonLabels(), (v: string, i: number) => {
                Button(v)
                  .layoutWeight(1)
                  .height(36)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .borderRadius(10)
                  .padding({ left: 2, right: 2 })
                  .backgroundColor($r('sys.color.comp_background_tertiary'))
                  .fontColor($r('sys.color.font_primary'))
                  .onClick(() => {
                    if (this.showSubscribed) {
                      if (i === 0) {// 全选/取消全选
                        this.toggleSelectAllSubscribed();
                      } else if (i === 1) {// 更新
                        this.batchUpdateSubscribed();
                      } else if (i === 2) {// 分享
                        this.batchShareSubscribed();
                      } else {// 删除
                        this.batchDeleteSubscribed();
                      }
                    } else {
                      if (i === 0) {// 全选/取消全选
                        this.toggleSelectAll();
                      } else if (i === 1) {// 分享
                        this.batchShareSheets();
                      } else {// 删除
                        this.batchDelete();
                      }
                    }
                  })
              }, (v: string, i: number) => v + '_' + i.toString())
            }
            .width('100%')
          }
          .width('100%')
          .position({ bottom: 0 })
          .padding({ top: 14, left: 16, right: 16, bottom: appState.bottomRect + 12 })
          .transition(TransitionEffect.OPACITY)
        }

        // 订阅同步 loading 遮罩（同步期间叠加在列表上层，阻断误操作）
        if (this.showSubscribed && this.syncing) {
          Column({ space: 10 }) {
            CommonLoading({ sizeValue: 36, loadColor: Color.White })
            Text('同步中…')
              .fontSize(13)
              .fontColor(Color.White)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor('#66000000')
          .transition(TransitionEffect.OPACITY)
        }

        // 洛雪歌单导入 / 音源匹配进度条（后台任务，只占底部一张小卡片，不阻断页面操作）
        LxImportBar()

        // 编辑歌单半模态锚点（独立节点挂载半模态，不与新建歌单 sheet 共用宿主）
        Column()
          .width('100%')
          .height(0)
          .bindSheet(!!this.showEditSheet, this.SheetMetaFormBuilder(false), {
            scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
            dragBar: true, preferType: sheetPreferType(),
            onWillDisappear: () => {
              this.showEditSheet = false;
              appState.isForegroundBlur = false
            },
            onWillAppear: () => {
              appState.isForegroundBlur = true
            }
          })

        // 歌单排序半模态锚点（独立节点挂载半模态，不与新建/编辑 sheet 共用宿主）
        Column()
          .width('100%')
          .height(0)
          .bindSheet(!!this.showSortSheet, this.SortListSheetBuilder(true), {
            scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
            dragBar: true, preferType: sheetPreferType(),
            onWillDisappear: () => {
              this.showSortSheet = false;
              appState.isForegroundBlur = false
            },
            onWillAppear: () => {
              appState.isForegroundBlur = true
            }
          })

        // 订阅排序半模态锚点（独立节点挂载半模态）
        Column()
          .width('100%')
          .height(0)
          .bindSheet(!!this.showSubscribedSortSheet, this.SortListSheetBuilder(false), {
            scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
            dragBar: true, preferType: sheetPreferType(),
            onWillDisappear: () => {
              this.showSubscribedSortSheet = false;
              appState.isForegroundBlur = false
            },
            onWillAppear: () => {
              appState.isForegroundBlur = true
            }
          })

        // 等级明示半模态锚点（独立节点挂载半模态）
        Column()
          .width('100%')
          .height(0)
          .bindSheet(!!this.showLevelSheet, this.LevelGuideSheetBuilder(), {
            scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
            dragBar: true, preferType: sheetPreferType(),
            onWillDisappear: () => {
              this.showLevelSheet = false;
              appState.isForegroundBlur = false
            },
            onWillAppear: () => {
              appState.isForegroundBlur = true
            }
          })

        // 个性签名编辑半模态锚点（独立节点挂载半模态）
        Column()
          .width('100%')
          .height(0)
          .bindSheet(!!this.showSignatureSheet, this.SignatureEditSheetBuilder(), {
            scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [240],
            dragBar: true, preferType: sheetPreferType(),
            onWillDisappear: () => {
              this.showSignatureSheet = false;
              appState.isForegroundBlur = false
            },
            onWillAppear: () => {
              appState.isForegroundBlur = true
            }
          })

        // 添加菜单锚点（标题栏下方右上角，菜单在锚点处弹出；导入半模态挂载于此）
        Row() {
          Column()
            .id(ADD_ANCHOR_ID)
            .width(24)
            .height(24)
          Column()
            .id(MORE_ANCHOR_ID)
            .width(24)
            .height(24)
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .padding({ right: 16 })
        .margin({ top: appState.topRect + 20 })
        .bindSheet(!!this.showImportSheet, this.ImportSheetBuilder(), {
          scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
          dragBar: true, preferType: sheetPreferType(),
          onWillDisappear: () => {
            this.showImportSheet = false;
            appState.isForegroundBlur = false
          },
          onWillAppear: () => {
            appState.isForegroundBlur = true
          }
        })
      }
      .width('100%')
      .height('100%')
    }
  }

  /** 歌单条目行（卡片样式；长按后上下拖动排序，左滑呼出 编辑/删除，点击进入详情） */
  @Builder
  SheetRowBuilder(row: SheetRow) {
    Column() {
      Row({ space: 12 }) {
        // 批量模式：勾选圈
        if (appState.isBatchMode) {
          SymbolGlyph(this.isSelected(row) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
            .fontSize(24)
            .fontColor([this.isSelected(row) ? appState.accentColor : $r('sys.color.icon_tertiary')])
            .transition(TransitionEffect.OPACITY)
        }
        // 封面：有图用 Image，无图用歌单占位图标
        if (row.coverUrl.length > 0) {
          Image(ArtworkCache.resolve(row.coverUrl))
            .width(40)
            .height(40)
            .borderRadius(10)
            .objectFit(ImageFit.Cover)
            .alt($r('app.media.altImage'))
            .draggable(false)
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.music_note_list'))
              .fontSize(20)
              .fontColor([$r('sys.color.icon_secondary')])
          }
          .width(40)
          .height(40)
          .borderRadius(10)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .justifyContent(FlexAlign.Center)
        }

        Column({ space: 2 }) {
          Text(row.title)
            .fontSize(15)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.rowSubtitle(row))
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        if (!appState.isBatchMode) {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(16)
            .fontColor([$r('sys.color.icon_tertiary')])
            .transition(TransitionEffect.OPACITY)
        }
      }
      .width('100%')
      .height(56)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(cardBgColor())
    // 拖动中的卡片跟随手指并浮起（同一时刻仅一条为拖动态）
    .offset({ y: this.draggingSheetId === row.id ? this.dragSheetOffset : 0 })
    .zIndex(this.draggingSheetId === row.id ? 10 : 0)
    .scale({ x: this.draggingSheetId === row.id ? 1.02 : 1, y: this.draggingSheetId === row.id ? 1.02 : 1 })
    .shadow({
      radius: this.draggingSheetId === row.id ? 8 : 0,
      color: this.draggingSheetId === row.id ? '#33000000' : Color.Transparent,
      offsetY: this.draggingSheetId === row.id ? 6 : 0
    })
    .animation({ duration: 200, curve: Curve.EaseOut })
    // 长按后拖动排序：手势由 onTouch 自行判定（长按判定走拖动态后拦截传播，避免与列表滚动/横滑抢手势）
    .onTouch((event: TouchEvent) => {
      this.handleRowTouch(row, event);
    })
    .onClick(() => {
      // 拖动松手后短暂抑制点击，避免误入详情页
      if (Date.now() - this.dragEndAt < 300) {
        return;
      }
      if (appState.isBatchMode) {
        this.toggleBatchSelect(row);
      } else {
        this.openSheetDetail(row);
      }
    })
  }

  /**
   * 账号 + 听歌统计合并卡（无自带渐变底：改用全局背景渐变，卡片本身透明，与背景融为一体）
   * 上半部：头像 + 昵称/LV 徽章 + 经验条 + 个性签名 + 登录/退出；
   * 下半部：三项统计（歌单数 / 听歌时长 / 听歌曲目），点击进入音迹页。
   */
  @Builder
  ProfileCardBuilder() {
    Stack({ alignContent: Alignment.TopEnd }) {
      // 波形水印
      SymbolGlyph($r('sys.symbol.waveform'))
        .fontSize(96)
        .fontColor([appState.accentColor])
        .opacity(0.07)
        .offset({ x: 30, y: 14 })

      Column({ space: 12 }) {
        Row({ space: 16 }) {
          // 头像：已登录且有头像用网络图片，否则用默认图标；未登录右下角引导角标
          Stack() {
            if (this.isLoggedIn && this.avatarUrl.length > 0) {
              Image(this.avatarUrl)
                .width(72)
                .height(72)
                .borderRadius(36)
                .objectFit(ImageFit.Cover)
                .draggable(false)
            } else {
              Row() {
                SymbolGlyph($r('sys.symbol.person'))
                  .fontSize(44)
                  .fontColor([$r('sys.color.icon_secondary')])
              }
              .width(72)
              .height(72)
              .borderRadius(36)
              .backgroundColor($r('sys.color.comp_background_tertiary'))
              .justifyContent(FlexAlign.Center)
            }

            if (!this.isLoggedIn) {
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_right'))
                  .fontSize(12)
                  .fontColor([Color.White])
              }
              .width(20)
              .height(20)
              .borderRadius(10)
              .backgroundColor(appState.accentColor)
              .justifyContent(FlexAlign.Center)
              .position({ x: 52, y: 52 })
            }
          }
          .flexShrink(0)

          // 昵称 + LV 徽章 / 经验条 / 个性签名（登录中显示进度）
          Column({ space: 6 }) {
            if (this.loggingIn) {
              Row({ space: 6 }) {
                LoadingProgress()
                  .width(16)
                  .height(16)
                  .color(appState.accentColor)
                Text('登录中...')
                  .fontSize(16)
                  .fontColor($r('sys.color.font_secondary'))
              }
            } else {
              Row({ space: 8 }) {
                Text(this.isLoggedIn ? this.userName : '华为账号')
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('sys.color.font_primary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .flexShrink(1)
                // LV 等级徽章：区段色均为浅/中亮度，黑色文字保证对比度；点击查看等级明示
                Text('LV' + this.levelInfo.level.toString())
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(LEVEL_TEXT_COLOR)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .backgroundColor(getLevelColor(this.levelInfo.level))
                  .borderRadius(10)
                  .onClick(() => {
                    this.openLevelSheet();
                  })
              }
              .width('100%')

              // 经验条：本等级已听分钟 / 升级所需分钟
              Row({ space: 8 }) {
                Stack({ alignContent: Alignment.Start }) {
                  Row()
                    .width('100%')
                    .height(5)
                    .borderRadius(2.5)
                    .backgroundColor($r('sys.color.comp_divider'))
                  Row()
                    .width(`${this.levelInfo.percent}%`)
                    .height(5)
                    .borderRadius(2.5)
                    .backgroundColor(appState.accentColor)
                    .constraintSize({ minWidth: this.levelInfo.percent > 0 ? 3 : 0 })
                }
                .layoutWeight(1)
                .height(5)
                .constraintSize({ maxWidth: 120 })

                Text(this.levelInfo.current.toString() + '/' + this.levelInfo.need.toString())
                  .fontSize(11)
                  .fontColor($r('sys.color.font_secondary'))
              }
              .width('100%')

              // 个性签名（点击编辑）
              Text(this.signature.length > 0 ? this.signature : '个性签名：编辑后展现更个性的你!')
                .fontSize(13)
                .fontColor($r('sys.color.font_secondary'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
                .onClick(() => {
                  this.openSignatureSheet();
                })
            }
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)

          // 右侧操作：未登录「登录」/ 已登录「退出」
          if (!this.loggingIn) {
            Button(this.isLoggedIn ? '退出' : '登录')
              .height(32)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isLoggedIn ? $r('sys.color.font_secondary') : $r('sys.color.font_on_primary'))
              .backgroundColor(this.isLoggedIn ? $r('sys.color.comp_background_tertiary') : appState.accentColor)
              .borderRadius(16)
              .padding({ left: 18, right: 18 })
              .onClick(() => {
                if (this.isLoggedIn) {
                  this.doLogout();
                } else {
                  this.doLogin();
                }
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Divider()
          .color($r('sys.color.comp_divider'))
          .opacity(0.7)

        // 听歌统计三项（点击进入音迹页）
        Row() {
          this.StatCell(this.sheetCount.toString(), '歌单数')
          Divider()
            .vertical(true)
            .height(26)
            .color($r('sys.color.comp_divider'))
          this.StatCell(this.listenMinutes.toString(), '听歌时长(分钟)')
          Divider()
            .vertical(true)
            .height(26)
            .color($r('sys.color.comp_divider'))
          this.StatCell(this.songCount.toString(), '听歌曲目')
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          // 跳转音迹页（由 Index 注册的 tab 控制器执行切换）
          if (appState.tabSwitch !== null) {
            appState.tabSwitch(1);
          }
        })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 16 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    // 卡片底色随「全局卡片透明」开关：开启时透明，直接透出页面背景渐变
    .backgroundColor(cardBgColor())
    .borderRadius(16)
    .clip(true)
  }

  /** 统计单元：数值 + 标签（居中） */
  @Builder
  StatCell(value: string, label: string) {
    Column({ space: 3 }) {
      Text(value)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font_primary'))
        .maxLines(1)
      Text(label)
        .fontSize(11)
        .fontColor($r('sys.color.font_secondary'))
        .maxLines(1)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  /** 等级明示半模态：LV1-LV8 八区段色彩表 */
  @Builder
  LevelGuideSheetBuilder() {
    Column() {
      Text('等级明示')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .width('100%')
        .margin({ top: 4, bottom: 8 })
      Text('等级依据累计听歌时长自动晋升')
        .fontSize(12)
        .fontColor($r('sys.color.font_tertiary'))
        .width('100%')
        .margin({ bottom: 4 })
      List() {
        ForEach(this.levelRows, (row: LevelRangeInfo) => {
          ListItem() {
            Row({ space: 12 }) {
              // 等级徽章（区段色均为浅/中亮度，黑色文字保证对比度）
              Text('LV' + row.level.toString())
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(LEVEL_TEXT_COLOR)
                .backgroundColor(row.color)
                .padding({ left: 10, right: 10, top: 3, bottom: 3 })
                .borderRadius(8)
              Row({ space: 6 }) {
                Text(this.formatNum(row.rangeStart))
                  .fontSize(13)
                  .fontColor($r('sys.color.font_primary'))
                Text('~')
                  .fontSize(13)
                  .fontColor($r('sys.color.font_tertiary'))
                Text(this.formatNum(row.rangeEnd))
                  .fontSize(13)
                  .fontColor($r('sys.color.font_primary'))
                Text('分钟')
                  .fontSize(11)
                  .fontColor($r('sys.color.font_tertiary'))
              }
              .layoutWeight(1)

              if (row.level === this.levelInfo.level) {
                Text('当前')
                  .fontSize(10)
                  .fontColor(Color.White)
                  .backgroundColor(appState.accentColor)
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(6)
              }
            }
            .width('100%')
            .height(44)
          }
        }, (row: LevelRangeInfo) => row.level.toString())
      }
      .divider({
        strokeWidth: 0.5,
        color: $r('sys.color.comp_divider'),
      })
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .margin({ top: 4 })
      Button('我知道了')
        .width('100%')
        .height(42)
        .fontSize(15)
        .margin({ top: 12 })
        .backgroundColor(appState.accentColor)
        .onClick(() => {
          this.showLevelSheet = false;
        })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 12 + sheetTopAvoidVp(), bottom: 32 })
    .alignItems(HorizontalAlign.Start)
  }

  /** 个性签名编辑半模态 */
  @Builder
  SignatureEditSheetBuilder() {
    Column() {
      Text('编辑个性签名')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .width('100%')
        .margin({ top: 4, bottom: 12 })
      TextInput({ placeholder: '编辑后展现更个性的你!', text: this.signatureInput })
        .height(44)
        .maxLength(30)
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .onChange((value: string) => {
          this.signatureInput = value;
        })
      Text(this.signatureInput.length.toString() + '/30')
        .fontSize(11)
        .fontColor($r('sys.color.font_tertiary'))
        .width('100%')
        .textAlign(TextAlign.End)
        .margin({ top: 4 })
      Button('保存')
        .width('100%')
        .height(42)
        .fontSize(15)
        .margin({ top: 16 })
        .backgroundColor(appState.accentColor)
        .onClick(() => {
          this.confirmSignature();
        })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 12 + sheetTopAvoidVp(), bottom: 32 })
    .alignItems(HorizontalAlign.Start)
  }

  /** 区块标题（块状卡片题头：标题 + 数量，顶部圆角，与条目同卡拼合） */
  @Builder
  SectionHeaderBuilder(title: string, count: number) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font_primary'))
      Text(count.toString() + ' 个')
        .fontSize(13)
        .fontColor($r('sys.color.font_tertiary'))
      Blank()
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 14, bottom: 6 })
    .backgroundColor(cardBgColor())
    .borderRadius({ topLeft: 16, topRight: 16 })
    .margin({ top: 16 })
  }

  /** 区块尾部（补足块状卡片底部圆角） */
  @Builder
  SectionFooterBuilder() {
    Column()
      .width('100%')
      .height(8)
      .backgroundColor(cardBgColor())
      .borderRadius({ bottomLeft: 16, bottomRight: 16 })
  }

  /** 区块空态（块状卡片：顶部圆角题头之后的空态提示，底部圆角） */
  @Builder
  SectionEmptyBuilder(hint: string) {
    Column() {
      Text(hint)
        .fontSize(13)
        .fontColor($r('sys.color.font_tertiary'))
        .width('100%')
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 12, bottom: 18 })
    .backgroundColor(cardBgColor())
    .borderRadius({ bottomLeft: 16, bottomRight: 16 })
  }

  /** 本地歌单区块（题头 + 单行入口卡：封面/标题/数量/播放按钮/箭头） */
  @Builder
  LocalMusicSectionBuilder() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('本地歌单')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary'))
        Text(this.localMusicCount.toString() + ' 首')
          .fontSize(13)
          .fontColor($r('sys.color.font_tertiary'))
        Blank()
      }
      .width('100%')

      // 单行入口：本地音乐
      Row({ space: 12 }) {
        if (this.localMusicCover.length > 0) {
          Image(ArtworkCache.resolve(this.localMusicCover))
            .width(52)
            .height(52)
            .borderRadius(10)
            .objectFit(ImageFit.Cover)
            .alt($r('app.media.altImage'))
            .draggable(false)
            .flexShrink(0)
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.music_note_list'))
              .fontSize(24)
              .fontColor([$r('sys.color.icon_secondary')])
          }
          .width(52)
          .height(52)
          .borderRadius(10)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .justifyContent(FlexAlign.Center)
          .flexShrink(0)
        }

        Column({ space: 4 }) {
          Text('本地音乐')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            Text(this.localMusicCount.toString() + ' 首')
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
            Text('本地')
              .fontSize(10)
              .fontColor(Color.White)
              .backgroundColor('#607D8B')
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .borderRadius(4)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(16)
          .fontColor([$r('sys.color.icon_tertiary')])
          .flexShrink(0)
      }
      .width('100%')
      .onClick(() => {
        NavPathUtils.push(ROUTE_LOCAL_MUSIC);
      })
    }
    .width('100%')
    .padding(14)
    .backgroundColor(cardBgColor())
    .borderRadius(16)
    .margin({ top: 16 })
  }

  /** 云端歌单区块：WebDAV 配置目录下的子文件夹/根目录音频（未配置时提供配置入口） */
  @Builder
  CloudMusicSectionBuilder() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('云端歌单')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary'))
        Text(this.cloudPlaylists.length.toString() + ' 个')
          .fontSize(13)
          .fontColor($r('sys.color.font_tertiary'))
        Blank()
        if (this.cloudConfigured && !this.cloudLoading) {
          SymbolGlyph($r('sys.symbol.arrow_clockwise'))
            .fontSize(16)
            .fontColor([$r('sys.color.icon_secondary')])
            .flexShrink(0)
            .onClick(() => {
              this.refreshCloudPlaylists();
            })
        }
      }
      .width('100%')

      if (!this.cloudConfigured) {
        // 未配置：入口跳转 WebDAV 设置
        Row({ space: 12 }) {
          Column() {
            SymbolGlyph($r('sys.symbol.cloud'))
              .fontSize(24)
              .fontColor([$r('sys.color.icon_secondary')])
          }
          .width(52)
          .height(52)
          .borderRadius(10)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .justifyContent(FlexAlign.Center)
          .flexShrink(0)

          Column({ space: 4 }) {
            Text('未配置 WebDAV')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_primary'))
            Text('在设置中填写 WebDAV 地址与账号后即可读取云端歌单')
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(16)
            .fontColor([$r('sys.color.icon_tertiary')])
            .flexShrink(0)
        }
        .width('100%')
        .onClick(() => {
          NavPathUtils.push(ROUTE_CACHE);
        })
      } else if (this.cloudLoading && this.cloudPlaylists.length === 0) {
        Row({ space: 10 }) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color($r('sys.color.icon_secondary'))
          Text('正在加载云端歌单…')
            .fontSize(13)
            .fontColor($r('sys.color.font_tertiary'))
          Blank()
        }
        .width('100%')
        .padding({ top: 6, bottom: 6 })
      } else if (this.cloudError.length > 0) {
        Row({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
            .fontSize(16)
            .fontColor([$r('sys.color.icon_tertiary')])
          Text(this.cloudError)
            .fontSize(13)
            .fontColor($r('sys.color.font_tertiary'))
            .layoutWeight(1)
            .maxLines(2)
          Text('重试')
            .fontSize(13)
            .fontColor(appState.accentColor)
        }
        .width('100%')
        .padding({ top: 6, bottom: 6 })
        .onClick(() => {
          this.refreshCloudPlaylists();
        })
      } else if (this.cloudPlaylists.length === 0) {
        Row({ space: 8 }) {
          Text('未找到云端歌单，点击重新加载')
            .fontSize(13)
            .fontColor($r('sys.color.font_tertiary'))
          Blank()
          Text('重试')
            .fontSize(13)
            .fontColor(appState.accentColor)
        }
        .width('100%')
        .padding({ top: 6, bottom: 6 })
        .onClick(() => {
          this.refreshCloudPlaylists();
        })
      } else {
        ForEach(this.cloudPlaylists, (p: CloudPlaylistInfo): void => {
          this.CloudRowBuilder(p)
        }, (p: CloudPlaylistInfo): string => p.dirPath + '_' + p.name + '_' + p.songCount.toString())
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(cardBgColor())
    .borderRadius(16)
    .margin({ top: 16 })
  }

  /** 云端歌单单行：占位封面 + 名称 + 数量 + 箭头 */
  @Builder
  CloudRowBuilder(p: CloudPlaylistInfo) {
    Row({ space: 12 }) {
      Column() {
        SymbolGlyph($r('sys.symbol.music_note_list'))
          .fontSize(24)
          .fontColor([$r('sys.color.icon_secondary')])
      }
      .width(52)
      .height(52)
      .borderRadius(10)
      .backgroundColor($r('sys.color.comp_background_tertiary'))
      .justifyContent(FlexAlign.Center)
      .flexShrink(0)

      Column({ space: 4 }) {
        Text(p.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Text(p.songCount >= 0 ? p.songCount.toString() + ' 首' : '云端')
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
          Text('云端')
            .fontSize(10)
            .fontColor(Color.White)
            .backgroundColor('#4A90D9')
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .borderRadius(4)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(16)
        .fontColor([$r('sys.color.icon_tertiary')])
        .flexShrink(0)
    }
    .width('100%')
    .onClick(() => {
      this.openCloudSheet(p);
    })
  }

  /** 占位区块卡片：标题 + 说明（功能未实现时使用）；传 route 时整块可点击跳转并显示箭头 */
  @Builder
  PlaceholderSectionBuilder(title: string, hint: string, route: string = '') {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(title)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.font_primary'))
          .layoutWeight(1)
          .textAlign(TextAlign.Start)
        if (route.length > 0) {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(16)
            .fontColor([$r('sys.color.icon_tertiary')])
        }
      }
      .width('100%')

      Text(hint)
        .fontSize(13)
        .fontColor($r('sys.color.font_tertiary'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .margin({ top: 12, bottom: 12 })
    }
    .width('100%')
    .borderRadius(16)
    .padding(16)
    .backgroundColor(cardBgColor())
    .margin({ top: 16 })
    .onClick(() => {
      if (route.length > 0) {
        NavPathUtils.push(route);
      }
    })
  }

  /** 订阅条目行（块状卡片样式，与自建歌单条目一致；点击进详情并清除「有更新」标记） */
  @Builder
  SubscribedRowBuilder(rec: SubscribedSheetRecord) {
    Column() {
      Row({ space: 12 }) {
        // 封面：有图用 Image，无图用歌单占位图标
        if (rec.coverUrl().length > 0) {
          Image(ArtworkCache.resolve(rec.coverUrl()))
            .width(40)
            .height(40)
            .borderRadius(10)
            .objectFit(ImageFit.Cover)
            .alt($r('app.media.altImage'))
            .draggable(false)
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.music_note_list'))
              .fontSize(20)
              .fontColor([$r('sys.color.icon_secondary')])
          }
          .width(40)
          .height(40)
          .borderRadius(10)
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .justifyContent(FlexAlign.Center)
        }

        Column({ space: 2 }) {
          Text(rec.title)
            .fontSize(15)
            .fontColor($r('sys.color.font_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(this.subscribedRowSubtitle(rec))
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Row({ space: 10 }) {
          if (rec.hasUpdate) {
            Text('有更新')
              .fontSize(10)
              .fontColor(Color.White)
              .backgroundColor('#e5484d')
              .borderRadius(3)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          }

          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(16)
            .fontColor([$r('sys.color.icon_tertiary')])
        }
      }
      .width('100%')
      .height(56)
      .onClick(() => {
        this.openSubscribedDetail(rec);
      })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(cardBgColor())
  }

  /** 新建/编辑歌单半模态（共用表单）：名称（必填）+ 简介（可选），编辑模式预填当前值 */
  @Builder
  SheetMetaFormBuilder(isCreate: boolean) {
    Column() {
      Text(isCreate ? '新建歌单' : '编辑歌单')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .width('100%')
        .margin({ top: 4, bottom: 16 })
      // 封面选择（参考 Sumy 自建歌单编辑：方形虚线 + 缩略图 + 右下角更换角标）
      Row({ space: 16 }) {
        Stack() {
          if (this.sheetCoverUri.length > 0) {
            Image(ArtworkCache.resolve(this.sheetCoverUri))
              .width(80)
              .height(80)
              .borderRadius(12)
              .objectFit(ImageFit.Cover)
              .alt($r('app.media.altImage'))
              .draggable(false)
          } else {
            Column() {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(28)
                .fontColor([$r('sys.color.icon_secondary')])
            }
            .width(80)
            .height(80)
            .border({ width: 2, color: $r('sys.color.comp_divider'), style: BorderStyle.Dashed })
            .borderRadius(12)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
          }

          Row() {
            SymbolGlyph($r('sys.symbol.ellipsis_circle'))
              .fontSize(18)
              .fontColor([Color.White])
          }
          .width(26)
          .height(26)
          .borderRadius(13)
          .backgroundColor(appState.accentColor)
          .justifyContent(FlexAlign.Center)
          .position({ x: 56, y: 56 })
        }
        .flexShrink(0)
        .onClick(() => {
          this.pickSheetCover();
        })

        TextInput({ text: isCreate ? this.newSheetTitle : this.editSheetTitle, placeholder: '歌单名称' })
          .layoutWeight(1)
          .height(48)
          .fontSize(14)
          .fontColor($r('sys.color.font_primary'))
          .placeholderColor($r('sys.color.font_tertiary'))
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .borderRadius(12)
          .onChange((v: string) => {
            if (isCreate) {
              this.newSheetTitle = v;
            } else {
              this.editSheetTitle = v;
            }
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      TextArea({ text: isCreate ? this.newSheetDesc : this.editSheetDesc, placeholder: '简介（可选）' })
        .width('100%')
        .height(88)
        .fontSize(14)
        .fontColor($r('sys.color.font_primary'))
        .placeholderColor($r('sys.color.font_tertiary'))
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .borderRadius(12)
        .margin({ top: 12 })
        .onChange((v: string) => {
          if (isCreate) {
            this.newSheetDesc = v;
          } else {
            this.editSheetDesc = v;
          }
        })
      Button(isCreate ? (this.creating ? '创建中...' : '创建') : '保存')
        .enabled(!this.pickingSheetCover)
        .width('100%')
        .height(42)
        .fontSize(15)
        .margin({ top: 20 })
        .backgroundColor(appState.accentColor)
        .onClick(() => {
          if (isCreate) {
            this.confirmCreateSheet();
          } else {
            this.confirmEditSheet();
          }
        })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12 + sheetTopAvoidVp(), bottom: 32 })
    .alignItems(HorizontalAlign.Start)
  }

  /** 歌单/订阅排序半模态（共用表单）：上移/下移/跳转，保存后生效（默认歌单固定首位，不参与排序） */
  @Builder
  SortListSheetBuilder(isSheetSort: boolean) {
    Column() {
      Text(isSheetSort ? '歌单排序' : '订阅排序')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .width('100%')
        .margin({ top: 4, bottom: 8 })
      List() {
        ForEach(isSheetSort ? this.sortSheetIds : this.subscribedSortKeys, (key: string, index: number) => {
          ListItem() {
            Row({ space: 12 }) {
              Text((index + 1).toString())
                .fontSize(13)
                .fontColor($r('sys.color.font_tertiary'))
                .width(20)
                .textAlign(TextAlign.Center)
              Text(isSheetSort ? this.sortSheetTitle(key) : this.subscribedSortTitle(key))
                .fontSize(15)
                .fontColor($r('sys.color.font_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)

              ForEach([$r('sys.symbol.chevron_up'), $r('sys.symbol.chevron_down'), $r('sys.symbol.arrow_left_arrow_right')],(v: Resource, i: number)=>{
                SymbolGlyph(v)
                  .fontSize(18)
                  .fontColor([$r('sys.color.icon_secondary')])
                  .onClick(() => {
                    if (i === 0) {// 上移
                      if (isSheetSort) {
                        this.moveSortItem(index, -1);
                      } else {
                        this.moveSubscribedSortItem(index, -1);
                      }
                    }else if (i === 1) {// 下移
                      if (isSheetSort) {
                        this.moveSortItem(index, 1);
                      } else {
                        this.moveSubscribedSortItem(index, 1);
                      }
                    }else{// 跳转
                      if (isSheetSort) {
                        this.openSortJump(index);
                      } else {
                        this.openSubscribedSortJump(index);
                      }
                    }
                  })
              }, (v: Resource, i: number) => i.toString())
            }
            .width('100%')
            .height(52)
          }
        }, (key: string, index: number) => key + '_' + index.toString())
      }
      .divider({
        strokeWidth: 0.5,
        color: $r('sys.color.comp_divider'),
      })
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .margin({ top: 4 })
      Button('保存排序')
        .width('100%')
        .height(42)
        .fontSize(15)
        .margin({ top: 12 })
        .backgroundColor(appState.accentColor)
        .onClick(() => {
          if (isSheetSort) {
            this.saveSortOrder();
          } else {
            this.saveSubscribedSortOrder();
          }
        })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 20, right: 20, top: 12 + sheetTopAvoidVp(), bottom: 32 })
    .alignItems(HorizontalAlign.Start)
  }

  /** 导入半模态：选择插件 + 输入链接/ID + 底部说明（导入歌单/导入单曲共用） */
  @Builder
  ImportSheetBuilder() {
    Column() {
      Text(this.importSingleMode ? '导入单曲' : '导入歌单')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .width('100%')
        .margin({ top: 4, bottom: 16 })
      Text('来源插件')
        .fontSize(13)
        .fontColor($r('sys.color.font_tertiary'))
        .width('100%')
        .margin({ bottom: 8 })
      Select(this.importSelectOptions())
        .selected(this.importPluginIndex)
        .value(this.selectedImportPluginName())
        .font({ size: 14 })
        .fontColor($r('sys.color.font_primary'))
        .selectedOptionFont({ size: 14 })
        .optionFont({ size: 14 })
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .borderRadius(12)
        .height(44)
        .width('100%')
        .onSelect((index: number, _text: string) => {
          if (this.importPluginNames.length > 0) {
            this.importPluginIndex = index;
            this.refreshImportHintFor(this.selectedImportPluginName());
          }
        })
      if (!this.importSingleMode) {
        Text('超时时长'+'(歌单较大时，可适当选择时间较长选项)')
          .fontSize(13)
          .fontColor($r('sys.color.font_tertiary'))
          .width('100%')
          .margin({ top: 12, bottom: 8 })
        Select(this.importTimeoutOptions())
          .selected(this.importTimeoutIndex)
          .value(this.selectedImportTimeoutLabel())
          .font({ size: 14 })
          .fontColor($r('sys.color.font_primary'))
          .selectedOptionFont({ size: 14 })
          .optionFont({ size: 14 })
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .borderRadius(12)
          .height(44)
          .width('100%')
          .onSelect((index: number, _text: string) => {
            this.importTimeoutIndex = index;
          })
      }
      if (this.importSingleMode) {
        Text('加入歌单')
          .fontSize(13)
          .fontColor($r('sys.color.font_tertiary'))
          .width('100%')
          .margin({ top: 12, bottom: 8 })
        Select(this.importTargetOptions())
          .selected(this.importTargetIndex)
          .value(this.selectedImportTargetName())
          .font({ size: 14 })
          .fontColor($r('sys.color.font_primary'))
          .selectedOptionFont({ size: 14 })
          .optionFont({ size: 14 })
          .backgroundColor($r('sys.color.comp_background_tertiary'))
          .borderRadius(12)
          .height(44)
          .width('100%')
          .onSelect((index: number, _text: string) => {
            if (this.importTargetSheetIds.length > 0) {
              this.importTargetIndex = index;
            }
          })
      }
      TextInput({
        text: this.importUrl,
        placeholder: this.importSingleMode ? '输入目标歌曲' : '输入目标歌单'
      })
        .width('100%')
        .height(44)
        .fontSize(14)
        .fontColor($r('sys.color.font_primary'))
        .placeholderColor($r('sys.color.font_tertiary'))
        .backgroundColor($r('sys.color.comp_background_tertiary'))
        .borderRadius(12)
        .margin({ top: 12 })
        .onChange((v: string) => {
          this.importUrl = v;
        })
        .onSubmit((_enterKey: EnterKeyType) => {
          this.confirmImport();
        })
      Button()
        {
          if (this.importing){
            Row({ space: 5 }){
              CommonLoading({loadColor: Color.White})
              Text('导入中...')
                .fontSize(15)
                .fontColor(Color.White)
            }
          }else{
            Text('导入')
              .fontSize(15) .fontColor(Color.White)
          }
        }
        .width('100%')
        .height(42)
        .margin({ top: 20 })
        .backgroundColor(appState.accentColor)
        .enabled(this.importPluginNames.length > 0)
        .onClick(() => {
          this.confirmImport();
        })
      if (this.importHintText().length > 0) {
        Text(this.importHintText())
          .fontSize(12)
          .fontColor($r('sys.color.font_tertiary'))
          .width('100%')
          .margin({ top: 16 })
          .lineHeight(18)
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 12 + sheetTopAvoidVp(), bottom: 32 })
    .alignItems(HorizontalAlign.Start)
  }
}

@Extend(List)
function ListStyle(extraTop: number){
  .width('100%')
  .height('100%')
  .scrollBar(BarState.Off)
  .edgeEffect(EdgeEffect.Spring)
  // 搜索框展开时为固定搜索框让位
  .contentStartOffset(appState.topRect + 66 + extraTop)
  // 批量模式/上下两排时底栏更高，末尾内容需多留滚动空间
  .contentEndOffset(appState.bottomRect + (appState.isBatchMode ? 216 :
    (IsApiVersion_24() && appState.hdsBarLayoutMode === 1 ? 130 : 60)))
  .padding({ left: 16, right: 16 })
}
