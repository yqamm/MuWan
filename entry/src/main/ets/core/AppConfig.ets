import { KVStore } from '../infra/KVStore';
import { JsonUtil, JsonRecord } from '../utils/JsonUtil';
import { QualityKey, qualityFromStr } from '../common/model/MediaTypes';

/**
 * 配置键定义（对应 IAppConfigProperties）
 */
export class ConfigKeys {
  static readonly SCHEMA = '$schema';
  static readonly AUTO_PLAY_WHEN_APP_START = 'basic.autoPlayWhenAppStart';
  static readonly USE_CELLULAR_NETWORK_PLAY = 'basic.useCelluarNetworkPlay';
  static readonly CLICK_MUSIC_IN_SEARCH = 'basic.clickMusicInSearch';
  static readonly NOT_INTERRUPT = 'basic.notInterrupt';
  static readonly TEMP_REMOTE_DUCK = 'basic.tempRemoteDuck';
  static readonly TEMP_REMOTE_DUCK_VOLUME = 'basic.tempRemoteDuckVolume';
  static readonly AUTO_STOP_WHEN_ERROR = 'basic.autoStopWhenError';
  static readonly MAX_CACHE_SIZE = 'basic.maxCacheSize';
  static readonly DEFAULT_PLAY_QUALITY = 'basic.defaultPlayQuality';
  static readonly PLAY_QUALITY_ORDER = 'basic.playQualityOrder';
  static readonly MAX_HISTORY_LEN = 'basic.maxHistoryLen';
  static readonly MUSIC_ORDER_IN_LOCAL_SHEET = 'basic.musicOrderInLocalSheet';
  static readonly AUTO_UPDATE_PLUGIN = 'basic.autoUpdatePlugin';
  static readonly NOT_CHECK_PLUGIN_VERSION = 'basic.notCheckPluginVersion';
  /** 插件/订阅源列表：已开启的条目排在最前 */
  static readonly PLUGIN_ENABLED_FIRST = 'basic.pluginEnabledFirst';
  static readonly IGNORE_PLUGIN_APP_VERSION = 'basic.ignorePluginAppVersion';
  static readonly LAZY_LOAD_PLUGIN = 'basic.lazyLoadPlugin';
  static readonly TRY_CHANGE_SOURCE_WHEN_PLAY_FAIL = 'basic.tryChangeSourceWhenPlayFail';
  /** 播放失败换源超时自动跳过（默认开启） */
  static readonly SKIP_ON_SOURCE_SWITCH_TIMEOUT = 'basic.skipOnSourceSwitchTimeout';
  static readonly LYRIC_AUTO_SEARCH_LYRIC = 'lyric.autoSearchLyric';
  static readonly LYRIC_FONT_SIZE = 'lyric.fontSize';
  /** 歌词字号档位（5 档：0 极小 / 1 小 / 2 标准 / 3 大 / 4 极大） */
  static readonly LYRIC_FONT_LEVEL = 'lyric.fontLevel';
  /** 歌词进度偏差（0 慢一句 / 1 标准 / 2 快一句） */
  static readonly LYRIC_SHIFT = 'lyric.shift';
  /** 歌词排列（0 左对齐 / 1 居中 / 2 右对齐） */
  static readonly LYRIC_ALIGN = 'lyric.align';
  /** 竖排歌词（实验功能） */
  static readonly LYRIC_VERTICAL = 'lyric.vertical';
  static readonly LYRIC_SHOW_TRANSLATION = 'lyric.showTranslation';
  static readonly FLOAT_LYRIC_ENABLED = 'floatLyric.enabled';
  static readonly FLOAT_LYRIC_LOCKED = 'floatLyric.locked';
  static readonly FLOAT_LYRIC_POS_Y = 'floatLyric.posY';
  static readonly FLOAT_LYRIC_FONT_SIZE = 'floatLyric.fontSize';
  static readonly FLOAT_LYRIC_COLOR = 'floatLyric.color';
  static readonly FLOAT_LYRIC_BG = 'floatLyric.background';
  static readonly FLOAT_LYRIC_SHOW_TRANSLATION = 'floatLyric.showTranslation';
  static readonly FLOAT_LYRIC_WINDOW_SIZE = 'floatLyric.windowSize';
  static readonly LOCAL_MUSIC_AUTO_MATCH_COVER = 'localMusic.autoMatchCover';
  static readonly COVER_WRITE_TO_FILE = 'cover.writeToFile';
  static readonly EQ_ENABLED = 'eq.enabled';
  static readonly EQ_PRESET = 'eq.preset';
  static readonly EQ_GAINS = 'eq.gains';
  static readonly EQ_USER_PRESETS = 'eq.userPresets';
  static readonly BACKUP_RESUME_MODE = 'backup.resumeMode';
  static readonly APPEARANCE_THEME_COLOR = 'appearance.themeColor';
  /** 渐变主题开关（个性化-主题色） */
  static readonly APPEARANCE_GRADIENT_ENABLED = 'appearance.gradientEnabled';
  /** 渐变主题预设下标：0 经典（跟随主题色）/ 1 晨曦 / 2 静海 */
  static readonly APPEARANCE_GRADIENT_INDEX = 'appearance.gradientIndex';
  /** 全局卡片透明（所有列表卡背景透明） */
  static readonly APPEARANCE_CARD_TRANSPARENT = 'appearance.cardTransparent';
  static readonly APPEARANCE_COLOR_MODE = 'appearance.colorMode';
  static readonly APPEARANCE_MATERIAL_TYPE = 'appearance.materialType';
  static readonly APPEARANCE_MATERIAL_LEVEL = 'appearance.materialLevel';
  static readonly APPEARANCE_BAR_LAYOUT_MODE = 'appearance.barLayoutMode';
  static readonly APPEARANCE_PLAYER_EXPAND_ANIM = 'appearance.playerExpandAnim';
  static readonly APPEARANCE_TAB_SWITCH_ANIM = 'appearance.tabSwitchAnim';
  static readonly APPEARANCE_SMART_REACH = 'appearance.smartReach';
  static readonly APPEARANCE_ORIENTATION = 'appearance.orientation';
  static readonly APPEARANCE_CAR_MODE = 'appearance.carMode';
  static readonly APPEARANCE_APP_ICON = 'appearance.appIcon';
  /** 播放页封面样式（实验功能）：default 圆角方形 / circle 圆形 / vinyl 黑胶唱片 */
  static readonly APPEARANCE_COVER_STYLE = 'appearance.coverStyle';
  /** 桌面歌词可编辑（开启后可直接在悬浮歌词窗上编辑当前行） */
  static readonly FLOAT_LYRIC_EDITABLE = 'floatLyric.editable';
  /** 本地音乐导入时尝试匹配歌词与封面（内嵌优先，失败回退网络） */
  static readonly LOCAL_MUSIC_AUTO_MATCH_META = 'localMusic.autoMatchMeta';
  static readonly PLUGIN_SUBSCRIBE_URL = 'plugin.subscribeUrl';
  static readonly UPDATE_PROXY_DOWNLOAD = 'update.proxyDownload';
  static readonly UPDATE_LAST_CHANGELOG_VERSION = 'update.lastChangelogVersion';
  static readonly WEBDAV_URL = 'webdav.url';
  static readonly WEBDAV_PATH = 'webdav.path';
  static readonly WEBDAV_USERNAME = 'webdav.username';
  static readonly WEBDAV_PASSWORD = 'webdav.password';
  static readonly WEBDAV_AUTO_BACKUP_ON_EXIT = 'webdav.autoBackupOnExit';
  static readonly WEBDAV_MAX_BACKUP_COUNT = 'webdav.maxBackupCount';
  static readonly DEBUG_ERROR_LOG = 'debug.errorLog';
  static readonly DEBUG_TRACE_LOG = 'debug.traceLog';
  static readonly DEBUG_DEV_LOG = 'debug.devLog';
  static readonly ACCOUNT_DISPLAY_NAME = 'account.displayName';
  static readonly ACCOUNT_AVATAR_URI = 'account.avatarUri';
  static readonly ACCOUNT_UNION_ID = 'account.unionId';
  static readonly ACCOUNT_LOGIN_TIME = 'account.loginTime';
  /** 累计听歌时长（秒；听歌等级与听歌统计依据） */
  static readonly LISTEN_TOTAL_SECONDS = 'listen.totalSeconds';
  /** 个性签名（我的页账号卡片展示/编辑） */
  static readonly USER_SIGNATURE = 'listen.signature';
}

