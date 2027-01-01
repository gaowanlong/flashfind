/**
 * 互斥闸门（纯逻辑，不依赖系统 Kit / ArkUI，可在 Node 中单测）。
 * ------------------------------------------------------------------
 * 索引服务里的「扫描 / 批量扫描 / 修改」三类操作共用一把单写者租约：
 *   - 租约带递增令牌，永不复用；只有当前持有者的令牌能释放它，
 *     过期、重复或伪造的令牌释放一律无效（不会误解他人的锁）；
 *   - 任一类操作持有租约期间，其它类操作的获取请求全部被拒绝（返回 null），
 *     调用方据此返回统一的 busy 结果；
 *   - 跨多个根目录的批量扫描由 SCAN_BATCH 整体持锁（根目录之间不释放），
 *     其内部执行单根扫描时凭批次令牌通过 permitsScan，不再单独取锁；
 *   - 空闲（FREE）不是可获取的类别，tryAcquire(FREE) 恒失败且不计入拒绝次数。
 *
 * 约定：
 * 1. 不变量 —— 任意时刻至多一个持有者；已发出令牌数严格等于成功获取次数，
 *    并随成功获取单调递增；
 * 2. 失败无副作用 —— 获取失败不改变持有者、令牌与拒绝之外的状态；
 * 3. 释放有归属 —— release(token) 仅在 token 等于当前持有令牌时生效。
 */
export enum GateKind {
  /** 空闲：没有持有者，不是可获取的类别 */
  FREE = 0,
  /** 跨多个根目录的批量扫描：整体持锁，根目录之间不释放 */
  SCAN_BATCH = 1,
  /** 单根目录扫描：未处于批次内时由扫描入口自行持锁 */
  ROOT_SCAN = 2,
  /** 修改类操作：添加 / 重新授权 / 移除根目录、重命名、增删排除规则、清理异常、初始化 */
  MUTATE = 3
}

/** 一次性租约：把「持有者身份（令牌）」与「占用类别」带回给调用方，释放时必须原样交回令牌 */
export class GateLease {
  readonly token: number;
  readonly kind: GateKind;
  readonly acquiredAt: number;

  constructor(token: number = 0, kind: GateKind = GateKind.FREE, acquiredAt: number = 0) {
    this.token = token;
    this.kind = kind;
    this.acquiredAt = acquiredAt;
  }
}

/** 占用类别的中文标签（用于诊断信息与测试可读性） */
export function gateKindLabel(kind: GateKind): string {
  if (kind === GateKind.SCAN_BATCH) {
    return '批量扫描';
  }
  if (kind === GateKind.ROOT_SCAN) {
    return '索引扫描';
  }
  if (kind === GateKind.MUTATE) {
    return '修改操作';
  }
  return '空闲';
}

/** 统一 busy 提示：占用方为扫描类时提示等待索引更新，为修改类时提示等待其他修改操作 */
export function gateBusyMessage(kind: GateKind): string {
  if (kind === GateKind.SCAN_BATCH || kind === GateKind.ROOT_SCAN) {
    return '正在更新索引，请稍候再试';
  }
  if (kind === GateKind.MUTATE) {
    return '正在执行其他修改操作，请稍候再试';
  }
  return '';
}

/** 该类别是否为可获取的操作类别（FREE 不可获取） */
export function isAcquirableKind(kind: GateKind): boolean {
  return kind === GateKind.SCAN_BATCH || kind === GateKind.ROOT_SCAN || kind === GateKind.MUTATE;
}

export class OperationGate {
  private token: number = 0;
  private kind: GateKind = GateKind.FREE;
  private acquiredAt: number = 0;
  private issued: number = 0;
  private rejectedCount: number = 0;
  private releaseFailCount: number = 0;

  /** 当前是否有持有者 */
  isBusy(): boolean {
    return this.kind !== GateKind.FREE;
  }

  /** 当前占用类别（空闲为 FREE） */
  activeKind(): GateKind {
    return this.kind;
  }

  /** 当前持有者的令牌（空闲为 0） */
  activeToken(): number {
    return this.token;
  }

  /** 当前持有所获的毫秒时间戳（由获取方传入；空闲为 0） */
  activeSince(): number {
    return this.acquiredAt;
  }

  /** 已发出的令牌总数（严格等于成功获取次数，单调递增） */
  issuedCount(): number {
    return this.issued;
  }

  /** 因已被占用而被拒绝的获取次数 */
  rejectedCountTotal(): number {
    return this.rejectedCount;
  }

  /** 无效令牌的释放尝试次数 */
  failedReleaseCount(): number {
    return this.releaseFailCount;
  }

  /** 当前是否被扫描类操作占用（批量扫描或单根扫描） */
  isScanning(): boolean {
    return this.kind === GateKind.SCAN_BATCH || this.kind === GateKind.ROOT_SCAN;
  }

  /** 当前持有者是否就是 token（token<=0 恒为 false） */
  holds(token: number): boolean {
    return token > 0 && token === this.token;
  }

  /** token 是否为当前生效的批量扫描租约 */
  isBatch(token: number): boolean {
    return token > 0 && token === this.token && this.kind === GateKind.SCAN_BATCH;
  }

  /**
   * 批次令牌是否允许在其内部执行单根扫描：
   * 仅当该令牌是当前生效的 SCAN_BATCH 租约时为 true；单根扫描租约或修改类租约的令牌一律 false。
   */
  permitsScan(token: number): boolean {
    return this.isBatch(token);
  }

  /**
   * 尝试获取独占租约。已被占用时返回 null 并累加拒绝计数，不改变任何持有状态。
   * kind 为 FREE（或非法值）时直接返回 null，不视为「被占用拒绝」。
   * now 由调用方传入（便于测试与诊断），缺省为 0。
   */
  tryAcquire(kind: GateKind, now: number = 0): GateLease | null {
    if (!isAcquirableKind(kind)) {
      return null;
    }
    if (this.kind !== GateKind.FREE) {
      this.rejectedCount++;
      return null;
    }
    this.issued++;
    this.token = this.issued;
    this.kind = kind;
    this.acquiredAt = now;
    return new GateLease(this.token, kind, now);
  }

  /**
   * 释放租约：仅当 token 等于当前持有令牌时释放并回到空闲，返回 true；
   * 其余情况（0、负数、过期令牌、已释放令牌、其他持有者的令牌）返回 false 且不改变状态。
   */
  release(token: number): boolean {
    if (token <= 0 || token !== this.token) {
      this.releaseFailCount++;
      return false;
    }
    this.token = 0;
    this.kind = GateKind.FREE;
    this.acquiredAt = 0;
    return true;
  }
}
