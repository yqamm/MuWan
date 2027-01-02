import { MusicItem } from '../common/model/MediaTypes';
import { SheetItem } from '../common/model/SheetTypes';
import { ShareUtils } from '../utils/ShareUtils';
import { MediaUtils } from '../utils/MediaUtils';
import { trackPlayer } from '../core/TrackPlayer';
import { musicSheet } from '../core/MusicSheet';
import { localMusicSheet } from '../core/LocalMusicSheet';
import { LocalMusicExclusion } from '../core/LocalMusicExclusion';
import { appState } from '../entryability/AppState';
import { DialogManager } from '../utils/DialogUtils';
import { sheetPreferType } from '../utils/BreakpointUtils';
import { LOCAL_PLUGIN_PLATFORM } from '../common/Consts';
import { MusicOptionsSheet } from './MusicOptionsSheet';
import { BatchSheetPicker } from './BatchSheetPicker';
import { MusicRow } from './MusicRow';
import { PreferredSourceStore } from '../core/PreferredSourceStore';
import { uiMaterial } from '@kit.ArkUI';
import { isImmersiveMaterialUsable } from '../utils/UiUtils';

/**
 * 歌曲操作弹窗的上下文（决定 a-h 各条目的可用性）
 * OWN 自建歌单 / SUBSCRIBED 订阅歌单(含榜单/推荐/专辑/歌手/搜索) / LOCAL 本地音乐 / CLOUD 云端歌单
 */
export enum SongActionContext {
  OWN = 0,
  SUBSCRIBED = 1,
  LOCAL = 2,
  CLOUD = 3
}

/**
 * 弹窗内容的形态：
 * DEFAULT 通用（自建歌单 / 订阅歌单 / 本地 / 云端）；
 * SEARCH  搜索结果页专用——不提供「调整歌曲位置 / 复制到歌单 / 移动到歌单 / 删除此歌曲」，
 *         改为更精简的五项（播放 / 添加到歌单 / 加入播放列表 / 分享 / 歌曲相关）。
 */
export enum SongActionMenuVariant {
  DEFAULT = 0,
  SEARCH = 1
}

/** 单曲操作条目（a-h） */
class SongActionSpec {
  key: string = '';
  icon: Resource;
  label: string = '';
  danger: boolean = false;

  constructor(key: string, icon: Resource, label: string, danger: boolean = false) {
    this.key = key;
    this.icon = icon;
    this.label = label;
    this.danger = danger;
  }
}

/** 各上下文可用的条目键（未列出的条目依旧展示但置灰） */
const OWN_ACTIONS: Array<string> = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'];
const SUBSCRIBED_ACTIONS: Array<string> = ['a', 'b', 'd', 'f', 'g'];
const LOCAL_ACTIONS: Array<string> = ['a', 'b', 'c', 'd', 'g', 'h'];
const CLOUD_ACTIONS: Array<string> = ['a', 'b', 'c', 'f', 'g'];

/** 悬浮卡片宽度：定值而非百分比，宽度可预期 */
const CARD_WIDTH: number = 210;

/**
 * 顶部「歌曲行预览卡」宽度。
 * 比操作卡片宽一些（210 → 280），视觉上还原原来"被长按的那一行从列表里浮起来、压在菜单上方"的层次。
 */
const PREVIEW_CARD_WIDTH: number = 280;

/**
 * 歌曲操作弹窗参数（供 bindPopup 使用，宿主为被长按/点三点的歌曲行）。
 *
 * 为什么这里不用 bindContextMenu：
 * 系统上下文菜单会在自定义内容外再套一层"菜单容器"，该容器自带半透明材质（浅色背板/背景虚化）
 * 与投影，且四周留有约 5vp 内边距。即使把 backgroundColor 置为 Color.Transparent、
 * backgroundBlurStyle 置为 BlurStyle.NONE，这层背板仍会被绘制（ContextMenuOptions 也不提供
 * 关闭阴影的开关），于是卡片四周会露出一圈"没扣干净"的残留背景。
 * 改用 bindPopup 后，弹窗自身的背景色、模糊、阴影、圆角全部由我们显式控制，
 * SongActionMenuCard 成为唯一可见的面，其外侧不会再出现任何系统背板。
 *
 * 【重要】builder 参数必须由调用方用箭头函数包一层，写成
 *   `songActionPopupOptions((): void => { this.SongActionMenu(); }, onClose)`
 * 而**不能**直接传 `this.SongActionMenu`。
 * 原因：`@Builder` 成员方法的编译产物内部依赖 `this`（形如 this.observeComponentCreation2）。
 * 直接把它当普通函数参数传进来后，跨过函数边界再被 ArkUI 回调时 `this` 已丢失（undefined），
 * 运行时报 `TypeError: Cannot read property observeComponentCreation2 of undefined` 并直接崩溃。
 * 箭头函数捕获词法 this，再由它调用 `this.SongActionMenu()`，this 才正确。
 * （同理：任何 `@Builder` 成员方法都不能作为裸值传给普通函数。）
 */