/**
 * 应用配置中心（移植自 appConfig.ts，去掉 AsyncStorage 迁移逻辑）
 */
export class AppConfig {
  private store(): KVStore {
    return KVStore.getOrCreate('App.config');
  }

  setup(): Promise<void> {
    const store = this.store();
    if (!store.contains(ConfigKeys.SCHEMA)) {
      store.set(ConfigKeys.SCHEMA, '"2"');
    }
    return Promise.resolve();
  }

  /** 写入配置（value 为 JSON 可序列化值；null 表示删除） */
  setConfig(key: string, value: Object | null): void {
    const store = this.store();
    if (value === null) {
      store.delete(key);
    } else {
      store.set(key, JsonUtil.safeStringify(value));
    }
  }

  /** 读取原始 JSON Record */
  getConfigRecord(key: string): JsonRecord | null {
    return JsonUtil.parseRecord(this.store().get(key));
  }

  getString(key: string, def: string = ''): string {
    const v = JsonUtil.parseString(this.store().get(key));
    return v === null ? def : v;
  }

  getBoolean(key: string, def: boolean): boolean {
    const v = JsonUtil.parseBoolean(this.store().get(key));
    return v === null ? def : v;
  }

  getNumber(key: string, def: number): number {
    const v = JsonUtil.parseNumber(this.store().get(key));
    return v === null ? def : v;
  }

