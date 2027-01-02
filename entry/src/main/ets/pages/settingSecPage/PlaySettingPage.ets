import { CommonNav, ScrollToTopYOffset, titleBarOf } from '../../view/CommonNav';
import { appState, cardBgColor } from '../../entryability/AppState';
import { appConfig, ConfigKeys } from '../../core/AppConfig';
import { BarScrollHelper, IsApiVersion_24 } from '../../utils/BarScrollHelper';
import { floatLyricManager } from '../../core/FloatLyricManager';
import { showUiToast } from '../../utils/UiUtils';

/**
 * 播放设置页面
 * 播放：允许移动网络可播放 / 启动软件自动播放 / 中断播放后续播 /
 *      播放失败时停止播放 / 播放失败时尝试更换音源
 * 歌词：歌词自动补全 / 桌面歌词（含锁定、可编辑）
 * 本地音乐：尝试匹配歌词与封面
 * 条目一律不加前置图标；开关类条目右侧 Toggle
 * 适人握持：左手握持时开关镜像到行首，文本右对齐
 */
@ComponentV2
export struct PlaySettingPage {
  scroller: Scroller = new Scroller();
  @Local useCellularPlay: boolean = appConfig.getUseCellularNetworkPlay();
  @Local autoPlayWhenAppStart: boolean = appConfig.getAutoPlayWhenAppStart();
  /** 中断播放后续播（音频焦点被短暂抢占后自动恢复） */
  @Local notInterrupt: boolean = appConfig.getNotInterrupt();
  @Local autoStopWhenError: boolean = appConfig.getAutoStopWhenError();
  @Local tryChangeSource: boolean = appConfig.getTryChangeSourceWhenPlayFail();
  /** 播放失败换源超时 10s 自动跳过（默认开启） */
  @Local skipOnSourceSwitchTimeout: boolean = appConfig.getSkipOnSourceSwitchTimeout();
  @Local autoSearchLyric: boolean = appConfig.getLyricAutoSearchLyric();
  /** 桌面歌词开关（与播放页「更多」同一状态源 floatLyricManager） */
  @Local floatLyricOn: boolean = floatLyricManager.enabled;
  /** 桌面歌词可编辑 */
  @Local floatLyricEditable: boolean = appConfig.getFloatLyricEditable();
  /** 本地音乐：尝试匹配歌词与封面（导入时内嵌优先，失败回退网络） */
  @Local autoMatchMeta: boolean = appConfig.getLocalMusicAutoMatchMeta();

  aboutToAppear(): void {
    this.refreshFloatLyricState();
  }

  /** 进入本页时重新取一次共用开关状态（播放页「更多」里也可能改） */
  private refreshFloatLyricState(): void {
    this.floatLyricOn = floatLyricManager.enabled;
    this.floatLyricEditable = appConfig.getFloatLyricEditable();
    this.autoSearchLyric = appConfig.getLyricAutoSearchLyric();
  }

  private showToast(message: string): void {
    showUiToast(this.getUIContext(), message);
  }

  /** 开关设置行：文本 + 开关；适人握持左手时开关镜像到行首、文本右对齐 */
  @Builder
  ToggleRowBuilder(label: string, isOn: boolean, onToggle: (isOn: boolean) => void) {
    Row({ space: 12 }) {
      if (appState.holdingHand === 'left') {
        Toggle({ type: ToggleType.Switch, isOn: isOn })
          .selectedColor(appState.accentColor)
          .onChange((v: boolean) => {
            onToggle(v);
          })
      }
      Text(label)
        .fontSize(15)
        .fontColor($r('sys.color.font_primary'))
        .layoutWeight(1)
        .textAlign(appState.holdingHand === 'left' ? TextAlign.End : TextAlign.Start)
      if (appState.holdingHand !== 'left') {
        Toggle({ type: ToggleType.Switch, isOn: isOn })
          .selectedColor(appState.accentColor)
          .onChange((v: boolean) => {
            onToggle(v);
          })
      }
    }
    .width('100%')
    .height(52)
  }