export function songActionPopupOptions(builder: CustomBuilder, onClose: () => void): CustomPopupOptions {
  const options: CustomPopupOptions = {
    builder: builder,
    // 出现在宿主歌曲行正下方
    placement: Placement.Bottom,
    enableArrow: false,
    // 弹窗本体全透明：背景由弹窗级系统材质（支持时）或卡片自绘背景（降级时）提供
    popupColor: Color.Transparent,
    backgroundBlurStyle: BlurStyle.NONE,
    shadow: { radius: 0, color: Color.Transparent },
    radius: 0,
    // 保留上下文菜单那样的外圈压暗；点击空白处关闭
    mask: { color: '#33000000' },
    autoCancel: true,
    focusable: true,
    onStateChange: (event): void => {
      if (!event.isVisible) {
        onClose();
      }
    }
  };
  // 系统级菜单材质必须设置在弹窗级（CustomPopupOptions.systemMaterial）才生效；
  // 在弹窗内容里的普通 Column 上设置 ImmersiveMaterial 不生效且会清掉背景色。
  if (isImmersiveMaterialUsable()) {
    options.systemMaterial = new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.REGULAR,
      applyShadow: true,
      colorInvert: false,
      interactive: false
    });
    options.radius = 18;
  }
  return options;
}

/** 条目可用性与本地音乐判断（卡片与操作共用同一套规则） */
export class SongActionRules {
  /** 条目在当前上下文是否可用 */
  static isEnabled(key: string, context: SongActionContext): boolean {
    if (context === SongActionContext.OWN) {
      return OWN_ACTIONS.includes(key);
    }
    if (context === SongActionContext.LOCAL) {
      return LOCAL_ACTIONS.includes(key);
    }
    if (context === SongActionContext.CLOUD) {
      return CLOUD_ACTIONS.includes(key);
    }
    return SUBSCRIBED_ACTIONS.includes(key);
  }

  /** 是否为本地文件（本地音乐/本地插件源/云端文件），不支持换源 */
  static isLocalFile(item: MusicItem, context: SongActionContext): boolean {
    return context === SongActionContext.CLOUD ||
      localMusicSheet.isLocalMusicExisting(item) !== null ||
      item.platform === LOCAL_PLUGIN_PLATFORM;
  }
}

/**
 * 单曲条目动作（页面菜单点击后调用）：
 * 加入播放列表/分享/换源/删除在本类内完成，播放/调整位置/多选由页面按自身列表实现。
 */
export class SongActionOps {
  static addNext(item: MusicItem, toast: (msg: string) => void): void {
    trackPlayer.addNext(item);
    toast('将在下一首播放');
  }

  static share(item: MusicItem, toast: (msg: string) => void): void {
    ShareUtils.shareMusic(item, toast);
  }

  /** 更换音源：弹窗内搜索候选，确认后替换播放队列与歌单中的同曲条目 */
  static changeSource(context: SongActionContext, item: MusicItem, toast: (msg: string) => void): void {
    if (SongActionRules.isLocalFile(item, context)) {
      toast('本地音乐不支持更换音源');
      return;
    }
    DialogManager.changeSourceItem = item;
    DialogManager.changeSourceCandidates = [];
    DialogManager.changeSourceIndex = 0;
    DialogManager.changeSourceConfirm = (index: number): void => {
      const candidates = DialogManager.changeSourceCandidates;
      if (index < 0 || index >= candidates.length) {
        return;
      }
      const target = candidates[index];
      if (trackPlayer.isCurrentMusic(item)) {
        trackPlayer.changeSource(target).then((ok: boolean): void => {
          if (ok) {
            musicSheet.replaceMusicEverywhere(item, target);
            PreferredSourceStore.setPreferred(target);
            toast('已更换为「' + target.platform + '」音源');
          } else {
            toast('「' + target.platform + '」音源不可用，请换一个');
          }
        });
        return;
      }
      // 非播放中：替换队列与歌单条目
      const inQueue = trackPlayer.replaceInQueue(item, target);
      const saved = musicSheet.replaceMusicEverywhere(item, target);
      if (inQueue || saved > 0) {
        PreferredSourceStore.setPreferred(target);
        toast('已更换为「' + target.platform + '」音源');
      } else {
        toast('该歌曲不在播放队列或我的歌单中');
      }
    };
    DialogManager.OpenDialog('更换音源');
  }

