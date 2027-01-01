import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  ExcludeChangeResult,
  IndexRoot,
  RootStatus,
  ScanProgress,
  ScanReport
} from '../core/Models';
import { formatNumber } from '../core/Formatters';
import {
  ScanCancelToken,
  ScanStopSummary,
  describeScanStop
} from '../core/ScanControl';
import { AddRootResult, IndexService, MutationResult } from './IndexService';
import { ScanHooks } from './FileSystemScanner';
import { PermissionService } from './PermissionService';

/**
 * 控制器 → 页面 的状态回传与提示回调（P1-1）
 * 页面只负责把这些值落到 @State、显示 toast 与刷新列表，不再内置操作编排逻辑。
 */
export class IndexHost {
  onToast: (message: string) => void = () => {
  };
  /** 根目录 / 排除规则 / 异常 / 保存状态发生变化：页面刷新展示数据 */
  onDataChanged: () => void = () => {
  };
  /** 结果集需要重算：页面执行检索 */
  onSearch: () => void = () => {
  };
  /** 请求打开索引设置抽屉 */
  onOpenSettings: () => void = () => {
  };
  /** 当前筛选的索引位置变化 */
  onActiveRoot: (rootId: string) => void = () => {
  };
  /** 扫描状态变化：扫描中 / 当前根目录 / 最近进度 / 是否已请求停止 */
  onScanState: (scanning: boolean, scanningRootId: string, progress: ScanProgress | null,
    cancelRequested: boolean) => void = () => {
  };
}

/**
 * 索引操作控制器（P1-1 从 Index 页面抽出）
 * ------------------------------------------------------------------
 * 负责扫描编排（refreshAll / runScan / stopScan / 启动增量刷新）与索引位置、
 * 排除规则、异常清理等流程，底层统一调用 IndexService；页面只通过 IndexHost
 * 接收提示与状态变化。这样流程不再与 ArkUI 页面状态耦合，页面也随之变薄。
 */
export class IndexController {
  private service: IndexService;
  private context: common.UIAbilityContext | null;
  private host: IndexHost = new IndexHost();
  private activeRootId: string = '';
  private scanToken: ScanCancelToken | null = null;
  private scanningRootId: string = '';
  private progress: ScanProgress | null = null;
  private cancelRequested: boolean = false;

  constructor(service: IndexService, context: common.UIAbilityContext | null) {
    this.service = service;
    this.context = context;
  }

  setHost(host: IndexHost): void {
    this.host = host;
  }

  setActiveRoot(rootId: string): void {
    if (this.activeRootId === rootId) {
      return;
    }
    this.activeRootId = rootId;
    this.host.onActiveRoot(rootId);
  }

  /** 侧栏 / 摘要栏切换索引位置：更新筛选根目录并重新检索 */
  selectRoot(rootId: string): void {
    if (this.activeRootId === rootId) {
      return;
    }
    this.activeRootId = rootId;
    this.host.onActiveRoot(rootId);
    this.host.onSearch();
  }

  getActiveRootId(): string {
    return this.activeRootId;
  }

  /** 当前是否有本控制器发起的批量扫描（含写入与停止请求期间） */
  isScanActive(): boolean {
    return this.scanToken !== null;
  }

  // ------------------------------------------------------------------
  // 扫描与索引维护
  // ------------------------------------------------------------------

  private scannableRootIds(): string[] {
    const roots: IndexRoot[] = this.service.getRoots();
    const ids: string[] = [];
    for (let i = 0; i < roots.length; i++) {
      if (roots[i].status !== RootStatus.NEEDS_AUTH) {
        ids.push(roots[i].id);
      }
    }
    return ids;
  }