  // ---------- 业务化 getter（含默认值，与原版设置页默认值一致） ----------

  getWebdavUrl(): string {
    return this.getString(ConfigKeys.WEBDAV_URL, '');
  }

  getWebdavPath(): string {
    return this.getString(ConfigKeys.WEBDAV_PATH, '');
  }

  getWebdavUsername(): string {
    return this.getString(ConfigKeys.WEBDAV_USERNAME, '');
  }

  getWebdavPassword(): string {
    return this.getString(ConfigKeys.WEBDAV_PASSWORD, '');
  }

  /** 退出应用前自动备份到 WebDAV（默认关闭） */
  getWebdavAutoBackupOnExit(): boolean {
    return this.getBoolean(ConfigKeys.WEBDAV_AUTO_BACKUP_ON_EXIT, false);
  }

  /** WebDAV 备份保留数量（超出部分删除最老备份；默认 10，范围 1-50） */
  getWebdavMaxBackupCount(): number {
    return this.getNumber(ConfigKeys.WEBDAV_MAX_BACKUP_COUNT, 10);
  }

  /** 不参与备份导入导出的敏感/本地键（WebDAV 账密、华为账号登录态、版本标识） */
  private isNonExportableKey(key: string): boolean {
    return key === ConfigKeys.WEBDAV_USERNAME || key === ConfigKeys.WEBDAV_PASSWORD ||
      key === ConfigKeys.SCHEMA ||
      key === ConfigKeys.ACCOUNT_DISPLAY_NAME || key === ConfigKeys.ACCOUNT_AVATAR_URI ||
      key === ConfigKeys.ACCOUNT_UNION_ID || key === ConfigKeys.ACCOUNT_LOGIN_TIME;
  }

