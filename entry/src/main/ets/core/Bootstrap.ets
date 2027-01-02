import { FileUtils } from '../utils/FileUtils';
import { JsonUtil } from '../utils/JsonUtil';
import { PathConst } from '../common/PathConst';
import { MusicItem } from '../common/model/MediaTypes';
import { KVStore } from '../infra/KVStore';
import { PersistStatus } from './PersistStatus';
import { appConfig } from './AppConfig';
import { musicSheet } from './MusicSheet';
import { musicHistory } from './MusicHistory';
import { localMusicSheet } from './LocalMusicSheet';
import { trackPlayer } from './TrackPlayer';
import { SourceBindingSync } from './SourceBindingSync';
import { mediaSession } from './MediaSession';
import { lyricManager } from './LyricManager';
import { ScheduleClose } from '../utils/ScheduleClose';
import { pluginManager } from '../plugin/PluginManager';
import { SmartReach } from '../utils/SmartReach';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { hdsMaterial } from '@kit.UIDesignKit';
import { ContextHolder } from '../common/ContextHolder';
import { OrientationUtils } from '../utils/OrientationUtils';
import { appState, themeColorOf } from '../entryability/AppState';
import { audioCacheProxy } from './AudioCacheProxy';
import { WebDav } from './WebDav';
import { Backup } from './Backup';
import { ResumeMode } from '../common/Consts';
import { Log } from '../utils/Log';

/**
 * 应用启动编排（移植自 src/entry/bootstrap/bootstrap.ts，仅后端部分）
 * 顺序：目录 -> 配置/歌单/历史 -> 插件 -> 播放器/媒体会话 -> 本地音乐 -> 非阻塞收尾
 */
export class Bootstrap {
  private static readonly PLUGIN_UPDATE_INTERVAL_MS = 86400000;
  /** 待从 WebDAV 恢复的标记文件（EntryBackupAbility 在系统恢复回调里写入） */
  private static readonly PENDING_RESTORE_FLAG: string = 'pending_webdav_restore.flag';

  private static inited: boolean = false;
  /** 首次完整初始化的 Promise（并发调用复用，避免重复初始化） */
  private static setupPromise: Promise<void> | null = null;

  static isInited(): boolean {
    return Bootstrap.inited;
  }

  /**
   * 执行完整初始化（幂等；失败时 Promise 拒绝，与 RN Fatal 态一致不自动重试）
   * 桌面卡片冷启动控制与应用页启动可能并发触发首次初始化，进行中的调用复用同一 Promise
   */
  static setup(): Promise<void> {
    if (Bootstrap.setupPromise !== null) {
      return Bootstrap.setupPromise;
    }
    if (Bootstrap.inited) {
      // 进程未死、Ability 重建：媒体会话可能已随旧 Ability 销毁被释放，需补建
      return mediaSession.setup();
    }
    Bootstrap.setupPromise = Bootstrap.doSetup();
    return Bootstrap.setupPromise;
  }

  private static async doSetup(): Promise<void> {
    Bootstrap.inited = true;
    try {
      await Bootstrap.runSetup();
    } finally {
      // 结束后清空：后续调用走 inited 分支（补建媒体会话），与原重复调用语义一致
      Bootstrap.setupPromise = null;
    }
  }

