import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import {
  ExcludeChangeResult,
  FileKind,
  FileRecord,
  IndexIssue,
  IndexRoot,
  IndexStats,
  IssueCode,
  ParsedQuery,
  RootStatus,
  SEARCH_LIMIT,
  ScanProgress,
  ScanReport,
  SearchFilters,
  SearchHit,
  SearchRequest,
  SearchResult,
  SizeFilter,
  SortBy,
  TimeFilter
} from '../core/Models';
import { parseQuery } from '../core/QueryParser';
import { formatNumber } from '../core/Formatters';
import { Notice, NoticeAction, NoticeTone } from '../common/Notice';
import {
  C_ACCENT,
  C_ACCENT_SOFT,
  C_AMBER,
  C_BG,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  SEARCH_INPUT_ID
} from '../common/Theme';
import { AddRootResult, IndexService, InitResult } from '../services/IndexService';
import { ScanHooks } from '../services/FileSystemScanner';
import { PermissionService } from '../services/PermissionService';
import { ActionResult, FileActions } from '../services/FileActions';
import {
  APPEARANCE_SYSTEM,
  AppearanceService
} from '../services/AppearanceService';
import { Sidebar } from '../components/Sidebar';
import { SearchHeader } from '../components/SearchHeader';
import { ResultList } from '../components/ResultList';
import { DetailPanel } from '../components/DetailPanel';
import { NoticeBanner } from '../components/NoticeBanner';
import { EmptyMode, EmptyState } from '../components/EmptyState';
import { SettingsPanel } from '../components/SettingsPanel';

const SEARCH_DEBOUNCE_MS: number = 110;
const CLOCK_TICK_MS: number = 30000;
const SIDEBAR_WIDTH: number = 232;
const DETAIL_WIDTH: number = 340;

/**
 * 闪搜 FlashFind 主页面（鸿蒙 PC / 2in1）
 * ------------------------------------------------------------------
 * 布局：左侧索引范围 Sidebar + 中间搜索与结果区 + 右侧详情面板，
 *       索引设置以遮罩抽屉形式覆盖全屏。
 * 职责：持有页面状态、调度 IndexService 的搜索/扫描/根目录/排除规则操作、
 *       分发键盘快捷键，并把所有失败转成 toast 或顶部非阻断横幅。
 */
@Entry
@Component
struct Index {
  // 搜索与筛选状态（与 SearchHeader 双向绑定）
  @State query: string = '';
  @State matchPath: boolean = false;
  @State kindFilter: FileKind = FileKind.ANY;
  @State timeFilter: TimeFilter = TimeFilter.ANY;
  @State sizeFilter: SizeFilter = SizeFilter.ANY;
  @State sortBy: SortBy = SortBy.RELEVANCE;
  @State sortDesc: boolean = true;
  @State queryErrors: string[] = [];

  // 结果状态
  @State hits: SearchHit[] = [];
  @State total: number = 0;
  @State elapsedMs: number = 0;
  @State totalIndexed: number = 0;
  @State truncated: boolean = false;
  @State selectedPath: string = '';
  @State selected: FileRecord | null = null;
  @State selectedRootName: string = '';

  // 索引状态
  @State roots: IndexRoot[] = [];
  @State activeRootId: string = '';
  @State excludes: string[] = [];
  @State issues: IndexIssue[] = [];
  @State stats: IndexStats = new IndexStats();
  @State totalCount: number = 0;
  @State saveOk: boolean = true;
  @State saveMessage: string = '';
  @State scanning: boolean = false;
  @State scanningRootId: string = '';
  @State progress: ScanProgress | null = null;
  @State nowMs: number = Date.now();
  @State ready: boolean = false;

  // 界面状态
  @State settingsOpen: boolean = false;
  @State appearance: number = APPEARANCE_SYSTEM;
  @State dismissedIds: string[] = [];
  @State extraNotices: Notice[] = [];

  private service: IndexService | null = null;
  private abilityContext: common.UIAbilityContext | null = null;
  private debounceTimer: number = -1;
  private clockTimer: number = -1;

  // ------------------------------------------------------------------
  // 生命周期
  // ------------------------------------------------------------------

  aboutToAppear(): void {
    try {
      const host: common.Context | undefined = this.getUIContext().getHostContext();
      if (host === undefined) {
        throw new Error('无法获取应用上下文');
      }
      this.abilityContext = host as common.UIAbilityContext;
      this.service = new IndexService(this.abilityContext);
      this.appearance = AppearanceService.load(this.abilityContext);
    } catch (error) {
      this.extraNotices = [new Notice('env_fail', NoticeTone.ERROR, '无法获取应用上下文',
        '索引服务未能启动，请重启应用后重试。', NoticeAction.NONE, '')];
      this.ready = true;
      return;
    }
    this.clockTimer = setInterval(() => {
      this.nowMs = Date.now();
    }, CLOCK_TICK_MS);
    this.initialize();
  }