  /** 导出全部设置（备份用；排除 WebDAV 账密等敏感项） */
  exportSettings(): Record<string, string> {
    const out: Record<string, string> = {};
    const data = this.store().exportData();
    for (const key of Object.keys(data)) {
      if (this.isNonExportableKey(key)) {
        continue;
      }
      out[key] = data[key];
    }
    return out;
  }

  /** 从备份导入设置（仅写入备份中存在的键，不覆盖 WebDAV 账密，不删除本地其余键） */
  importSettings(data: Record<string, string>): void {
    const store = this.store();
    for (const key of Object.keys(data)) {
      if (this.isNonExportableKey(key)) {
        continue;
      }
      store.set(key, data[key]);
    }
  }

  getAutoPlayWhenAppStart(): boolean {
    return this.getBoolean(ConfigKeys.AUTO_PLAY_WHEN_APP_START, false);
  }

  getUseCellularNetworkPlay(): boolean {
    return this.getBoolean(ConfigKeys.USE_CELLULAR_NETWORK_PLAY, false);
  }

  /** 在线音乐缓存上限（字节，默认 512M，对齐 RN basic.maxCacheSize） */
  getMaxCacheSize(): number {
    return this.getNumber(ConfigKeys.MAX_CACHE_SIZE, 512 * 1024 * 1024);
  }

  getNotInterrupt(): boolean {
    return this.getBoolean(ConfigKeys.NOT_INTERRUPT, false);
  }

  getTempRemoteDuck(): string {
    return this.getString(ConfigKeys.TEMP_REMOTE_DUCK, 'pause');
  }

  getTempRemoteDuckVolume(): number {
    return this.getNumber(ConfigKeys.TEMP_REMOTE_DUCK_VOLUME, 0.3);
  }

  getAutoStopWhenError(): boolean {
    return this.getBoolean(ConfigKeys.AUTO_STOP_WHEN_ERROR, false);
  }

  getDefaultPlayQuality(): QualityKey {
    return qualityFromStr(this.getString(ConfigKeys.DEFAULT_PLAY_QUALITY, 'high'));
  }

  getPlayQualityOrder(): string {
    return this.getString(ConfigKeys.PLAY_QUALITY_ORDER, 'desc');
  }

  getMaxHistoryLen(): number {
    return this.getNumber(ConfigKeys.MAX_HISTORY_LEN, 50);
  }

  getMusicOrderInLocalSheet(): string {
    return this.getString(ConfigKeys.MUSIC_ORDER_IN_LOCAL_SHEET, '');
  }

  getAutoUpdatePlugin(): boolean {
    return this.getBoolean(ConfigKeys.AUTO_UPDATE_PLUGIN, false);
  }

  getNotCheckPluginVersion(): boolean {
    return this.getBoolean(ConfigKeys.NOT_CHECK_PLUGIN_VERSION, false);
  }

  /** 插件/订阅源列表是否「已开启的总在最前面」（默认开启） */
  getPluginEnabledFirst(): boolean {
    return this.getBoolean(ConfigKeys.PLUGIN_ENABLED_FIRST, true);
  }

  /** 设置「已开启的总在最前面」 */
  setPluginEnabledFirst(enabled: boolean): void {
    this.setConfig(ConfigKeys.PLUGIN_ENABLED_FIRST, enabled);
  }

  /** 忽略插件声明的应用版本要求（实验性） */
  getIgnorePluginAppVersion(): boolean {
    return this.getBoolean(ConfigKeys.IGNORE_PLUGIN_APP_VERSION, false);
  }

  getLazyLoadPlugin(): boolean {
    return this.getBoolean(ConfigKeys.LAZY_LOAD_PLUGIN, false);
  }

  getTryChangeSourceWhenPlayFail(): boolean {
    return this.getBoolean(ConfigKeys.TRY_CHANGE_SOURCE_WHEN_PLAY_FAIL, true);
  }