  /** 启动后对已授权且可用的根目录做一次增量刷新（无缓存时服务会自动升级为全量） */
  async refreshOnStartup(): Promise<void> {
    const ids: string[] = [];
    const roots: IndexRoot[] = this.service.getRoots();
    for (let i = 0; i < roots.length; i++) {
      const root: IndexRoot = roots[i];
      if (root.status === RootStatus.READY || root.status === RootStatus.EMPTY) {
        ids.push(root.id);
      }
    }
    if (ids.length > 0) {
      await this.runScan(ids, false);
    }
  }

  /** F5 / 侧栏刷新：当前限定某个根目录时只更新它，否则更新所有可访问位置 */
  refreshAll(full: boolean): void {
    const svc: IndexService = this.service;
    if (svc.isScanning()) {
      this.host.onToast('正在更新索引，请稍候');
      return;
    }
    if (this.activeRootId.length > 0) {
      const active: IndexRoot | null = svc.getRoot(this.activeRootId);
      if (active === null) {
        this.activeRootId = '';
        this.host.onActiveRoot('');
      } else if (active.status === RootStatus.NEEDS_AUTH) {
        this.host.onOpenSettings();
        this.host.onToast('「' + active.name + '」需要重新授权后才能更新');
        return;
      } else {
        this.runScan([active.id], full);
        return;
      }
    }
    const ids: string[] = this.scannableRootIds();
    if (ids.length === 0) {
      if (svc.getRoots().length === 0) {
        this.host.onToast('请先添加要索引的文件夹');
      } else {
        this.host.onOpenSettings();
        this.host.onToast('索引位置需要重新授权后才能更新');
      }
      return;
    }
    this.runScan(ids, full);
  }

  async runScan(ids: string[], full: boolean): Promise<void> {
    const svc: IndexService = this.service;
    if (svc.isScanning()) {
      this.host.onToast('正在更新索引，请稍候');
      return;
    }
    const targets: IndexRoot[] = [];
    let skippedAuth: number = 0;
    for (let i = 0; i < ids.length; i++) {
      const root: IndexRoot | null = svc.getRoot(ids[i]);
      if (root === null) {
        continue;
      }
      if (root.status === RootStatus.NEEDS_AUTH) {
        skippedAuth++;
        continue;
      }
      targets.push(root);
    }
    if (targets.length === 0) {
      if (skippedAuth > 0) {
        this.host.onOpenSettings();
        this.host.onToast('索引位置需要重新授权，请先在索引设置中重新授权');
      }
      return;
    }

    // 跨多个根目录的整体任务：一次取批量租约，根目录之间不释放，期间其他修改操作一律返回 busy
    const batch: number = svc.beginScanBatch();
    if (batch <= 0) {
      this.host.onToast('正在更新索引，请稍候');
      return;
    }

    // 本轮批量扫描的取消令牌：进度区的「停止」按钮只请求取消，由扫描循环与根目录边界响应
    const token: ScanCancelToken = new ScanCancelToken();
    this.scanToken = token;
    this.cancelRequested = false;
    this.scanningRootId = '';
    this.progress = null;

    let scannedOk: number = 0;
    let upserts: number = 0;
    let removed: number = 0;
    let issuesFound: number = 0;
    let failedName: string = '';
    let failedMessage: string = '';
    const stop: ScanStopSummary = new ScanStopSummary();

    this.host.onScanState(true, '', null, false);
    try {
      for (let i = 0; i < targets.length; i++) {
        // 根目录边界检查点：上一根目录处理期间已请求取消时，不再开始下一个位置
        if (token.isRequested()) {
          stop.skipped = targets.length - i;
          break;
        }
        const target: IndexRoot = targets[i];
        const rootName: string = target.name;
        const useFull: boolean = full || !svc.canScanIncremental(target.id);
        this.scanningRootId = target.id;
        this.progress = null;
        this.host.onScanState(true, target.id, null, false);
        const hooks: ScanHooks = new ScanHooks();
        hooks.onProgress = (p: ScanProgress) => {
          if (this.scanToken === token) {
            this.progress = p;
            this.host.onScanState(true, this.scanningRootId, p, this.cancelRequested);
          }
        };
        try {
          const report: ScanReport = await svc.scanRoot(target.id, useFull, hooks, batch, token);
          if (report.fatal) {
            failedName = rootName;
            failedMessage = report.errorMessage;
          } else if (report.cancelled && report.cancelDeferred) {
            // 写入阶段才收到取消：当前根目录已完整写入，计入完成数，但不再继续后续位置
            scannedOk++;
            upserts += report.upserts;
            removed += report.removed;
            issuesFound += report.issueCount;
            stop.deferredRoot = rootName;
            stop.skipped = targets.length - i - 1;
            this.host.onDataChanged();
            break;
          } else if (report.cancelled) {
            // 枚举阶段取消：该位置索引保持更新前的内容
            stop.cancelledRoot = rootName;
            stop.skipped = targets.length - i - 1;
            break;
          } else {
            scannedOk++;
            upserts += report.upserts;
            removed += report.removed;
            issuesFound += report.issueCount;
          }
        } catch (error) {
          const err: BusinessError = error as BusinessError;
          failedName = rootName;
          failedMessage = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
        }
        this.host.onDataChanged();
      }
    } finally {
      svc.endScanBatch(batch);
      if (this.scanToken === token) {
        this.scanToken = null;
      }
      this.cancelRequested = false;
      this.scanningRootId = '';
      this.progress = null;
      this.host.onScanState(false, '', null, false);
      this.host.onDataChanged();
    }
    this.host.onSearch();

    stop.completed = scannedOk;
    const stopMessage: string = describeScanStop(stop);
    if (stopMessage.length > 0) {
      this.host.onToast(stopMessage);
      return;
    }
    if (failedName.length > 0) {
      this.host.onToast('「' + failedName + '」更新失败：' + failedMessage);
    } else if (scannedOk > 0) {
      let msg: string = full ? '完整重建完成' : '索引已更新';
      if (upserts > 0 || removed > 0) {
        msg += '：收录 ' + formatNumber(upserts) + ' 项';
        if (removed > 0) {
          msg += '，移除 ' + formatNumber(removed) + ' 项';
        }
      } else {
        msg += '，索引无变化';
      }
      if (issuesFound > 0) {
        msg += '，' + issuesFound.toString() + ' 条异常已记录';
      }
      this.host.onToast(msg);
    }
  }