  /** 删除此歌曲：本地音乐仅从列表移除（不删文件，并写入排除名单防止扫描复活），自建歌单从歌单移除 */
  static remove(context: SongActionContext, sheetId: string, item: MusicItem, toast: (msg: string) => void): void {
    DialogManager.ConfirmDelete('确定删除「' + item.title + '」吗？', (): void => {
      if (context === SongActionContext.LOCAL) {
        LocalMusicExclusion.excludeItem(item);
        localMusicSheet.removeMusic(item, false).then((): void => {
          toast('已移出本地音乐');
        }).catch((_e: Object): void => {
          toast('删除失败');
        });
        return;
      }
      if (sheetId.length > 0) {
        musicSheet.removeMusic(sheetId, [item]).then((): void => {
          toast('已删除');
        }).catch((_e: Object): void => {
          toast('删除失败');
        });
      }
    });
  }
}

/**
 * 歌曲操作悬浮卡片内容：上方栅格（换源/多选/全选）+ 下方 a-h 列表。
 * 作为 bindPopup 的弹窗内容使用（由页面挂到具体歌曲行上），点击条目通过 onAction 交给页面处理。
 */
@ComponentV2
export struct SongActionMenuCard {
  @Require @Param item: MusicItem;
  @Param context: SongActionContext = SongActionContext.SUBSCRIBED;
  /** 弹窗级系统材质生效时卡片透明（让材质透出）；否则卡片自绘实色背景保证可见 */
  private materialOn: boolean = isImmersiveMaterialUsable();

  aboutToAppear(): void {
    this.materialOn = isImmersiveMaterialUsable();
  }
  /** 所在页面是否支持多选（搜索结果等无批量能力的页面置灰） */
  @Param multiSelectEnabled: boolean = true;
  /** 内容形态（搜索页用 SEARCH：条目更精简、顺序不同） */
  @Param variant: SongActionMenuVariant = SongActionMenuVariant.DEFAULT;
  /** 条目键：a/b/c/d/e/f/g/h + source(换源)/multi(多选)/selectAll(全选) */
  @Event onAction: (key: string) => void = (_key: string): void => {};

  private actionSpecs(): Array<SongActionSpec> {
    // 搜索页：去掉位置调整 / 复制 / 移动 / 删除，新增「添加到歌单」，并调整整体顺序
    if (this.variant === SongActionMenuVariant.SEARCH) {
      return [
        new SongActionSpec('a', $r('sys.symbol.play_circle_fill'), '播放该曲目'),
        new SongActionSpec('d', $r('sys.symbol.plus_square_on_square'), '添加到歌单'),
        new SongActionSpec('b', $r('sys.symbol.plus'), '加入播放列表'),
        new SongActionSpec('f', $r('sys.symbol.share'), '分享歌曲到'),
        new SongActionSpec('g', $r('sys.symbol.info_circle'), '了解歌曲相关')
      ];
    }
    return [
      new SongActionSpec('a', $r('sys.symbol.play_circle_fill'), '播放该曲目'),
      new SongActionSpec('b', $r('sys.symbol.plus'), '加入播放列表'),
      new SongActionSpec('c', $r('sys.symbol.sort'), '调整歌曲位置'),
      new SongActionSpec('d', $r('sys.symbol.plus_square_on_square'), '复制到歌单'),
      new SongActionSpec('e', $r('sys.symbol.folder'), '移动到歌单'),
      new SongActionSpec('f', $r('sys.symbol.share'), '分享歌曲到'),
      new SongActionSpec('g', $r('sys.symbol.info_circle'), '了解歌曲相关'),
      new SongActionSpec('h', $r('sys.symbol.trash'), '删除此歌曲', true)
    ];
  }

  /** 多选是否可用（云端批量操作均不可用；无批量能力的页面由页面显式关闭） */
  private canMultiSelect(): boolean {
    return this.multiSelectEnabled && this.context !== SongActionContext.CLOUD;
  }