  /** 播放失败换源超时自动跳过（默认开启）：换源超过 10s 仍无法播放则自动跳下一首 */
  getSkipOnSourceSwitchTimeout(): boolean {
    return this.getBoolean(ConfigKeys.SKIP_ON_SOURCE_SWITCH_TIMEOUT, true);
  }

  getLyricAutoSearchLyric(): boolean {
    return this.getBoolean(ConfigKeys.LYRIC_AUTO_SEARCH_LYRIC, true);
  }

  /** 歌词字体大小档位（旧 4 档：0 小 / 1 标准 / 2 大 / 3 特大，默认标准） */
  getLyricFontSize(): number {
    const v = this.getNumber(ConfigKeys.LYRIC_FONT_SIZE, 1);
    return v >= 0 && v <= 3 ? v : 1;
  }

  /**
   * 歌词字号档位（5 档：0 极小 / 1 小 / 2 标准 / 3 大 / 4 极大，默认标准）。
   * 首次读取时把旧 4 档设置迁移过来（0→1 / 1→2 / 2→3 / 3→4）。
   */
  getLyricFontLevel(): number {
    const v = this.getNumber(ConfigKeys.LYRIC_FONT_LEVEL, -1);
    if (v >= 0 && v <= 4) {
      return v;
    }
    const migrated = Math.min(4, this.getLyricFontSize() + 1);
    this.setConfig(ConfigKeys.LYRIC_FONT_LEVEL, migrated);
    return migrated;
  }

  setLyricFontLevel(level: number): void {
    this.setConfig(ConfigKeys.LYRIC_FONT_LEVEL, level);
  }

  /** 歌词进度偏差（0 慢一句 / 1 标准 / 2 快一句，默认标准） */
  getLyricShift(): number {
    const v = this.getNumber(ConfigKeys.LYRIC_SHIFT, 1);
    return v >= 0 && v <= 2 ? v : 1;
  }

  setLyricShift(shift: number): void {
    this.setConfig(ConfigKeys.LYRIC_SHIFT, shift);
  }

  /** 歌词排列（0 左对齐 / 1 居中 / 2 右对齐，默认居中） */
  getLyricAlign(): number {
    const v = this.getNumber(ConfigKeys.LYRIC_ALIGN, 1);
    return v >= 0 && v <= 2 ? v : 1;
  }

  setLyricAlign(align: number): void {
    this.setConfig(ConfigKeys.LYRIC_ALIGN, align);
  }

  /** 竖排歌词开关（实验功能，默认关闭） */
  getLyricVertical(): boolean {
    return this.getBoolean(ConfigKeys.LYRIC_VERTICAL, false);
  }

  setLyricVertical(on: boolean): void {
    this.setConfig(ConfigKeys.LYRIC_VERTICAL, on);
  }

  /** 歌词翻译显示开关（默认开启） */
  getLyricShowTranslation(): boolean {
    return this.getBoolean(ConfigKeys.LYRIC_SHOW_TRANSLATION, true);
  }

  // ---------- 悬浮歌词（桌面歌词） ----------

  /** 悬浮歌词开关（默认关闭） */
  getFloatLyricEnabled(): boolean {
    return this.getBoolean(ConfigKeys.FLOAT_LYRIC_ENABLED, false);
  }

  /** 悬浮歌词锁定（点击穿透，默认关闭） */
  getFloatLyricLocked(): boolean {
    return this.getBoolean(ConfigKeys.FLOAT_LYRIC_LOCKED, false);
  }

  /** 悬浮歌词垂直位置（px，-1 表示未记录、使用默认位置） */
  getFloatLyricPosY(): number {
    return this.getNumber(ConfigKeys.FLOAT_LYRIC_POS_Y, -1);
  }

  setFloatLyricPosY(y: number): void {
    this.setConfig(ConfigKeys.FLOAT_LYRIC_POS_Y, y);
  }

  /** 悬浮歌词字号（fp，默认 18，范围 12-32） */
  getFloatLyricFontSize(): number {
    const v = this.getNumber(ConfigKeys.FLOAT_LYRIC_FONT_SIZE, 18);
    return v >= 12 && v <= 32 ? v : 18;
  }