  private static async runSetup(): Promise<void> {
    // 1. 数据目录（EntryAbility 已建，此处幂等兜底）
    Bootstrap.setupFolder();

    // 1.1 音频缓存代理：清扫 .tmp 拘留 + 索引与目录一致性修正
    //     （对齐 RN react-native-track-player SimpleCache 行为）
    audioCacheProxy.reconcileOnStartup();

    // 2. 配置 + 数据域
    await Promise.all([
      appConfig.setup(),
      musicSheet.setup(),
      musicHistory.setup()
    ]);

    // 2.1 外观设置恢复（深浅模式/材质/底部栏布局/主题色/动画开关）
    Bootstrap.applyAppearance();

    // 3. 插件
    await pluginManager.setup();

    // 3.1 伪备份恢复：系统备份恢复（换机 / 重装且登录同一华为账号）后自动拉取 WebDAV 备份
    await Bootstrap.autoRestoreFromWebdav();

    // 4. 本地音乐（须先于播放器恢复：接续跨设备重定向依赖本机本地曲库就绪）
    await localMusicSheet.setup();
    // 历史数据迁移：旧版「已下载」歌单条目并入本地音乐（下载功能已移除）
    await Bootstrap.mergeLegacyDownloadedSheet();

    // 5. 播放器 + 媒体会话 + 歌词 + 定时关闭
    await trackPlayer.setupTrackPlayer();
    // 6.0 后台同步音源绑定：插件更新/删除后失效旧直链缓存，歌单里丢失插件的歌曲自动重新匹配
    SourceBindingSync.syncInBackground();
    await mediaSession.setup();
    lyricManager.setup();
    ScheduleClose.setup();

    // 6. 非阻塞收尾
    Bootstrap.extraMakeup().catch(() => {
    });
  }

  /**
   * 伪备份恢复：应用数据（音源脚本 / 歌单 / 听歌统计）体量大，不交给系统云备份，
   * 真正的数据放在 WebDAV。系统备份恢复（换机 / 重装且登录同一华为账号）时
   * EntryBackupAbility.onRestore 会落一个标记文件，这里读到标记就自动拉一次 WebDAV
   * 备份并恢复；标记先删后做，保证无论成败都只尝试一次，不拖慢后续每次启动。
   */
  private static async autoRestoreFromWebdav(): Promise<void> {
    const flagPath = PathConst.dataPath + Bootstrap.PENDING_RESTORE_FLAG;
    if (!FileUtils.exists(flagPath)) {
      return;
    }
    FileUtils.unlink(flagPath);
    if (!WebDav.isConfigured()) {
      appState.restoreNotice = '检测到系统备份恢复，但尚未配置 WebDAV';
      return;
    }
    try {
      const result = await WebDav.restore();
      if (!result.ok || result.data.length === 0) {
        appState.restoreNotice = result.notFound ? 'WebDAV 上暂无可恢复的备份' : '自动恢复失败，可在设置中手动恢复';
        return;
      }
      const count = await Backup.resume(result.data, ResumeMode.Append);
      // 备份中的外观设置需要重新落到全局状态（否则要等下次启动才生效）
      Bootstrap.applyAppearance();
      appState.restoreNotice = count > 0
        ? '已自动从 WebDAV 恢复 ' + count.toString() + ' 个歌单'
        : '已自动从 WebDAV 恢复备份';
    } catch (e) {
      appState.restoreNotice = '自动恢复失败，可在设置中手动恢复';
      Log.error('自动恢复 WebDAV 备份失败: ' + (e instanceof Error ? e.message : ''));
    }
  }

  /** 恢复外观相关设置到全局状态 */
  private static applyAppearance(): void {
    // 深浅模式
    try {
      const mode = appConfig.getAppearanceColorMode();
      let colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
      if (mode === 'light') {
        colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      } else if (mode === 'dark') {
        colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      }
      ContextHolder.get().getApplicationContext().setColorMode(colorMode);
    } catch (e) {
      // 静默失败，跟随系统
    }
    // 沉浸光感材质
    const mt = appConfig.getAppearanceMaterialType();
    if (mt === 'adaptive') {
      appState.materialType = hdsMaterial.MaterialType.ADAPTIVE;
    } else if (mt === 'none') {
      appState.materialType = hdsMaterial.MaterialType.NONE;
    } else {
      appState.materialType = hdsMaterial.MaterialType.IMMERSIVE;
      // 沉浸光感生效时的效果等级（exquisite 精致 / gentle 轻柔 / smooth 顺滑）
      const ml = appConfig.getAppearanceMaterialLevel();
      if (ml === 'exquisite') {
        appState.materialLevel = hdsMaterial.MaterialLevel.EXQUISITE;
      } else if (ml === 'gentle') {
        appState.materialLevel = hdsMaterial.MaterialLevel.GENTLE;
      } else if (ml === 'smooth') {
        appState.materialLevel = hdsMaterial.MaterialLevel.SMOOTH;
      }
    }
    // 底部栏排列模式
    appState.hdsBarLayoutMode = appConfig.getAppearanceBarLayoutMode();
    // 主题色
    appState.accentColor = themeColorOf(appConfig.getAppearanceThemeColor());
    // 渐变主题（个性化-主题色）：开关 / 预设 / 全局卡片透明
    appState.gradientThemeEnabled = appConfig.getGradientThemeEnabled();
    appState.gradientThemeIndex = appConfig.getGradientThemeIndex();
    appState.cardTransparent = appConfig.getCardTransparent();
    // Tab 切换动画
    appState.tabSwitchAnim = appConfig.getTabSwitchAnim();
    // 智感握姿订阅（先恢复开关状态，底部栏 handedness 适配据此渲染）
    appState.smartReachEnabled = appConfig.getSmartReachEnabled();
    // 插件/订阅源列表排序：已开启的总在最前
    appState.pluginEnabledFirst = appConfig.getPluginEnabledFirst();
    SmartReach.setup();
    // 车载模式手动开关（驾驶界面 = 手动开关 || 车机屏检测）
    appState.carModeManual = appConfig.getCarModeEnabled();
    appState.refreshCarMode();
    // 屏幕方向（车载模式强制横屏，由 OrientationUtils 统一处理）
    OrientationUtils.apply(appState.carModeActive);
  }