  build() {
    Column() {
      Grid() {
        GridItem() {
          this.TopTile($r('sys.symbol.link'), '换源', 'source',
            !SongActionRules.isLocalFile(this.item, this.context))
        }
        GridItem() {
          this.TopTile($r('sys.symbol.checkmark_circle'), '多选', 'multi', this.canMultiSelect())
        }
        GridItem() {
          this.TopTile($r('sys.symbol.list_checkmask'), '全选', 'selectAll', this.canMultiSelect())
        }
      }
      .columnsTemplate('1fr 1fr 1fr')
      .rowsTemplate('1fr')
      .columnsGap(6)
      .width('100%')
      .height(62)
      .padding({ top: 2, bottom: 8 })

      Divider()
        .color($r('sys.color.comp_divider'))

      ForEach(this.actionSpecs(), (spec: SongActionSpec) => {
        this.ActionRow(spec)
      }, (spec: SongActionSpec) => spec.key)
    }
    .width(CARD_WIDTH)
    .backgroundColor(this.materialOn ? Color.Transparent : $r('sys.color.background_secondary'))
    .borderRadius(18)
    .shadow({ radius: 0, color: Color.Transparent })
    .padding({ left: 8, right: 8, top: 10, bottom: 10 })
  }

  @Builder
  TopTile(icon: Resource, label: string, key: string, enabled: boolean) {
    Column({ space: 3 }) {
      Column() {
        SymbolGlyph(icon)
          .fontSize(16)
          .fontColor([$r('sys.color.icon_secondary')])
      }
      .width(34)
      .height(34)
      .borderRadius(10)
      .backgroundColor($r('sys.color.comp_background_tertiary'))
      .justifyContent(FlexAlign.Center)

      Text(label)
        .fontSize(11)
        .fontColor($r('sys.color.font_primary'))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .opacity(enabled ? 1 : 0.35)
    .onClick(() => {
      if (enabled) {
        this.onAction(key);
      }
    })
  }

  @Builder
  ActionRow(spec: SongActionSpec) {
    Row() {
      Text(spec.label)
        .fontSize(14)
        .fontColor(spec.danger ? Color.Red : $r('sys.color.font_primary'))
      SymbolGlyph(spec.icon)
        .fontSize(18)
        .fontColor([spec.danger ? Color.Red : $r('sys.color.icon_secondary')])
    }
    .width('100%')
    .height(40)
    .justifyContent(FlexAlign.SpaceBetween)
    .opacity(SongActionRules.isEnabled(spec.key, this.context) ? 1 : 0.35)
    .onClick(() => {
      if (SongActionRules.isEnabled(spec.key, this.context)) {
        this.onAction(spec.key);
      }
    })
  }
}

/**
 * 弹窗内容 = 上方「歌曲行预览卡」+ 下方「操作卡片」。
 *
 * 为什么需要这张预览卡：
 * 原来用 bindContextMenu 时，系统通过 `preview: MenuPreviewMode.IMAGE` 自动把被长按的歌曲行
 * 快照浮在菜单上方，让用户一眼知道"正在操作哪一首"。改用 bindPopup 后系统不再提供该预览
 * （这是换取"干净背景"的代价），所以这里用列表行同一套 `MusicRow` 组件把那一行画回来，
 * 外观与列表里的那一行完全一致，只是不响应点击（纯展示）。
 */
@ComponentV2
export struct SongActionPopupContent {
  @Require @Param item: MusicItem;
  @Param context: SongActionContext = SongActionContext.SUBSCRIBED;
  /** 所在页面是否支持多选（搜索结果等无批量能力的页面置灰） */
  @Param multiSelectEnabled: boolean = true;
  /** 内容形态（搜索页用 SEARCH） */
  @Param variant: SongActionMenuVariant = SongActionMenuVariant.DEFAULT;
  /** 条目键：a/b/c/d/e/f/g/h + source(换源)/multi(多选)/selectAll(全选) */
  @Event onAction: (key: string) => void = (_key: string): void => {};
  /** 弹窗级系统材质生效时卡片透明；否则自绘实色背景保证可见 */
  private materialOn: boolean = isImmersiveMaterialUsable();

  aboutToAppear(): void {
    this.materialOn = isImmersiveMaterialUsable();
  }