  /** 悬浮歌词字体颜色（#AARRGGBB，默认白色） */
  getFloatLyricColor(): string {
    const v = this.getString(ConfigKeys.FLOAT_LYRIC_COLOR, '#FFFFFFFF');
    return v.length > 0 ? v : '#FFFFFFFF';
  }

  /** 悬浮歌词背景样式：dark 深色 / light 浅色 / cover 封面（默认 dark） */
  getFloatLyricBg(): string {
    const v = this.getString(ConfigKeys.FLOAT_LYRIC_BG, 'dark');
    return v === 'light' || v === 'cover' ? v : 'dark';
  }

  /** 悬浮歌词翻译行开关（默认开启） */
  getFloatLyricShowTranslation(): boolean {
    return this.getBoolean(ConfigKeys.FLOAT_LYRIC_SHOW_TRANSLATION, true);
  }

  /** 悬浮歌词画中画窗口高度（px，默认 80，范围 60-200） */
  getFloatLyricWindowSize(): number {
    const v = this.getNumber(ConfigKeys.FLOAT_LYRIC_WINDOW_SIZE, 80);
    return v >= 60 && v <= 200 ? v : 80;
  }

  getPluginSubscribeUrl(): string {
    return this.getString(ConfigKeys.PLUGIN_SUBSCRIBE_URL, '');
  }

  /** 检查更新：下载新版本时优先走国内代理加速（默认关闭：直连优先，代理仅作回退） */
  getUpdateProxyDownload(): boolean {
    return this.getBoolean(ConfigKeys.UPDATE_PROXY_DOWNLOAD, false);
  }

  setUpdateProxyDownload(enabled: boolean): void {
    this.setConfig(ConfigKeys.UPDATE_PROXY_DOWNLOAD, enabled);
  }

  /** 更新日志已展示到的版本号（空 = 尚未记录，首次安装） */
  getUpdateLastChangelogVersion(): string {
    return this.getString(ConfigKeys.UPDATE_LAST_CHANGELOG_VERSION, '');
  }

  setUpdateLastChangelogVersion(version: string): void {
    this.setConfig(ConfigKeys.UPDATE_LAST_CHANGELOG_VERSION, version);
  }

  /** 主题色（空串 = 跟随系统） */
  getAppearanceThemeColor(): string {
    return this.getString(ConfigKeys.APPEARANCE_THEME_COLOR, '');
  }

  /** 渐变主题开关（默认开启） */
  getGradientThemeEnabled(): boolean {
    return this.getBoolean(ConfigKeys.APPEARANCE_GRADIENT_ENABLED, true);
  }

  /** 渐变主题预设下标：0 经典 / 1 晨曦 / 2 静海（越界回落 0） */
  getGradientThemeIndex(): number {
    const v = this.getNumber(ConfigKeys.APPEARANCE_GRADIENT_INDEX, 0);
    return v === 1 || v === 2 ? v : 0;
  }

  /** 全局卡片透明（默认关闭） */
  getCardTransparent(): boolean {
    return this.getBoolean(ConfigKeys.APPEARANCE_CARD_TRANSPARENT, false);
  }

  /** 深浅模式：system / light / dark */
  getAppearanceColorMode(): string {
    const v = this.getString(ConfigKeys.APPEARANCE_COLOR_MODE, 'system');
    return v === 'light' || v === 'dark' ? v : 'system';
  }

  /** 沉浸光感材质：immersive / adaptive / none */
  getAppearanceMaterialType(): string {
    const v = this.getString(ConfigKeys.APPEARANCE_MATERIAL_TYPE, 'immersive');
    return v === 'adaptive' || v === 'none' ? v : 'immersive';
  }

  /** 底部栏排列模式：1 上下两排 / 0 单排 */
  getAppearanceBarLayoutMode(): number {
    return this.getNumber(ConfigKeys.APPEARANCE_BAR_LAYOUT_MODE, 1) === 0 ? 0 : 1;
  }