  aboutToDisappear(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
    if (this.clockTimer >= 0) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
  }

  private async initialize(): Promise<void> {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    try {
      const init: InitResult = await svc.init();
      this.refreshFromService();
      this.runSearch();
      this.ready = true;
      setTimeout(() => {
        this.focusSearch();
      }, 160);

      // 启动后对已授权且可用的根目录做一次增量刷新（无缓存时服务会自动升级为全量）
      const ids: string[] = [];
      const roots: IndexRoot[] = svc.getRoots();
      for (let i = 0; i < roots.length; i++) {
        const root: IndexRoot = roots[i];
        if (root.status === RootStatus.READY || root.status === RootStatus.EMPTY) {
          ids.push(root.id);
        }
      }
      if (ids.length > 0) {
        await this.runScan(ids, false);
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      this.extraNotices = [new Notice('init_fail', NoticeTone.ERROR, '初始化本地索引失败', msg,
        NoticeAction.OPEN_SETTINGS, '打开设置')];
      this.ready = true;
      this.toast('初始化索引失败：' + msg);
    }
  }

  // ------------------------------------------------------------------
  // 状态同步
  // ------------------------------------------------------------------

  private refreshFromService(): void {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    this.roots = svc.getRoots();
    this.excludes = svc.getExcludes();
    this.issues = svc.getIssues();
    this.stats = svc.getStats();
    this.totalCount = this.stats.total;
    this.saveOk = svc.wasLastSaveOk();
    this.saveMessage = svc.getLastSaveMessage();
    this.scanning = svc.isScanning();
    if (this.activeRootId.length > 0 && svc.getRoot(this.activeRootId) === null) {
      this.activeRootId = '';
    }
  }

  private rootNameFor(rootId: string): string {
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].id === rootId) {
        return this.roots[i].name;
      }
    }
    return '';
  }

  private toast(message: string): void {
    if (message.length === 0) {
      return;
    }
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 2000 });
    } catch (error) {
      // 提示失败不阻断主流程
    }
  }

  private focusSearch(): void {
    try {
      focusControl.requestFocus(SEARCH_INPUT_ID);
    } catch (error) {
      // 搜索框尚未挂载时忽略
    }
  }

  // ------------------------------------------------------------------
  // 搜索
  // ------------------------------------------------------------------

  private scheduleSearch(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
    }
    this.debounceTimer = setTimeout(() => {
      this.debounceTimer = -1;
      this.runSearch();
    }, SEARCH_DEBOUNCE_MS);
  }

  private runSearch(): void {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    const now: number = Date.now();
    this.nowMs = now;
    const parsed: ParsedQuery = parseQuery(this.query, now);
    const filters: SearchFilters = new SearchFilters();
    filters.rootId = this.activeRootId;
    filters.matchPath = this.matchPath;
    filters.kind = this.kindFilter;
    filters.time = this.timeFilter;
    filters.size = this.sizeFilter;
    filters.sortBy = this.sortBy;
    filters.sortDesc = this.sortDesc;
    filters.limit = SEARCH_LIMIT;

    const result: SearchResult = svc.search(new SearchRequest(parsed, filters, now));
    this.hits = result.hits;
    this.total = result.total;
    this.elapsedMs = result.elapsedMs;
    this.truncated = result.truncated;
    this.totalIndexed = result.totalIndexed;
    this.queryErrors = parsed.errors;

    // 保持选中项：仅在仍存在于新结果中时保留，并刷新为最新记录对象
    let keep: FileRecord | null = null;
    if (this.selectedPath.length > 0) {
      for (let i = 0; i < result.hits.length; i++) {
        if (result.hits[i].record.path === this.selectedPath) {
          keep = result.hits[i].record;
          break;
        }
      }
    }
    this.setSelection(keep);
  }

  private setSelection(rec: FileRecord | null): void {
    if (rec === null) {
      this.selectedPath = '';
      this.selected = null;
      this.selectedRootName = '';
      return;
    }
    this.selectedPath = rec.path;
    this.selected = rec;
    this.selectedRootName = this.rootNameFor(rec.rootId);
  }

  private moveSelection(delta: number): void {
    const count: number = this.hits.length;
    if (count === 0) {
      return;
    }
    let index: number = -1;
    for (let i = 0; i < count; i++) {
      if (this.hits[i].record.path === this.selectedPath) {
        index = i;
        break;
      }
    }
    let next: number = index < 0 ? (delta > 0 ? 0 : count - 1) : index + delta;
    if (next < 0) {
      next = 0;
    }
    if (next >= count) {
      next = count - 1;
    }
    this.setSelection(this.hits[next].record);
  }

  private hasActiveFilter(): boolean {
    return this.kindFilter !== FileKind.ANY || this.timeFilter !== TimeFilter.ANY ||
      this.sizeFilter !== SizeFilter.ANY || this.activeRootId.length > 0;
  }

  private clearQueryAndFilters(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
    this.query = '';
    this.matchPath = false;
    this.kindFilter = FileKind.ANY;
    this.timeFilter = TimeFilter.ANY;
    this.sizeFilter = SizeFilter.ANY;
    this.activeRootId = '';
    this.queryErrors = [];
    this.runSearch();
    this.focusSearch();
  }

  private selectRoot(rootId: string): void {
    if (this.activeRootId === rootId) {
      return;
    }
    this.activeRootId = rootId;
    this.runSearch();
  }

  private pickSort(value: SortBy): void {
    if (value === this.sortBy) {
      this.sortDesc = !this.sortDesc;
    } else {
      this.sortBy = value;
      // 相关度 / 修改时间 / 大小默认降序，名称 / 类型默认升序
      this.sortDesc = value === SortBy.RELEVANCE || value === SortBy.MTIME || value === SortBy.SIZE;
    }
    this.runSearch();
  }

  // ------------------------------------------------------------------
  // 文件动作
  // ------------------------------------------------------------------

  private async openRecord(rec: FileRecord): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.abilityContext;
    if (ctx === null) {
      return;
    }
    try {
      const res: ActionResult = await FileActions.open(ctx, rec);
      if (!res.ok) {
        this.toast(res.message);
      }
    } catch (error) {
      this.toast('打开失败：目标应用不可用');
    }
  }

  private async revealRecord(rec: FileRecord): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.abilityContext;
    if (ctx === null) {
      return;
    }
    try {
      const res: ActionResult = await FileActions.reveal(ctx, rec);
      if (!res.ok) {
        this.toast(res.message);
      }
    } catch (error) {
      this.toast('无法在文件管理器中定位该文件');
    }
  }

  private async copyFile(rec: FileRecord): Promise<void> {
    try {
      const res: ActionResult = await FileActions.copyFile(rec);
      if (res.ok) {
        this.toast((rec.isDir ? '已复制文件夹「' : '已复制文件「') + rec.name + '」，可粘贴发送');
      } else {
        this.toast(res.message);
      }
    } catch (error) {
      this.toast('复制失败：剪贴板不可用');
    }
  }

  private async copyPath(rec: FileRecord): Promise<void> {
    try {
      const res: ActionResult = await FileActions.copyText(rec.path);
      this.toast(res.ok ? '已复制完整路径' : res.message);
    } catch (error) {
      this.toast('复制失败：剪贴板不可用');
    }
  }

  private async copyName(rec: FileRecord): Promise<void> {
    try {
      const res: ActionResult = await FileActions.copyText(rec.name);
      this.toast(res.ok ? '已复制文件名' : res.message);
    } catch (error) {
      this.toast('复制失败：剪贴板不可用');
    }
  }

  // ------------------------------------------------------------------
  // 键盘快捷键
  // ------------------------------------------------------------------

  private hasCtrl(event: KeyEvent): boolean {
    try {
      if (event.getModifierKeyState !== undefined) {
        return event.getModifierKeyState(['Ctrl']);
      }
    } catch (error) {
      // 个别设备可能不支持修饰键查询
    }
    return false;
  }

  private hasShift(event: KeyEvent): boolean {
    try {
      if (event.getModifierKeyState !== undefined) {
        return event.getModifierKeyState(['Shift']);
      }
    } catch (error) {
      // 忽略
    }
    return false;
  }

  /** 搜索框与根容器共用的按键处理；返回 true 表示已消费该事件 */
  private handleKey(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down) {
      return false;
    }
    const code: number = event.keyCode;
    const ctrl: boolean = this.hasCtrl(event);
    const shift: boolean = this.hasShift(event);

    // Ctrl+K：全局聚焦搜索框（设置面板打开时先收起）
    if (ctrl && code === KeyCode.KEYCODE_K) {
      if (this.settingsOpen) {
        this.settingsOpen = false;
      }
      this.focusSearch();
      return true;
    }

    // F5 增量刷新 / Shift+F5 完整重建
    if (code === KeyCode.KEYCODE_F5) {
      this.refreshAll(shift);
      return true;
    }

    // Esc：关闭设置 → 清空搜索 → 取消选中
    if (code === KeyCode.KEYCODE_ESCAPE) {
      if (this.settingsOpen) {
        this.settingsOpen = false;
        return true;
      }
      if (this.query.length > 0) {
        this.query = '';
        this.queryErrors = [];
        this.runSearch();
        return true;
      }
      if (this.selectedPath.length > 0) {
        this.setSelection(null);
        return true;
      }
      return false;
    }

    // 设置面板打开时，其余快捷键不穿透，避免误触结果列表
    if (this.settingsOpen) {
      return false;
    }

    if (code === KeyCode.KEYCODE_DPAD_DOWN) {
      if (this.hits.length === 0) {
        return false;
      }
      this.moveSelection(1);
      return true;
    }
    if (code === KeyCode.KEYCODE_DPAD_UP) {
      if (this.hits.length === 0) {
        return false;
      }
      this.moveSelection(-1);
      return true;
    }

    if (code === KeyCode.KEYCODE_ENTER || code === KeyCode.KEYCODE_NUMPAD_ENTER) {
      const current: FileRecord | null = this.selected;
      if (ctrl) {
        if (current !== null) {
          this.revealRecord(current);
          return true;
        }
        return false;
      }
      if (current !== null) {
        this.openRecord(current);
        return true;
      }
      if (this.hits.length > 0) {
        this.setSelection(this.hits[0].record);
        return true;
      }
      return false;
    }

    if (ctrl && code === KeyCode.KEYCODE_C) {
      const current: FileRecord | null = this.selected;
      if (current !== null) {
        // Ctrl+C 复制文件本身（可粘贴发送）；Ctrl+Shift+C 复制完整路径
        if (shift) {
          this.copyPath(current);
        } else {
          this.copyFile(current);
        }
        return true;
      }
      return false;
    }

    return false;
  }

  // ------------------------------------------------------------------
  // 扫描与索引维护
  // ------------------------------------------------------------------

  private scannableRootIds(): string[] {
    const ids: string[] = [];
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].status !== RootStatus.NEEDS_AUTH) {
        ids.push(this.roots[i].id);
      }
    }
    return ids;
  }

  /** F5 / 侧栏刷新：当前限定某个根目录时只更新它，否则更新所有可访问位置 */
  private refreshAll(full: boolean): void {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    if (svc.isScanning()) {
      this.toast('正在更新索引，请稍候');
      return;
    }
    if (this.activeRootId.length > 0) {
      const active: IndexRoot | null = svc.getRoot(this.activeRootId);
      if (active === null) {
        this.activeRootId = '';
      } else if (active.status === RootStatus.NEEDS_AUTH) {
        this.settingsOpen = true;
        this.toast('「' + active.name + '」需要重新授权后才能更新');
        return;
      } else {
        this.runScan([active.id], full);
        return;
      }
    }
    const ids: string[] = this.scannableRootIds();
    if (ids.length === 0) {
      if (this.roots.length === 0) {
        this.toast('请先添加要索引的文件夹');
      } else {
        this.settingsOpen = true;
        this.toast('索引位置需要重新授权后才能更新');
      }
      return;
    }
    this.runScan(ids, full);
  }

  private async runScan(ids: string[], full: boolean): Promise<void> {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    if (svc.isScanning()) {
      this.toast('正在更新索引，请稍候');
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
        this.settingsOpen = true;
        this.toast('索引位置需要重新授权，请先在索引设置中重新授权');
      }
      return;
    }

    let scannedOk: number = 0;
    let upserts: number = 0;
    let removed: number = 0;
    let issuesFound: number = 0;
    let failedName: string = '';
    let failedMessage: string = '';

    this.scanning = true;
    for (let i = 0; i < targets.length; i++) {
      const target: IndexRoot = targets[i];
      const useFull: boolean = full || !svc.canScanIncremental(target.id);
      this.scanning = true;
      this.scanningRootId = target.id;
      this.progress = null;
      const hooks: ScanHooks = new ScanHooks();
      hooks.onProgress = (p: ScanProgress) => {
        this.progress = p;
      };
      try {
        const report: ScanReport = await svc.scanRoot(target.id, useFull, hooks);
        if (report.fatal) {
          failedName = target.name;
          failedMessage = report.errorMessage;
        } else {
          scannedOk++;
          upserts += report.upserts;
          removed += report.removed;
          issuesFound += report.issueCount;
        }
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        failedName = target.name;
        failedMessage = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      }
      this.refreshFromService();
    }
    this.scanningRootId = '';
    this.progress = null;
    this.refreshFromService();
    this.runSearch();

    if (failedName.length > 0) {
      this.toast('「' + failedName + '」更新失败：' + failedMessage);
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
      this.toast(msg);
    }
  }

  // ------------------------------------------------------------------
  // 索引位置管理
  // ------------------------------------------------------------------

  private async pickFolder(): Promise<string | null> {
    const ctx: common.UIAbilityContext | null = this.abilityContext;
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
      this.toast('无法打开文件夹选择器：' + msg);
      return null;
    }
  }

  private async addRootFlow(): Promise<void> {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    if (svc.isScanning()) {
      this.toast('正在更新索引，请稍候');
      return;
    }
    const uri: string | null = await this.pickFolder();
    if (uri === null) {
      return;
    }
    try {
      const result: AddRootResult = await svc.addRoot(uri);
      this.refreshFromService();
      if (!result.ok || result.root === null) {
        this.toast(result.message.length > 0 ? result.message : '添加索引位置失败');
        return;
      }
      const root: IndexRoot = result.root;
      this.activeRootId = root.id;
      this.runSearch();
      if (result.message.length > 0) {
        this.toast(result.message);
      }
      if (result.existed) {
        if (root.status === RootStatus.NEEDS_AUTH) {
          this.settingsOpen = true;
          return;
        }
        await this.runScan([root.id], false);
      } else {
        await this.runScan([root.id], true);
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      this.toast('添加索引位置失败：' + msg);
    }
  }

  private async reauthorizeFlow(rootId: string): Promise<void> {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    if (svc.isScanning()) {
      this.toast('正在更新索引，请稍候');
      return;
    }
    const uri: string | null = await this.pickFolder();
    if (uri === null) {
      return;
    }
    try {
      const result: AddRootResult = await svc.reauthorizeRoot(rootId, uri);
      this.refreshFromService();
      if (!result.ok) {
        this.toast(result.message.length > 0 ? result.message : '重新授权失败');
        return;
      }
      if (result.message.length > 0) {
        this.toast(result.message);
      }
      // 重新授权后做一次全量扫描：若目录已更换也能完整重建
      await this.runScan([rootId], true);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      this.toast('重新授权失败：' + msg);
    }
  }

  private async removeRootFlow(rootId: string): Promise<void> {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    if (svc.isScanning()) {
      this.toast('正在更新索引，请稍候再移除');
      return;
    }
    try {
      const ok: boolean = await svc.removeRoot(rootId);
      if (this.activeRootId === rootId) {
        this.activeRootId = '';
      }
      this.refreshFromService();
      this.runSearch();
      this.toast(ok ? '已移除索引位置及其本地缓存' : '移除失败：索引位置不存在');
    } catch (error) {
      this.toast('移除失败：无法清理该索引位置');
    }
  }

  // ------------------------------------------------------------------
  // 排除规则与异常
  // ------------------------------------------------------------------

  private addExcludeFlow(rule: string): boolean {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return false;
    }
    if (svc.isScanning()) {
      this.toast('正在更新索引，请等待扫描结束后再修改排除规则');
      return false;
    }
    try {
      const result: ExcludeChangeResult = svc.addExclude(rule);
      if (!result.changed) {
        this.toast(result.message.length > 0 ? result.message : '无法添加该排除规则');
        return false;
      }
      this.refreshFromService();
      this.runSearch();
      this.toast(result.message);
      return true;
    } catch (error) {
      this.toast('添加排除规则失败');
      return false;
    }
  }

  private removeExcludeFlow(rule: string): void {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    if (svc.isScanning()) {
      this.toast('正在更新索引，请等待扫描结束后再修改排除规则');
      return;
    }
    try {
      const result: ExcludeChangeResult = svc.removeExclude(rule);
      if (!result.changed) {
        this.toast(result.message.length > 0 ? result.message : '该排除规则不存在');
        return;
      }
      this.refreshFromService();
      this.runSearch();
      this.toast(result.message);
      // 被排除的目录需要重新收录：对所有可访问的索引位置做全量扫描
      const ids: string[] = this.scannableRootIds();
      if (ids.length > 0) {
        this.runScan(ids, true);
      }
    } catch (error) {
      this.toast('移除排除规则失败');
    }
  }

  private clearIssuesFlow(): void {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    svc.clearIssues();
    this.refreshFromService();
    this.toast('已清除异常记录');
  }

  private openSettings(): void {
    this.refreshFromService();
    this.settingsOpen = true;
  }

  private changeAppearance(mode: number): void {
    const ctx: common.UIAbilityContext | null = this.abilityContext;
    if (ctx === null || mode === this.appearance) {
      return;
    }
    this.appearance = mode;
    AppearanceService.save(ctx, mode);
    AppearanceService.apply(ctx, mode);
    this.toast('外观已切换为「' + AppearanceService.label(mode) + '」');
  }

  // ------------------------------------------------------------------
  // 顶部横幅
  // ------------------------------------------------------------------

  private buildNotices(): Notice[] {
    const all: Notice[] = [];
    for (let i = 0; i < this.extraNotices.length; i++) {
      all.push(this.extraNotices[i]);
    }
    if (!this.saveOk) {
      all.push(new Notice('save_fail', NoticeTone.ERROR, '索引未能写入本地缓存',
        (this.saveMessage.length > 0 ? this.saveMessage + '。' : '') +
        '当前会话仍可搜索，但重启后可能丢失本次更新，请检查可用存储空间。',
        NoticeAction.OPEN_SETTINGS, '查看设置'));
    }

    const authIds: string[] = [];
    const persistIds: string[] = [];
    const globalIssues: IndexIssue[] = [];
    let otherCount: number = 0;
    let latestOther: IndexIssue | null = null;
    for (let i = 0; i < this.issues.length; i++) {
      const issue: IndexIssue = this.issues[i];
      if (issue.code === IssueCode.PERMISSION_DENIED && issue.rootId.length > 0) {
        if (authIds.indexOf(issue.rootId) < 0) {
          authIds.push(issue.rootId);
        }
      } else if (issue.code === IssueCode.PERSIST_FAILED) {
        if (persistIds.indexOf(issue.rootId) < 0) {
          persistIds.push(issue.rootId);
        }
      } else if (issue.rootId.length === 0) {
        globalIssues.push(issue);
      } else {
        otherCount++;
        if (latestOther === null) {
          latestOther = issue;
        }
      }
    }

    if (authIds.length > 0) {
      const names: string[] = [];
      for (let i = 0; i < authIds.length; i++) {
        const name: string = this.rootNameFor(authIds[i]);
        if (name.length > 0) {
          names.push('「' + name + '」');
        }
      }
      const single: boolean = authIds.length === 1 && names.length === 1;
      all.push(new Notice('auth_' + authIds.length.toString(), NoticeTone.WARN,
        single ? names[0] + ' 需要重新授权' : authIds.length.toString() + ' 个索引位置需要重新授权',
        '当前仍可搜索上次建立的索引；重新授权后才能继续更新索引。',
        NoticeAction.OPEN_SETTINGS, '去授权'));
    }

    if (persistIds.length > 0) {
      all.push(new Notice('persist_' + persistIds.length.toString(), NoticeTone.WARN,
        persistIds.length === 1 ? '授权仅在本次会话有效' : persistIds.length.toString() + ' 个索引位置授权仅本次有效',
        '应用重启后需要重新授权，索引缓存仍会保留，可继续搜索。',
        NoticeAction.OPEN_SETTINGS, '查看'));
    }

    const unavailableNames: string[] = [];
    let unavailableDetail: string = '';
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].status === RootStatus.UNAVAILABLE) {
        unavailableNames.push('「' + this.roots[i].name + '」');
        if (unavailableDetail.length === 0) {
          unavailableDetail = this.roots[i].error;
        }
      }
    }
    if (unavailableNames.length > 0) {
      all.push(new Notice('unavail_' + unavailableNames.length.toString(), NoticeTone.ERROR,
        unavailableNames.length === 1 ? unavailableNames[0] + ' 当前不可访问' :
          unavailableNames.length.toString() + ' 个索引位置当前不可访问',
        (unavailableDetail.length > 0 ? unavailableDetail + '。' : '') + '已保留上次的索引内容，可继续搜索。',
        NoticeAction.OPEN_SETTINGS, '查看'));
    }

    for (let i = 0; i < globalIssues.length && i < 2; i++) {
      const issue: IndexIssue = globalIssues[i];
      all.push(new Notice('global_' + issue.code, NoticeTone.WARN, issue.message,
        issue.detail.length > 0 ? issue.detail : '已自动恢复，建议刷新索引。',
        NoticeAction.NONE, ''));
    }

    if (otherCount > 0 && latestOther !== null) {
      all.push(new Notice('issues_' + otherCount.toString(), NoticeTone.WARN,
        '索引更新发现 ' + otherCount.toString() + ' 条异常',
        latestOther.message,
        NoticeAction.OPEN_SETTINGS, '查看'));
    }

    const visible: Notice[] = [];
    for (let i = 0; i < all.length; i++) {
      if (this.dismissedIds.indexOf(all[i].id) < 0) {
        visible.push(all[i]);
      }
    }
    return visible;
  }

  private dismissNotice(n: Notice): void {
    if (this.dismissedIds.indexOf(n.id) < 0) {
      this.dismissedIds = this.dismissedIds.concat([n.id]);
    }
  }

  private onNoticeAction(n: Notice): void {
    if (n.action === NoticeAction.OPEN_SETTINGS) {
      this.openSettings();
    }
  }

  private emptyMode(): EmptyMode {
    if (this.roots.length === 0) {
      return EmptyMode.NO_ROOT;
    }
    if (this.totalIndexed === 0) {
      return this.scanning ? EmptyMode.SCANNING : EmptyMode.EMPTY_INDEX;
    }
    return EmptyMode.NO_RESULT;
  }

  private scanningRootName(): string {
    if (this.progress !== null && this.progress.rootName.length > 0) {
      return this.progress.rootName;
    }
    return this.rootNameFor(this.scanningRootId);
  }

  // ------------------------------------------------------------------
  // 局部视图
  // ------------------------------------------------------------------

  @Builder
  SummaryBar() {
    Row() {
      if (this.scanning) {
        LoadingProgress()
          .width(13)
          .height(13)
          .color(C_ACCENT)
        Text(this.progress !== null ?
          '正在索引「' + this.progress.rootName + '」… 已发现 ' + formatNumber(this.progress.filesSeen) + ' 项' :
          '正在更新索引…')
          .fontSize(12)
          .fontColor(C_TEXT_2)
          .margin({ left: 6 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.query.trim().length > 0 || this.hasActiveFilter()) {
          Text('· 当前显示 ' + formatNumber(this.total) + ' 个匹配项')
            .fontSize(12)
            .fontColor(C_TEXT_2)
            .margin({ left: 4 })
            .maxLines(1)
        }
      } else if (this.query.trim().length > 0 || this.hasActiveFilter()) {
        Text('找到 ' + formatNumber(this.total) + ' 个匹配项')
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT)
        Text('用时 ' + this.elapsedMs.toFixed(1) + ' ms')
          .fontSize(11.5)
          .fontColor(C_TEXT_3)
          .margin({ left: 8 })
      } else {
        Text('共索引 ' + formatNumber(this.totalIndexed) + ' 项')
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT)
        Text('最近修改优先 · 按 F5 更新索引')
          .fontSize(11.5)
          .fontColor(C_TEXT_3)
          .margin({ left: 8 })
      }

      if (this.truncated) {
        Text('仅显示 ' + this.hits.length.toString() + ' 项 · 缩小范围可看到更多')
          .fontSize(11.5)
          .fontColor(C_AMBER)
          .margin({ left: 10 })
          .maxLines(1)
      }

      Blank()

      if (this.activeRootId.length > 0) {
        Row() {
          Text('位置：' + this.rootNameFor(this.activeRootId))
            .fontSize(11.5)
            .fontColor(C_ACCENT)
            .maxLines(1)
            .constraintSize({ maxWidth: 160 })
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Image($r('app.media.ic_close'))
            .width(10)
            .height(10)
            .fillColor(C_ACCENT)
            .margin({ left: 5 })
        }
        .height(24)
        .padding({ left: 9, right: 8 })
        .backgroundColor(C_ACCENT_SOFT)
        .borderRadius(7)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.selectRoot('');
          this.focusSearch();
        })
      }
    }
    .width('100%')
    .height(26)
    .margin({ bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  // ------------------------------------------------------------------
  // 构建
  // ------------------------------------------------------------------

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row() {
        Sidebar({
          roots: this.roots,
          activeRootId: this.activeRootId,
          totalCount: this.totalCount,
          issueCount: this.issues.length,
          scanning: this.scanning,
          scanningRootId: this.scanningRootId,
          progress: this.progress,
          nowMs: this.nowMs,
          onSelectRoot: (rootId: string) => {
            this.selectRoot(rootId);
          },
          onAddRoot: () => {
            this.addRootFlow();
          },
          onOpenSettings: () => {
            this.openSettings();
          },
          onRefreshAll: () => {
            this.refreshAll(false);
          }
        })
          .width(SIDEBAR_WIDTH)
          .height('100%')

        Column() {
          SearchHeader({
            query: $query,
            matchPath: $matchPath,
            kindFilter: $kindFilter,
            timeFilter: $timeFilter,
            sizeFilter: $sizeFilter,
            sortBy: this.sortBy,
            queryErrors: this.queryErrors,
            onQueryChanged: (value: string) => {
              this.scheduleSearch();
            },
            onFiltersChanged: () => {
              this.runSearch();
            },
            onPickSort: (value: SortBy) => {
              this.pickSort(value);
            },
            onKey: (event: KeyEvent) => {
              return this.handleKey(event);
            }
          })
            .width('100%')

          if (this.buildNotices().length > 0) {
            Column() {
              NoticeBanner({
                notices: this.buildNotices(),
                onAction: (notice: Notice) => {
                  this.onNoticeAction(notice);
                },
                onDismiss: (notice: Notice) => {
                  this.dismissNotice(notice);
                },
                onOpenAll: () => {
                  this.openSettings();
                }
              })
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 10 })
          }

          Column() {
            this.SummaryBar()
            if (this.hits.length > 0) {
              ResultList({
                hits: this.hits,
                selectedPath: this.selectedPath,
                sortBy: this.sortBy,
                sortDesc: this.sortDesc,
                nowMs: this.nowMs,
                total: this.total,
                onSelect: (rec: FileRecord) => {
                  this.setSelection(rec);
                },
                onOpen: (rec: FileRecord) => {
                  this.openRecord(rec);
                },
                onReveal: (rec: FileRecord) => {
                  this.revealRecord(rec);
                },
                onCopyPath: (rec: FileRecord) => {
                  this.copyPath(rec);
                },
                onCopyName: (rec: FileRecord) => {
                  this.copyName(rec);
                },
                onCopyFile: (rec: FileRecord) => {
                  this.copyFile(rec);
                },
                onSortClick: (column: SortBy) => {
                  this.pickSort(column);
                }
              })
            } else {
              EmptyState({
                mode: this.emptyMode(),
                query: this.query,
                rootName: this.scanningRootName(),
                filesSeen: this.progress !== null ? this.progress.filesSeen : 0,
                dirsVisited: this.progress !== null ? this.progress.dirsVisited : 0,
                hasActiveFilter: this.hasActiveFilter(),
                onAddRoot: () => {
                  this.addRootFlow();
                },
                onRefresh: () => {
                  this.refreshAll(false);
                },
                onClearAll: () => {
                  this.clearQueryAndFilters();
                },
                onOpenSettings: () => {
                  this.openSettings();
                }
              })
            }
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 20, right: 20, top: 12, bottom: 18 })
          .onClick(() => {
            if (!this.settingsOpen) {
              this.focusSearch();
            }
          })
        }
        .layoutWeight(1)
        .height('100%')
        .backgroundColor(C_BG)

        DetailPanel({
          record: this.selected,
          rootName: this.selectedRootName,
          nowMs: this.nowMs,
          onOpen: (rec: FileRecord) => {
            this.openRecord(rec);
          },
          onReveal: (rec: FileRecord) => {
            this.revealRecord(rec);
          },
          onCopyFile: (rec: FileRecord) => {
            this.copyFile(rec);
          },
          onCopyPath: (rec: FileRecord) => {
            this.copyPath(rec);
          },
          onCopyName: (rec: FileRecord) => {
            this.copyName(rec);
          },
          onClose: () => {
            this.setSelection(null);
          }
        })
          .width(DETAIL_WIDTH)
          .height('100%')
      }
      .width('100%')
      .height('100%')

      if (this.settingsOpen) {
        SettingsPanel({
          roots: this.roots,
          excludes: this.excludes,
          issues: this.issues,
          stats: this.stats,
          scanning: this.scanning,
          scanningRootId: this.scanningRootId,
          progress: this.progress,
          nowMs: this.nowMs,
          saveOk: this.saveOk,
          saveMessage: this.saveMessage,
          appearance: this.appearance,
          onAppearanceChange: (mode: number) => {
            this.changeAppearance(mode);
          },
          onClose: () => {
            this.settingsOpen = false;
            this.focusSearch();
          },
          onAddRoot: () => {
            this.addRootFlow();
          },
          onReauth: (rootId: string) => {
            this.reauthorizeFlow(rootId);
          },
          onRebuild: (rootId: string) => {
            this.runScan([rootId], true);
          },
          onRemoveRoot: (rootId: string) => {
            this.removeRootFlow(rootId);
          },
          onAddExclude: (rule: string) => {
            return this.addExcludeFlow(rule);
          },
          onRemoveExclude: (rule: string) => {
            this.removeExcludeFlow(rule);
          },
          onClearIssues: () => {
            this.clearIssuesFlow();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .onKeyEvent((event: KeyEvent) => {
      if (this.handleKey(event)) {
        event.stopPropagation();
      }
    })
  }
}