  @Builder
  PreviewCard() {
    Column() {
      // 复用列表行组件：封面 / 标题 / 来源标签 / 歌手·专辑 / 时长，与列表里那一行外观一致
      MusicRow({
        item: this.item,
        showCheckbox: false,
        showDuration: true,
        showPlatform: true,
        showMore: false,
        showDivider: false,
        usePaddingHeight: true,
        tapCount: 1
      })
    }
    .width(PREVIEW_CARD_WIDTH)
    .backgroundColor(this.materialOn ? Color.Transparent : $r('sys.color.background_secondary'))
    .borderRadius(18)
    .shadow({ radius: 0, color: Color.Transparent })
    .clip(true)
  }

  build() {
    Column({ space: 8 }) {
      this.PreviewCard()

      SongActionMenuCard({
        item: this.item,
        context: this.context,
        multiSelectEnabled: this.multiSelectEnabled,
        variant: this.variant,
        onAction: (key: string): void => {
          this.onAction(key);
        }
      })
    }
    .alignItems(HorizontalAlign.Center)
  }
}

/**
 * 单项操作的二级半模态宿主（常驻挂载于页面）：
 * 「了解歌曲相关」歌曲操作面板 + 「复制/移动到歌单」歌单选择器。
 * 不放在上下文菜单内部——菜单关闭后其内容会被销毁，二级弹窗将无法弹出。
 */
@ComponentV2
export struct SongActionSheets {
  /** 操作目标（复制/移动到歌单） */
  @Param item: MusicItem = new MusicItem();
  @Param context: SongActionContext = SongActionContext.SUBSCRIBED;
  /** 当前歌单 id（移动时从源歌单移除；非歌单场景为空） */
  @Param sheetId: string = '';
  /** 「了解歌曲相关」面板 */
  @Param showInfo: boolean = false;
  @Param infoItem: MusicItem = new MusicItem();
  /** 复制/移动到歌单选择器 */
  @Param showPicker: boolean = false;
  @Param pickerMove: boolean = false;
  @Event onInfoClose: () => void = (): void => {};
  @Event onPickerClose: () => void = (): void => {};
  @Event onToast: (msg: string) => void = (_msg: string): void => {};

  private getUserSheets(): Array<SheetItem> {
    const result: Array<SheetItem> = [];
    for (const sheet of musicSheet.sheets) {
      if (sheet.id === musicSheet.defaultSheet.id) {
        continue;
      }
      result.push(sheet);
    }
    return result;
  }

  private async pickSheet(sheet: SheetItem): Promise<void> {
    this.onPickerClose();
    const target = this.item;
    try {
      if (!this.pickerMove) {
        const existing = musicSheet.getMusicList(sheet.id);
        for (const it of existing) {
          if (MediaUtils.isSameMediaItem(it, target)) {
            this.onToast('歌曲已在「' + sheet.title + '」中');
            return;
          }
        }
        await musicSheet.addMusic(sheet.id, target);
        this.onToast('已复制到「' + sheet.title + '」');
        return;
      }
      await musicSheet.addMusic(sheet.id, target);
      if (this.sheetId.length > 0) {
        await musicSheet.removeMusic(this.sheetId, [target]);
      }
      this.onToast('已移动到「' + sheet.title + '」');
    } catch (_e) {
      this.onToast('操作失败');
    }
  }

  build() {
    Column() {
      Column()
        .width('100%')
        .height(0)
        .bindSheet(!!this.showPicker, this.PickerBuilder(), {
          scrollSizeMode: ScrollSizeMode.CONTINUOUS, detents: [SheetSize.MEDIUM, SheetSize.LARGE],
          dragBar: true, preferType: sheetPreferType(),
          onWillDisappear: () => {
            this.onPickerClose();
            appState.isForegroundBlur = false;
          },
          onWillAppear: () => {
            appState.isForegroundBlur = true;
          }
        })

      MusicOptionsSheet({
        optionsItem: this.infoItem,
        show: this.showInfo,
        localListMode: this.context === SongActionContext.LOCAL,
        onClose: (): void => {
          this.onInfoClose();
        }
      })
    }
    .width('100%')
    .height(0)
  }

  @Builder
  PickerBuilder() {
    BatchSheetPicker({
      title: this.pickerMove ? '移动到歌单' : '复制歌曲到',
      sheets: this.getUserSheets(),
      onPick: (sheet: SheetItem): void => {
        this.pickSheet(sheet);
      }
    })
  }
}

/** 多选模式下长按已选卡片弹出的批量操作弹窗 */
export enum BatchActionKey {
  COPY = 'copy',
  MOVE = 'move',
  SOURCE = 'source',
  DELETE = 'delete'
}

class BatchActionSpec {
  key: string = '';
  icon: Resource;
  label: string = '';
  danger: boolean = false;