  /** 播放页展开/收起一镜到底动画 */
  getPlayerExpandAnim(): boolean {
    return this.getBoolean(ConfigKeys.APPEARANCE_PLAYER_EXPAND_ANIM, true);
  }

  /** Tab 切换过渡动画 */
  getTabSwitchAnim(): boolean {
    return this.getBoolean(ConfigKeys.APPEARANCE_TAB_SWITCH_ANIM, true);
  }

  /** 智感握姿（适人握持） */
  getSmartReachEnabled(): boolean {
    return this.getBoolean(ConfigKeys.APPEARANCE_SMART_REACH, false);
  }

  /** 车载模式（手动开启驾驶界面；连接车机时无论开关与否均自动进入） */
  getCarModeEnabled(): boolean {
    return this.getBoolean(ConfigKeys.APPEARANCE_CAR_MODE, false);
  }

  setCarModeEnabled(enabled: boolean): void {
    this.setConfig(ConfigKeys.APPEARANCE_CAR_MODE, enabled);
  }

  /** 屏幕方向：portrait / landscape / system */
  getAppearanceOrientation(): string {
    const v = this.getString(ConfigKeys.APPEARANCE_ORIENTATION, 'system');
    return v === 'portrait' || v === 'landscape' ? v : 'system';
  }

  /** 本地音乐自动匹配音乐封面（导入时提取内嵌封面并回填网络封面） */
  getLocalMusicAutoMatchCover(): boolean {
    return this.getBoolean(ConfigKeys.LOCAL_MUSIC_AUTO_MATCH_COVER, true);
  }

  /** 匹配封面后写入音频文件内嵌标签（单曲手动/自动与批量搜索统一开关，默认关闭） */
  getCoverWriteToFile(): boolean {
    return this.getBoolean(ConfigKeys.COVER_WRITE_TO_FILE, false);
  }

  // ---------- 均衡器 ----------

  /** 均衡器开关（默认关闭） */
  getEqEnabled(): boolean {
    return this.getBoolean(ConfigKeys.EQ_ENABLED, false);
  }

  setEqEnabled(enabled: boolean): void {
    this.setConfig(ConfigKeys.EQ_ENABLED, enabled);
  }

  /** 均衡器预设名（自定义 = 'custom'，默认 'default'） */
  getEqPreset(): string {
    const v = this.getString(ConfigKeys.EQ_PRESET, 'default');
    return v.length > 0 ? v : 'default';
  }

  setEqPreset(preset: string): void {
    this.setConfig(ConfigKeys.EQ_PRESET, preset);
  }

  /** 均衡器 10 段增益（dB，逗号分隔存储；无效回退全 0） */
  getEqGains(): Array<number> {
    const raw = this.getString(ConfigKeys.EQ_GAINS, '');
    if (raw.length === 0) {
      return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    }
    const parts = raw.split(',');
    const gains: Array<number> = [];
    for (const p of parts) {
      const v = Number(p);
      gains.push(Number.isNaN(v) ? 0 : v);
    }
    if (gains.length !== 10) {
      return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    }
    return gains;
  }

  setEqGains(gains: Array<number>): void {
    const parts: Array<string> = [];
    for (const g of gains) {
      parts.push(g.toString());
    }
    this.setConfig(ConfigKeys.EQ_GAINS, parts.join(','));
  }

  /** 用户保存的均衡器预设（JSON 字符串，形如 [{"name":"我的预设","gains":[1,2,...]}]） */
  getEqUserPresets(): string {
    return this.getString(ConfigKeys.EQ_USER_PRESETS, '');
  }

  setEqUserPresets(json: string): void {
    this.setConfig(ConfigKeys.EQ_USER_PRESETS, json);
  }

