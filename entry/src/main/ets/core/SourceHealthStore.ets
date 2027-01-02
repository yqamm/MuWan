import { KVStore } from '../infra/KVStore';
import { JsonUtil, JsonRecord } from '../utils/JsonUtil';
import { SourceFailureKind } from '../common/SourceFailure';

/** 单个音源的健康档案（界面展示与排序用） */
export class SourceHealthInfo {
  platform: string = '';
  consecutiveFail: number = 0;
  okCount: number = 0;
  failCount: number = 0;
  lastOkAt: number = 0;
  lastFailAt: number = 0;
  coolUntil: number = 0;
  lastKind: string = '';
}

/**
 * 音源健康度 / 熔断（按插件名维度持久化）：
 * 连续失败达到阈值进入冷却期（默认 10 分钟），冷却期内换源排序降权、搜索优先跳过；
 * 成功即清零连续失败计数。底层 KVStore 持久化，重启后保留当日失败记录。
 */
export class SourceHealthStore {
  private static readonly STORE_NAME = 'MuWan.sourceHealth';
  private static readonly COOL_MS: number = 10 * 60 * 1000;
  private static readonly FAIL_THRESHOLD: number = 3;
  private static readonly DAY_MS: number = 24 * 60 * 60 * 1000;

  private static store(): KVStore {
    return KVStore.getOrCreate(SourceHealthStore.STORE_NAME);
  }

  private static normalize(platform: string): string {
    return (platform ?? '').trim();
  }

  /** 读取单音源档案；不存在返回 null */
  static getInfo(platform: string): SourceHealthInfo | null {
    const name: string = SourceHealthStore.normalize(platform);
    if (name.length === 0) {
      return null;
    }
    const raw: string = SourceHealthStore.store().get(name);
    if (raw.length === 0) {
      return null;
    }
    const rec: JsonRecord | null = JsonUtil.parseRecord(raw);
    if (rec === null) {
      return null;
    }
    const info = new SourceHealthInfo();
    info.platform = name;
    info.consecutiveFail = JsonUtil.recNum(rec, 'consecutiveFail', 0);
    info.okCount = JsonUtil.recNum(rec, 'okCount', 0);
    info.failCount = JsonUtil.recNum(rec, 'failCount', 0);
    info.lastOkAt = JsonUtil.recNum(rec, 'lastOkAt', 0);
    info.lastFailAt = JsonUtil.recNum(rec, 'lastFailAt', 0);
    info.coolUntil = JsonUtil.recNum(rec, 'coolUntil', 0);
    info.lastKind = JsonUtil.recStr(rec, 'lastKind');
    return info;
  }

  private static save(info: SourceHealthInfo): void {
    const rec: Record<string, Object> = {
      'consecutiveFail': info.consecutiveFail,
      'okCount': info.okCount,
      'failCount': info.failCount,
      'lastOkAt': info.lastOkAt,
      'lastFailAt': info.lastFailAt,
      'coolUntil': info.coolUntil,
      'lastKind': info.lastKind
    };
    SourceHealthStore.store().set(info.platform, JsonUtil.safeStringify(rec));
  }

  private static empty(platform: string): SourceHealthInfo {
    const info = new SourceHealthInfo();
    info.platform = platform;
    return info;
  }

  /** 拉源/播放成功：连续失败清零、解除冷却 */
  static recordSuccess(platform: string): void {
    const name: string = SourceHealthStore.normalize(platform);
    if (name.length === 0) {
      return;
    }
    const info: SourceHealthInfo = SourceHealthStore.getInfo(name) ?? SourceHealthStore.empty(name);
    info.consecutiveFail = 0;
    info.coolUntil = 0;
    info.okCount++;
    info.lastOkAt = Date.now();
    info.lastKind = '';
    SourceHealthStore.save(info);
  }

  /** 拉源/播放失败：累加连续失败，达到阈值进入冷却 */
  static recordFailure(platform: string, kind: SourceFailureKind): void {
    const name: string = SourceHealthStore.normalize(platform);
    if (name.length === 0) {
      return;
    }
    const info: SourceHealthInfo = SourceHealthStore.getInfo(name) ?? SourceHealthStore.empty(name);
    info.consecutiveFail++;
    info.failCount++;
    info.lastFailAt = Date.now();
    info.lastKind = kind;
    if (info.consecutiveFail >= SourceHealthStore.FAIL_THRESHOLD) {
      info.coolUntil = info.lastFailAt + SourceHealthStore.COOL_MS;
    }
    SourceHealthStore.save(info);
  }

  /** 是否处于冷却期 */
  static isCooling(platform: string): boolean {
    const info: SourceHealthInfo | null = SourceHealthStore.getInfo(platform);
    return info !== null && info.coolUntil > Date.now();
  }

  /** 换源排序惩罚值：越大越靠后（-1 表示跳过） */
  static penalty(platform: string): number {
    const info: SourceHealthInfo | null = SourceHealthStore.getInfo(platform);
    if (info === null) {
      return 0;
    }
    if (info.coolUntil > Date.now()) {
      return 10;
    }
    return info.consecutiveFail * 2;
  }

  /** 来源行/候选行展示的状态后缀（正常时为空串，保持界面简洁） */
  static statusSuffix(platform: string): string {
    const name: string = SourceHealthStore.normalize(platform);
    if (name.length === 0) {
      return '';
    }
    const info: SourceHealthInfo | null = SourceHealthStore.getInfo(name);
    if (info === null) {
      return '';
    }
    if (info.coolUntil > Date.now()) {
      const leftMin: number = Math.max(1, Math.ceil((info.coolUntil - Date.now()) / 60000));
      return ' · 冷却中(' + leftMin.toString() + '分钟)';
    }
    if (info.consecutiveFail > 0 && info.lastFailAt > info.lastOkAt) {
      return ' · 近期失败' + info.consecutiveFail.toString() + '次';
    }
    return '';
  }

  /** 今日失败次数（按 24h 粗算，展示用） */
  static failCountToday(platform: string): number {
    const info: SourceHealthInfo | null = SourceHealthStore.getInfo(platform);
    if (info === null) {
      return 0;
    }
    return info.lastFailAt > Date.now() - SourceHealthStore.DAY_MS ? info.failCount : 0;
  }

  /** 全部音源档案（按冷却/失败多优先排序，供诊断页展示） */
  static snapshot(): Array<SourceHealthInfo> {
    const keys: Array<string> = SourceHealthStore.store().getAllKeys();
    const list: Array<SourceHealthInfo> = [];
    for (const key of keys) {
      const info: SourceHealthInfo | null = SourceHealthStore.getInfo(key);
      if (info !== null) {
        list.push(info);
      }
    }
    list.sort((a: SourceHealthInfo, b: SourceHealthInfo): number => {
      const ca: number = SourceHealthStore.penalty(a.platform);
      const cb: number = SourceHealthStore.penalty(b.platform);
      if (ca !== cb) {
        return cb - ca;
      }
      return b.lastFailAt - a.lastFailAt;
    });
    return list;
  }
}