  constructor(key: string, icon: Resource, label: string, danger: boolean = false) {
    this.key = key;
    this.icon = icon;
    this.label = label;
    this.danger = danger;
  }
}

@ComponentV2
export struct BatchSongActionSheet {
  @Param show: boolean = false;
  @Param context: SongActionContext = SongActionContext.OWN;
  /** 已选歌曲数 */
  @Param count: number = 0;
  @Event onClose: () => void = (): void => {};
  @Event onCopy: () => void = (): void => {};
  @Event onMove: () => void = (): void => {};
  @Event onChangeSource: () => void = (): void => {};
  @Event onDelete: () => void = (): void => {};

  private actionSpecs(): Array<BatchActionSpec> {
    return [
      new BatchActionSpec(BatchActionKey.COPY, $r('sys.symbol.plus_square_on_square'), '复制歌曲到'),
      new BatchActionSpec(BatchActionKey.MOVE, $r('sys.symbol.folder'), '移动到歌单'),
      new BatchActionSpec(BatchActionKey.SOURCE, $r('sys.symbol.link'), '歌曲均换源'),
      new BatchActionSpec(BatchActionKey.DELETE, $r('sys.symbol.trash'), '删除此歌曲', true)
    ];
  }

  private isEnabled(key: string): boolean {
    const ctx = this.context;
    if (key === BatchActionKey.COPY) {
      return ctx === SongActionContext.OWN || ctx === SongActionContext.SUBSCRIBED ||
        ctx === SongActionContext.LOCAL;
    }
    if (key === BatchActionKey.MOVE) {
      return ctx === SongActionContext.OWN;
    }
    if (key === BatchActionKey.SOURCE) {
      return ctx === SongActionContext.SUBSCRIBED;
    }
    if (key === BatchActionKey.DELETE) {
      return ctx === SongActionContext.OWN || ctx === SongActionContext.LOCAL;
    }
    return false;
  }

  private handle(key: string): void {
    if (!this.isEnabled(key)) {
      return;
    }
    if (key === BatchActionKey.COPY) {
      this.onCopy();
    } else if (key === BatchActionKey.MOVE) {
      this.onMove();
    } else if (key === BatchActionKey.SOURCE) {
      this.onChangeSource();
    } else {
      this.onDelete();
    }
  }

  build() {
    Column()
      .width('100%')
      .height(0)
      .bindSheet(!!this.show, this.SheetBuilder(), {
        scrollSizeMode: ScrollSizeMode.CONTINUOUS,
        detents: [SheetSize.FIT_CONTENT],
        dragBar: false,
        showClose: false,
        backgroundColor: Color.Transparent,
        preferType: sheetPreferType(),
        onWillDisappear: () => {
          this.onClose();
          appState.isForegroundBlur = false;
        },
        onWillAppear: () => {
          appState.isForegroundBlur = true;
        }
      })
  }

  @Builder
  SheetBuilder() {
    Column() {
      Column() {
        Text('已选 ' + this.count.toString() + ' 首歌曲')
          .fontSize(13)
          .fontColor($r('sys.color.font_tertiary'))
          .width('100%')
          .padding({ bottom: 4 })

        ForEach(this.actionSpecs(), (spec: BatchActionSpec) => {
          Row() {
            Text(spec.label)
              .fontSize(14)
              .fontColor(spec.danger ? Color.Red : $r('sys.color.font_primary'))
            SymbolGlyph(spec.icon)
              .fontSize(18)
              .fontColor([spec.danger ? Color.Red : $r('sys.color.icon_secondary')])
          }
          .width('100%')
          .height(40)
          .justifyContent(FlexAlign.SpaceBetween)
          .opacity(this.isEnabled(spec.key) ? 1 : 0.35)
          .onClick(() => {
            this.handle(spec.key);
          })
        }, (spec: BatchActionSpec) => spec.key)
      }
      .width(CARD_WIDTH)
      .backgroundColor($r('sys.color.background_secondary'))
      .borderRadius(18)
      .padding({ left: 12, right: 12, top: 12, bottom: 12 })
      .margin({ bottom: 12 + appState.bottomRect })
    }
    .width('100%')
  }
}
