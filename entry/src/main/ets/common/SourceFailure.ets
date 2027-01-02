/**
 * 音源失败分类（播放/搜索/换源共用）：UI 提示、健康度统计与诊断日志统一使用同一套分类码。
 */
export enum SourceFailureKind {
  /** 网络不可达 / 超时 */
  NET_UNREACHABLE = 'NET_UNREACHABLE',
  /** 插件脚本自身报错 */
  PLUGIN_ERROR = 'PLUGIN_ERROR',
  /** 插件未实现动作或缺少运行环境（shim） */
  SCRIPT_UNSUPPORTED = 'SCRIPT_UNSUPPORTED',
  /** 音源拉不到播放地址 */
  SOURCE_INVALID = 'SOURCE_INVALID',
  /** 已取到地址但播放失败（多为 URL 过期/403） */
  URL_EXPIRED = 'URL_EXPIRED',
  /** 搜索不到这首歌 */
  NO_MATCH = 'NO_MATCH',
  /** 音源被关闭或处于冷却中 */
  SOURCE_DISABLED = 'SOURCE_DISABLED'
}

export class SourceFailure {
  /** 根据错误消息文本粗略归类 */
  static classify(message: string, playbackFailed: boolean = false): SourceFailureKind {
    if (playbackFailed) {
      return SourceFailureKind.URL_EXPIRED;
    }
    const msg: string = (message ?? '').toLowerCase();
    if (msg.indexOf('no_matched_source') >= 0 || msg.indexOf('未匹配') >= 0 || msg.indexOf('搜不到') >= 0) {
      return SourceFailureKind.NO_MATCH;
    }
    if (msg.indexOf('timeout') >= 0 || msg.indexOf('timed out') >= 0 || msg.indexOf('超时') >= 0 ||
      msg.indexOf('network') >= 0 || msg.indexOf('dns') >= 0 || msg.indexOf('连接') >= 0 ||
      msg.indexOf('无响应') >= 0 || msg.indexOf('unreachable') >= 0) {
      return SourceFailureKind.NET_UNREACHABLE;
    }
    if (msg.indexOf('未声明') >= 0 || msg.indexOf('not a function') >= 0 ||
      msg.indexOf('is not defined') >= 0 || msg.indexOf('undefined') >= 0) {
      return SourceFailureKind.SCRIPT_UNSUPPORTED;
    }
    if (msg.indexOf('invalid_source') >= 0 || msg.indexOf('为空') >= 0 ||
      msg.indexOf('empty') >= 0 || msg.indexOf('取链') >= 0 || msg.indexOf('获取播放链接失败') >= 0) {
      return SourceFailureKind.SOURCE_INVALID;
    }
    if (msg.indexOf('disabled') >= 0 || msg.indexOf('关闭') >= 0 || msg.indexOf('冷却') >= 0) {
      return SourceFailureKind.SOURCE_DISABLED;
    }
    return SourceFailureKind.PLUGIN_ERROR;
  }

  /** 面向用户的一句话原因 */
  static label(kind: SourceFailureKind): string {
    switch (kind) {
      case SourceFailureKind.NET_UNREACHABLE:
        return '网络不可达或超时';
      case SourceFailureKind.PLUGIN_ERROR:
        return '插件脚本报错';
      case SourceFailureKind.SCRIPT_UNSUPPORTED:
        return '插件不兼容当前环境';
      case SourceFailureKind.SOURCE_INVALID:
        return '该音源取不到播放地址';
      case SourceFailureKind.URL_EXPIRED:
        return '播放地址已失效';
      case SourceFailureKind.NO_MATCH:
        return '搜不到这首歌';
      case SourceFailureKind.SOURCE_DISABLED:
        return '音源已停用或冷却中';
      default:
        return '未知原因';
    }
  }

  /** 下一步建议 */
  static hint(kind: SourceFailureKind): string {
    switch (kind) {
      case SourceFailureKind.NET_UNREACHABLE:
        return '检查网络后重试';
      case SourceFailureKind.PLUGIN_ERROR:
      case SourceFailureKind.SCRIPT_UNSUPPORTED:
        return '更新或更换该插件';
      case SourceFailureKind.SOURCE_INVALID:
      case SourceFailureKind.URL_EXPIRED:
        return '可长按歌曲手动换源';
      case SourceFailureKind.NO_MATCH:
        return '可长按歌曲手动换源';
      case SourceFailureKind.SOURCE_DISABLED:
        return '稍后再试或启用其它音源';
      default:
        return '';
    }
  }
}