  /** 开关设置行（带小字说明）：适人握持左手时开关镜像到行首、文本右对齐 */
  @Builder
  ToggleRowSubBuilder(label: string, subtitle: string, isOn: boolean, onToggle: (isOn: boolean) => void) {
    Row({ space: 12 }) {
      if (appState.holdingHand === 'left') {
        Toggle({ type: ToggleType.Switch, isOn: isOn })
          .selectedColor(appState.accentColor)
          .onChange((v: boolean) => {
            onToggle(v);
          })
      }
      Column({ space: 2 }) {
        Text(label)
          .fontSize(15)
          .fontColor($r('sys.color.font_primary'))
        Text(subtitle)
          .fontSize(11)
          .fontColor($r('sys.color.font_tertiary'))
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(appState.holdingHand === 'left' ? HorizontalAlign.End : HorizontalAlign.Start)
      if (appState.holdingHand !== 'left') {
        Toggle({ type: ToggleType.Switch, isOn: isOn })
          .selectedColor(appState.accentColor)
          .onChange((v: boolean) => {
            onToggle(v);
          })
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
  }

  build() {
    CommonNav({
      titleBarOp: titleBarOf('播放设置'),
      scroller: this.scroller,
      doubleTapToTop: true,
      scrollToTopYOffset: ScrollToTopYOffset()
    }) {
      Stack({ alignContent: Alignment.Top }) {
        List({ scroller: this.scroller, space: 12 }) {
          // 小标题
          ListItem() {
            Text('播放')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_secondary'))
              .width('100%')
          }

          ListItem() {
            Column() {
              // 允许移动网络可播放
              this.ToggleRowBuilder('允许移动网络可播放',
                this.useCellularPlay, (isOn: boolean): void => {
                  this.useCellularPlay = isOn;
                  appConfig.setConfig(ConfigKeys.USE_CELLULAR_NETWORK_PLAY, isOn);
                })

              Divider()
                .DividerStyle()

              // 启动软件自动播放
              this.ToggleRowBuilder('启动软件自动播放',
                this.autoPlayWhenAppStart, (isOn: boolean): void => {
                  this.autoPlayWhenAppStart = isOn;
                  appConfig.setConfig(ConfigKeys.AUTO_PLAY_WHEN_APP_START, isOn);
                })

              Divider()
                .DividerStyle()

              // 中断播放后续播（音频焦点被短暂抢占后自动恢复播放）
              this.ToggleRowBuilder('中断播放后续播',
                this.notInterrupt, (isOn: boolean): void => {
                  this.notInterrupt = isOn;
                  appConfig.setConfig(ConfigKeys.NOT_INTERRUPT, isOn);
                })

              Divider()
                .DividerStyle()

              // 播放失败时停止播放
              this.ToggleRowBuilder('播放失败时停止播放',
                this.autoStopWhenError, (isOn: boolean): void => {
                  this.autoStopWhenError = isOn;
                  appConfig.setConfig(ConfigKeys.AUTO_STOP_WHEN_ERROR, isOn);
                })

              Divider()
                .DividerStyle()

              // 播放失败时尝试更换音源
              this.ToggleRowBuilder('播放失败时尝试更换音源',
                this.tryChangeSource, (isOn: boolean): void => {
                  this.tryChangeSource = isOn;
                  appConfig.setConfig(ConfigKeys.TRY_CHANGE_SOURCE_WHEN_PLAY_FAIL, isOn);
                })

              Divider()
                .DividerStyle()

              // 换源超过 10s 仍未成功则自动跳下一首，避免长时间卡在"正在加载"
              this.ToggleRowBuilder('换源超时自动跳过',
                this.skipOnSourceSwitchTimeout, (isOn: boolean): void => {
                  this.skipOnSourceSwitchTimeout = isOn;
                  appConfig.setConfig(ConfigKeys.SKIP_ON_SOURCE_SWITCH_TIMEOUT, isOn);
                })
            }
            .width('100%')
          }.ListItemStyle()

          // 小标题：歌词
          ListItem() {
            Text('歌词')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_secondary'))
              .width('100%')
          }

          ListItem() {
            Column() {
              // 歌词自动补全（原「歌词缺失时自动搜索」）
              this.ToggleRowBuilder('歌词自动补全', this.autoSearchLyric,
                (isOn: boolean): void => {
                  this.autoSearchLyric = isOn;
                  appConfig.setConfig(ConfigKeys.LYRIC_AUTO_SEARCH_LYRIC, isOn);
                })

              Divider()
                .DividerStyle()

              // 桌面歌词
              this.ToggleRowBuilder('桌面歌词', this.floatLyricOn,
                (isOn: boolean): void => {
                  this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut }, () => {
                    if (isOn) {
                      floatLyricManager.open().then((ok: boolean): void => {
                        if (!ok) {
                          this.floatLyricOn = false;
                          this.showToast('桌面歌词不可用，请检查系统设置');
                          return;
                        }
                        this.floatLyricOn = true;
                      });
                    } else {
                      this.floatLyricOn = false;
                      floatLyricManager.close().catch((): void => {
                      });
                    }
                  });
                })

              // 桌面歌词锁定 / 可编辑（仅桌面歌词开启时显示）
              if (this.floatLyricOn) {
                Divider()
                  .DividerStyle()
                this.ToggleRowBuilder('锁定桌面歌词', floatLyricManager.locked,
                  (isOn: boolean): void => {
                    floatLyricManager.toggleLocked(isOn).catch((): void => {
                    });
                  })

                Divider()
                  .DividerStyle()
                this.ToggleRowBuilder('桌面歌词可编辑', this.floatLyricEditable,
                  (isOn: boolean): void => {
                    this.floatLyricEditable = isOn;
                    appConfig.setFloatLyricEditable(isOn);
                  })
              }
            }
            .width('100%')
          }.ListItemStyle()

          // 提示：样式由系统桌面歌词设置管理
          ListItem() {
            Text('字体颜色、背景等样式请在系统桌面歌词设置中调整')
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
              .width('100%')
              .padding({ left: 4, right: 4, top: 2, bottom: 2 })
          }

          // 小标题：本地音乐
          ListItem() {
            Text('本地音乐')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_secondary'))
              .width('100%')
          }

          ListItem() {
            Column() {
              // 尝试匹配歌词与封面（导入本地音乐时的统一匹配开关）
              this.ToggleRowSubBuilder('尝试匹配歌词与封面',
                '自动匹配歌曲内嵌封面与歌词，无法匹配尝试网络匹配，不建议非WiFi状态开启。',
                this.autoMatchMeta, (isOn: boolean): void => {
                  this.autoMatchMeta = isOn;
                  appConfig.setLocalMusicAutoMatchMeta(isOn);
                  // 导入链路的封面回填仍读旧键，一处开关统一驱动
                  appConfig.setConfig(ConfigKeys.LOCAL_MUSIC_AUTO_MATCH_COVER, isOn);
                })
            }
            .width('100%')
          }.ListItemStyle()
        }
        .ListStyle()
        .onScrollFrameBegin((offset: number) => {
          BarScrollHelper.notifyScrollDelta(this.getUIContext(), offset)
          return { offsetRemain: offset }
        })
      }
    }
  }
}

@Extend(ListItem)
function ListItemStyle() {
  .width('100%')
  .borderRadius(16)
  .padding(12)
  .backgroundColor(cardBgColor())
}

@Extend(Divider)
function DividerStyle() {
  .color($r('sys.color.comp_divider'))
}

@Extend(List)
function ListStyle() {
  .width('100%')
  .height('100%')
  .scrollBar(BarState.Off)
  .edgeEffect(EdgeEffect.Spring)
  .contentStartOffset(appState.topRect + 66)
  .contentEndOffset(appState.bottomRect + (IsApiVersion_24() && appState.hdsBarLayoutMode === 1 ? 130 : 60))
  .padding({ left: 16, right: 16 })
}