  /** 旧版「已下载」歌单并入本地音乐（仅执行一次）：下载功能已移除，历史记录不丢弃 */
  private static async mergeLegacyDownloadedSheet(): Promise<void> {
    const store = KVStore.getOrCreate('storage');
    const raw = store.get('DownloadedSheet');
    if (raw.length === 0) {
      return;
    }
    store.set('DownloadedSheet', '');
    const arr = JsonUtil.parseRecordArray(raw);
    if (arr === null || arr.length === 0) {
      return;
    }
    const items: Array<MusicItem> = [];
    for (const rec of arr) {
      items.push(MusicItem.fromRecord(rec));
    }
    await localMusicSheet.addMusic(items);
  }

  /** 初始化数据目录 */
  private static setupFolder(): void {    FileUtils.checkAndCreateDir(PathConst.dataPath);
    FileUtils.checkAndCreateDir(PathConst.logPath);
    FileUtils.checkAndCreateDir(PathConst.cachePath);
    FileUtils.checkAndCreateDir(PathConst.musicCachePath);
    FileUtils.checkAndCreateDir(PathConst.pluginPath);
    FileUtils.checkAndCreateDir(PathConst.lrcCachePath);
    FileUtils.checkAndCreateDir(PathConst.artworkCachePath);
    FileUtils.checkAndCreateDir(PathConst.localLrcPath);
    FileUtils.checkAndCreateDir(PathConst.downloadPath);
    FileUtils.checkAndCreateDir(PathConst.downloadMusicPath);
  }

  /** 不阻塞启动的收尾逻辑（对应 RN extraMakeup） */
  private static async extraMakeup(): Promise<void> {
    // 启动自动续播已在 setupTrackPlayer 的恢复链内完成（seek 到上次进度后再播放），
    // 此处不再调用 play()，避免与恢复链并发重新拉源导致进度被重置

    // 插件自动更新（每 24h 一次，静默失败）
    try {
      if (appConfig.getAutoUpdatePlugin()) {
        const lastUpdated = PersistStatus.getPluginUpdateTime();
        const now = Date.now();
        if (Math.abs(now - lastUpdated) > Bootstrap.PLUGIN_UPDATE_INTERVAL_MS) {
          PersistStatus.setPluginUpdateTime(now);
          const plugins = pluginManager.getEnabledPlugins();
          for (let i = 0; i < plugins.length; ++i) {
            const info = plugins[i].instanceInfo;
            if (info !== null && info.srcUrl.length > 0) {
              try {
                await pluginManager.installPluginFromUrl(
                  info.srcUrl,
                  appConfig.getNotCheckPluginVersion()
                );
              } catch (e) {
                // 静默失败
              }
            }
          }
        }
      }
    } catch (e) {
      // 静默失败
    }
  }
}