  /** 进度区「停止」按钮：请求取消当前扫描（幂等；枚举阶段立即中止，写入阶段写完当前根目录后停止） */
  stopScan(): void {
    const token: ScanCancelToken | null = this.scanToken;
    if (token === null || this.cancelRequested) {
      return;
    }
    token.requestCancel(Date.now());
    this.cancelRequested = true;
    this.host.onScanState(true, this.scanningRootId, this.progress, true);
  }

  // ------------------------------------------------------------------
  // 索引位置管理
  // ------------------------------------------------------------------

  private async pickFolder(): Promise<string | null> {
    const ctx: common.UIAbilityContext | null = this.context;
    if (ctx === null) {
      return null;
    }
    try {
      const uris: string[] = await PermissionService.pickFolder(ctx);
      if (uris.length === 0) {
        return null;
      }
      return uris[0];
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      this.host.onToast('无法打开文件夹选择器：' + msg);
      return null;
    }
  }

  async addRootFlow(): Promise<void> {
    const svc: IndexService = this.service;
    if (svc.isScanning()) {
      this.host.onToast('正在更新索引，请稍候');
      return;
    }
    const uri: string | null = await this.pickFolder();
    if (uri === null) {
      return;
    }
    try {
      const result: AddRootResult = await svc.addRoot(uri);
      this.host.onDataChanged();
      if (!result.ok || result.root === null) {
        this.host.onToast(result.message.length > 0 ? result.message : '添加索引位置失败');
        return;
      }
      const root: IndexRoot = result.root;
      this.activeRootId = root.id;
      this.host.onActiveRoot(root.id);
      this.host.onSearch();
      if (result.message.length > 0) {
        this.host.onToast(result.message);
      }
      if (result.existed) {
        if (root.status === RootStatus.NEEDS_AUTH) {
          this.host.onOpenSettings();
          return;
        }
        await this.runScan([root.id], false);
      } else {
        await this.runScan([root.id], true);
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      this.host.onToast('添加索引位置失败：' + msg);
    }
  }

  async reauthorizeFlow(rootId: string): Promise<void> {
    const svc: IndexService = this.service;
    if (svc.isScanning()) {
      this.host.onToast('正在更新索引，请稍候');
      return;
    }
    const uri: string | null = await this.pickFolder();
    if (uri === null) {
      return;
    }
    try {
      const result: AddRootResult = await svc.reauthorizeRoot(rootId, uri);
      this.host.onDataChanged();
      if (!result.ok) {
        this.host.onToast(result.message.length > 0 ? result.message : '重新授权失败');
        return;
      }
      if (result.message.length > 0) {
        this.host.onToast(result.message);
      }
      // 重新授权后做一次全量扫描：若目录已更换也能完整重建
      await this.runScan([rootId], true);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      this.host.onToast('重新授权失败：' + msg);
    }
  }

  async removeRootFlow(rootId: string): Promise<void> {
    const svc: IndexService = this.service;
    if (svc.isScanning()) {
      this.host.onToast('正在更新索引，请稍候再移除');
      return;
    }
    try {
      const result: MutationResult = await svc.removeRoot(rootId);
      if (!result.ok) {
        this.host.onToast(result.message.length > 0 ? result.message : '移除失败：索引位置不存在');
        return;
      }
      if (this.activeRootId === rootId) {
        this.activeRootId = '';
        this.host.onActiveRoot('');
      }
      this.host.onDataChanged();
      this.host.onSearch();
      this.host.onToast(result.message.length > 0 ? result.message : '已移除索引位置及其本地缓存');
    } catch (error) {
      this.host.onToast('移除失败：无法清理该索引位置');
    }
  }

  // ------------------------------------------------------------------
  // 排除规则与异常
  // ------------------------------------------------------------------

  addExcludeFlow(rule: string): boolean {
    const svc: IndexService = this.service;
    if (svc.isScanning()) {
      this.host.onToast('正在更新索引，请等待扫描结束后再修改排除规则');
      return false;
    }
    try {
      const result: ExcludeChangeResult = svc.addExclude(rule);
      if (!result.changed) {
        this.host.onToast(result.message.length > 0 ? result.message : '无法添加该排除规则');
        return false;
      }
      this.host.onDataChanged();
      this.host.onSearch();
      this.host.onToast(result.message);
      return true;
    } catch (error) {
      this.host.onToast('添加排除规则失败');
      return false;
    }
  }

  removeExcludeFlow(rule: string): void {
    const svc: IndexService = this.service;
    if (svc.isScanning()) {
      this.host.onToast('正在更新索引，请等待扫描结束后再修改排除规则');
      return;
    }
    try {
      const result: ExcludeChangeResult = svc.removeExclude(rule);
      if (!result.changed) {
        this.host.onToast(result.message.length > 0 ? result.message : '该排除规则不存在');
        return;
      }
      this.host.onDataChanged();
      this.host.onSearch();
      this.host.onToast(result.message);
      // 被排除的目录需要重新收录：对所有可访问的索引位置做全量扫描
      const ids: string[] = this.scannableRootIds();
      if (ids.length > 0) {
        this.runScan(ids, true);
      }
    } catch (error) {
      this.host.onToast('移除排除规则失败');
    }
  }

  clearIssuesFlow(): void {
    const svc: IndexService = this.service;
    const result: MutationResult = svc.clearIssues();
    if (!result.ok) {
      this.host.onToast(result.message.length > 0 ? result.message : '正在更新索引，请稍候');
      return;
    }
    this.host.onDataChanged();
    this.host.onToast('已清除异常记录');
  }
}