  /** 沉浸光感材质等级：exquisite 精致 / gentle 轻柔 / smooth 顺滑 / adaptive 跟随系统 */
  getAppearanceMaterialLevel(): string {
    const v = this.getString(ConfigKeys.APPEARANCE_MATERIAL_LEVEL, 'adaptive');
    return v === 'exquisite' || v === 'gentle' || v === 'smooth' ? v : 'adaptive';
  }

  /** APP 图标：default 默认 / alternative 备选（对应 app.json5 alternateIcons） */
  getAppearanceAppIcon(): string {
    return this.getString(ConfigKeys.APPEARANCE_APP_ICON, 'default') === 'alternative' ? 'alternative' : 'default';
  }

  /** 播放页封面样式（实验功能）：default 圆角方形 / circle 圆形 / vinyl 黑胶唱片 */
  getCoverStyle(): string {
    const v = this.getString(ConfigKeys.APPEARANCE_COVER_STYLE, 'default');
    return v === 'circle' || v === 'vinyl' ? v : 'default';
  }

  setCoverStyle(style: string): void {
    this.setConfig(ConfigKeys.APPEARANCE_COVER_STYLE, style);
  }

  /** 桌面歌词可编辑（默认关闭：锁定状态只跟随播放，不影响点击穿透） */
  getFloatLyricEditable(): boolean {
    return this.getBoolean(ConfigKeys.FLOAT_LYRIC_EDITABLE, false);
  }

  setFloatLyricEditable(on: boolean): void {
    this.setConfig(ConfigKeys.FLOAT_LYRIC_EDITABLE, on);
  }

  /** 本地音乐导入时尝试匹配歌词与封面（内嵌优先，无法匹配回退网络；默认开启） */
  getLocalMusicAutoMatchMeta(): boolean {
    return this.getBoolean(ConfigKeys.LOCAL_MUSIC_AUTO_MATCH_META, true);
  }

  setLocalMusicAutoMatchMeta(on: boolean): void {
    this.setConfig(ConfigKeys.LOCAL_MUSIC_AUTO_MATCH_META, on);
  }

  // ---------- 华为账号（登录态本地存储；不参与备份导入导出） ----------

  getAccountDisplayName(): string {
    return this.getString(ConfigKeys.ACCOUNT_DISPLAY_NAME, '');
  }

  setAccountDisplayName(name: string): void {
    this.setConfig(ConfigKeys.ACCOUNT_DISPLAY_NAME, name);
  }

  getAccountAvatarUri(): string {
    return this.getString(ConfigKeys.ACCOUNT_AVATAR_URI, '');
  }

  setAccountAvatarUri(uri: string): void {
    this.setConfig(ConfigKeys.ACCOUNT_AVATAR_URI, uri);
  }

  getAccountUnionId(): string {
    return this.getString(ConfigKeys.ACCOUNT_UNION_ID, '');
  }

  setAccountUnionId(unionId: string): void {
    this.setConfig(ConfigKeys.ACCOUNT_UNION_ID, unionId);
  }

  getAccountLoginTime(): number {
    return this.getNumber(ConfigKeys.ACCOUNT_LOGIN_TIME, 0);
  }

  setAccountLoginTime(ts: number): void {
    this.setConfig(ConfigKeys.ACCOUNT_LOGIN_TIME, ts);
  }

  // ---------- 听歌等级 / 个性签名 ----------

  /** 累计听歌时长（秒） */
  getListenTotalSeconds(): number {
    const v = this.getNumber(ConfigKeys.LISTEN_TOTAL_SECONDS, 0);
    return v > 0 ? v : 0;
  }

  setListenTotalSeconds(seconds: number): void {
    this.setConfig(ConfigKeys.LISTEN_TOTAL_SECONDS, seconds);
  }

  /** 个性签名 */
  getUserSignature(): string {
    return this.getString(ConfigKeys.USER_SIGNATURE, '');
  }

  setUserSignature(signature: string): void {
    this.setConfig(ConfigKeys.USER_SIGNATURE, signature);
  }
}

export const appConfig = new AppConfig();
