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
  ScanPhase,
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
import { SEARCH_LIMIT } from '../core/Limits';
import { formatNumber, formatSize, friendlyPath } from '../core/Formatters';
import { renameSelectionEnd, validateNewName } from '../core/RenameRules';
import { copyPercent } from '../core/RenameJournal';
import {
  KeyAction,
  KeyContext,
  KeyInput,
  KeySource,
  KeyToken,
  routeKey
} from '../core/KeyRouting';
import {
  ScanCancelToken,
  ScanStopSummary,
  describeScanStop,
  isLargeScan
} from '../core/ScanControl';
import { Notice, NoticeAction, NoticeTone } from '../common/Notice';
import {
  C_ACCENT,
  C_ACCENT_BORDER,
  C_ACCENT_DISABLED,
  C_ACCENT_GRAD_END,
  C_ACCENT_GRAD_START,
  C_ACCENT_SOFT,
  C_AMBER,
  C_BG_GRAD_END,
  C_BG_GRAD_START,
  C_BORDER,
  C_BORDER_SOFT,
  C_FILL_1,
  C_FILL_2,
  C_ON_ACCENT,
  C_OVERLAY,
  C_RED,
  C_RED_BG,
  C_RED_BORDER,
  C_SHADOW_CARD,
  C_SHADOW_FLOAT,
  C_SURFACE,
  C_TEXT,
  C_TEXT_2,
  C_TEXT_3,
  C_TEXT_4,
  RENAME_INPUT_ID,
  SEARCH_INPUT_ID
} from '../common/Theme';
import {
  AddRootResult,
  IndexService,
  InitResult,
  MutationResult,
  RenameCopyHooks,
  RenameResult
} from '../services/IndexService';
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
/** 索引条目数不超过该值时同步检索（结果当帧生效）；超过后走协作式异步检索，分片让出 UI 线程 */
const SYNC_SEARCH_MAX_RECORDS: number = 4000;
const SIDEBAR_WIDTH: number = 240;
const DETAIL_WIDTH: number = 376;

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
  /** 用户已点击「停止」更新索引，等待扫描循环在检查点响应 */
  @State scanCancelRequested: boolean = false;
  @State nowMs: number = Date.now();
  @State ready: boolean = false;

  // 界面状态
  @State settingsOpen: boolean = false;
  @State appearance: number = APPEARANCE_SYSTEM;
  @State dismissedIds: string[] = [];
  @State extraNotices: Notice[] = [];

  // 重命名弹窗状态
  @State renameOpen: boolean = false;
  @State renameTarget: FileRecord | null = null;
  @State renameValue: string = '';
  @State renameError: string = '';
  @State renameBusy: boolean = false;
  @State renameFocused: boolean = false;
  // 系统拒绝直接改名时会退化为复制 + 删除原文件：展示复制进度并允许取消
  @State renameCopying: boolean = false;
  @State renameCopyDone: number = 0;
  @State renameCopyTotal: number = 0;
  @State renameCancelRequested: boolean = false;

  private service: IndexService | null = null;
  private searchSeq: number = 0;
  /** 当前这轮批量扫描的取消令牌（未扫描时为 null） */
  private scanToken: ScanCancelToken | null = null;
  /** 搜索框内是否存在非空文本选区（决定搜索框来源的 Ctrl+C 是复制文本还是复制文件） */
  private searchTextSelected: boolean = false;
  private abilityContext: common.UIAbilityContext | null = null;
  private debounceTimer: number = -1;
  private clockTimer: number = -1;
  private renameController: TextInputController = new TextInputController();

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
      // 后台保存结束（成功或失败）后刷新保存状态，及时更新「索引未能写入缓存」横幅
      this.service.setOnSaveSettled(() => {
        this.refreshFromService();
      });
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
    const svc: IndexService | null = this.service;
    if (svc !== null) {
      // 页面销毁前把仍在去抖等待中的修改立即写入磁盘
      svc.flushSave().then((saved: boolean) => {
        // 退出路径无需界面反馈，保存状态已由服务记录
      }).catch((error: BusinessError) => {
        // 写入异常已在服务内回填 lastSaveOk，不向上抛出
      });
    }
  }

  private async initialize(): Promise<void> {
    const svc: IndexService | null = this.service;
    if (svc === null) {
      return;
    }
    try {
      const init: InitResult = await svc.init();
      if (init.busy) {
        // 极罕见：初始化被其它操作占用；界面保持可用，提示稍后重试，不自动扫描
        this.refreshFromService();
        this.runSearch();
        this.ready = true;
        this.toast(init.message.length > 0 ? init.message : '索引服务正忙，请稍后重试');
        return;
      }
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
    const request: SearchRequest = new SearchRequest(parsed, filters, now);

    // 每次检索递增序号：旧检索的异步结果到达时序号已变，直接丢弃，避免旧结果覆盖新输入
    this.searchSeq++;
    const seq: number = this.searchSeq;
    if (svc.getStats().total <= SYNC_SEARCH_MAX_RECORDS) {
      const result: SearchResult = svc.search(request);
      this.applySearchResult(result, parsed, seq);
      return;
    }
    try {
      svc.searchAsync(request, () => seq !== this.searchSeq).then((result: SearchResult | null) => {
        if (result === null) {
          return;
        }
        this.applySearchResult(result, parsed, seq);
      }).catch((error: BusinessError) => {
        // 异步检索异常：保留上一次结果，不打断输入
      });
    } catch (error) {
      // 启动异步检索失败时忽略，下一次输入会重新触发
    }
  }

  private applySearchResult(result: SearchResult, parsed: ParsedQuery, seq: number): void {
    if (seq !== this.searchSeq) {
      return;
    }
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
    this.searchTextSelected = false;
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
  // 重命名
  // ------------------------------------------------------------------

  private rootIsReadOnly(rootId: string): boolean {
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].id === rootId) {
        return this.roots[i].persistent && !this.roots[i].writable;
      }
    }
    return false;
  }

  private openRename(rec: FileRecord): void {
    if (this.scanning) {
      this.toast('正在更新索引，请稍候再重命名');
      return;
    }
    if (this.rootIsReadOnly(rec.rootId)) {
      this.toast('当前索引位置是只读授权，请到「索引设置」点「重新授权」后再重命名');
      return;
    }
    this.renameTarget = rec;
    this.renameValue = rec.name;
    this.renameError = '';
    this.renameBusy = false;
    this.renameFocused = false;
    this.renameOpen = true;
    const selectEnd: number = renameSelectionEnd(rec.name, rec.isDir);
    setTimeout(() => {
      try {
        focusControl.requestFocus(RENAME_INPUT_ID);
      } catch (error) {
        // 输入框尚未挂载时忽略
      }
      // 焦点建立后再设置选区：默认选中主文件名（不选扩展名），方便直接输入新名称
      setTimeout(() => {
        if (!this.renameOpen) {
          return;
        }
        try {
          this.renameController.setTextSelection(0, selectEnd);
        } catch (error) {
          // 输入框已卸载时忽略
        }
      }, 80);
    }, 90);
  }

  private closeRename(): void {
    if (this.renameBusy) {
      return;
    }
    this.renameOpen = false;
    this.renameTarget = null;
    this.renameError = '';
    this.renameFocused = false;
    this.focusSearch();
  }

  /** 当前实时校验错误：服务端失败信息优先，其次静态规则；未修改时不报错 */
  private renameLiveError(): string {
    if (this.renameError.length > 0) {
      return this.renameError;
    }
    const target: FileRecord | null = this.renameTarget;
    if (target === null || this.renameValue === target.name) {
      return '';
    }
    return validateNewName(this.renameValue, target.name);
  }

  private renameCanSubmit(): boolean {
    const target: FileRecord | null = this.renameTarget;
    if (target === null || this.renameBusy) {
      return false;
    }
    return validateNewName(this.renameValue, target.name).length === 0;
  }

  private renameCopyPercent(): number {
    return copyPercent(this.renameCopyDone, this.renameCopyTotal);
  }

  /** 复制回退进行中的提示文案：进度百分比 + 已复制 / 总量 */
  private renameCopyHint(): string {
    const pct: number = this.renameCopyPercent();
    const total: number = this.renameCopyTotal;
    const done: number = this.renameCopyDone;
    if (total <= 0) {
      return '系统授权不支持直接改名，正在创建新文件… ' + pct.toString() + '%';
    }
    return '系统授权不支持直接改名，正在复制为新文件 ' + pct.toString() + '%（' +
      formatSize(done, false) + ' / ' + formatSize(total, false) + '）';
  }

  private async confirmRename(): Promise<void> {
    const svc: IndexService | null = this.service;
    const target: FileRecord | null = this.renameTarget;
    if (svc === null || target === null || this.renameBusy) {
      return;
    }
    const newName: string = this.renameValue;
    const invalid: string = validateNewName(newName, target.name);
    if (invalid.length > 0) {
      this.renameError = invalid;
      return;
    }
    this.renameBusy = true;
    this.renameError = '';
    this.renameCopying = false;
    this.renameCopyDone = 0;
    this.renameCopyTotal = 0;
    this.renameCancelRequested = false;
    // 复制回退可能持续较久（大文件）：把进度与取消接入弹窗
    const hooks: RenameCopyHooks = new RenameCopyHooks();
    hooks.onCopyStart = (total: number): void => {
      this.renameCopyTotal = total;
      this.renameCopyDone = 0;
      this.renameCopying = true;
    };
    hooks.onCopyProgress = (copied: number, total: number): void => {
      this.renameCopyDone = copied;
      if (total > 0) {
        this.renameCopyTotal = total;
      }
    };
    hooks.isCancelled = (): boolean => {
      return this.renameCancelRequested;
    };
    try {
      const res: RenameResult = await svc.renameRecord(target.path, newName, hooks);
      this.renameCopying = false;
      this.renameCancelRequested = false;
      if (!res.ok) {
        this.renameError = res.message.length > 0 ? res.message : '重命名失败，请稍后重试';
        return;
      }
      this.renameOpen = false;
      this.renameTarget = null;
      this.renameBusy = false;
      this.renameError = '';
      if (res.renamed !== null) {
        this.setSelection(res.renamed);
      }
      this.runSearch();
      if (res.message.length > 0) {
        this.toast(res.message);
      } else if (!res.saved) {
        this.toast('已重命名为「' + newName + '」，但索引缓存写入失败，重启后请按 F5 刷新');
      } else if (res.usedCopyFallback) {
        this.toast('已重命名为「' + newName + '」（已复制为新文件，修改时间已更新）');
      } else {
        this.toast('已重命名为「' + newName + '」');
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      this.renameError = '重命名失败：' + (err.message !== undefined && err.message.length > 0 ? err.message : '未知错误');
    } finally {
      this.renameBusy = false;
      this.renameCopying = false;
      this.renameCancelRequested = false;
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

  /** 清空搜索词并立即刷新（Esc 在非模态状态下的行为） */
  private clearQuery(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
    this.query = '';
    this.searchTextSelected = false;
    this.queryErrors = [];
    this.runSearch();
  }

  /** 把系统 KeyCode 归一化为路由层使用的逻辑按键令牌 */
  private keyTokenOf(code: number): KeyToken {
    if (code === KeyCode.KEYCODE_K) {
      return KeyToken.K;
    }
    if (code === KeyCode.KEYCODE_C) {
      return KeyToken.C;
    }
    if (code === KeyCode.KEYCODE_F2) {
      return KeyToken.F2;
    }
    if (code === KeyCode.KEYCODE_F5) {
      return KeyToken.F5;
    }
    if (code === KeyCode.KEYCODE_ESCAPE) {
      return KeyToken.ESCAPE;
    }
    if (code === KeyCode.KEYCODE_ENTER || code === KeyCode.KEYCODE_NUMPAD_ENTER) {
      return KeyToken.ENTER;
    }
    if (code === KeyCode.KEYCODE_DPAD_DOWN) {
      return KeyToken.DOWN;
    }
    if (code === KeyCode.KEYCODE_DPAD_UP) {
      return KeyToken.UP;
    }
    return KeyToken.OTHER;
  }

  /**
   * 搜索框与根容器共用的按键处理；返回 true 表示已消费该事件（调用方应 stopPropagation）。
   * 判定逻辑全部在 core/KeyRouting.routeKey（单测覆盖），这里只把裁决出的动作落到页面状态上。
   * source 用于区分事件来自搜索框（文本编辑优先）还是页面其它区域。
   */
  private handleKey(event: KeyEvent, source: KeySource): boolean {
    if (event.type !== KeyType.Down) {
      return false;
    }
    const shift: boolean = this.hasShift(event);
    const input: KeyInput = new KeyInput(
      this.keyTokenOf(event.keyCode),
      this.hasCtrl(event),
      shift,
      true,
      source
    );
    const ctx: KeyContext = new KeyContext(
      this.renameOpen,
      this.settingsOpen,
      this.query.length > 0,
      this.selected !== null,
      this.hits.length > 0,
      this.searchTextSelected
    );
    const action: KeyAction = routeKey(input, ctx);
    return this.applyKeyAction(action, shift);
  }

  /** 执行路由结果；NONE 返回 false（不消费），其余动作均返回 true（消费并阻止冒泡） */
  private applyKeyAction(action: KeyAction, shift: boolean): boolean {
    if (action === KeyAction.NONE) {
      return false;
    }
    if (action === KeyAction.PASS_THROUGH || action === KeyAction.SWALLOW) {
      return true;
    }
    if (action === KeyAction.FOCUS_SEARCH) {
      this.focusSearch();
      return true;
    }
    if (action === KeyAction.REFRESH) {
      this.refreshAll(shift);
      return true;
    }
    if (action === KeyAction.CLOSE_RENAME) {
      this.closeRename();
      return true;
    }
    if (action === KeyAction.CLOSE_SETTINGS) {
      this.settingsOpen = false;
      this.focusSearch();
      return true;
    }
    if (action === KeyAction.CLEAR_QUERY) {
      this.clearQuery();
      return true;
    }
    if (action === KeyAction.CLEAR_SELECTION) {
      this.setSelection(null);
      return true;
    }
    if (action === KeyAction.RENAME_SELECTED) {
      const target: FileRecord | null = this.selected;
      if (target !== null) {
        this.openRename(target);
      }
      return true;
    }
    if (action === KeyAction.SELECT_NEXT) {
      this.moveSelection(1);
      return true;
    }
    if (action === KeyAction.SELECT_PREV) {
      this.moveSelection(-1);
      return true;
    }
    if (action === KeyAction.OPEN_SELECTED) {
      const current: FileRecord | null = this.selected;
      if (current !== null) {
        this.openRecord(current);
      }
      return true;
    }
    if (action === KeyAction.REVEAL_SELECTED) {
      const current: FileRecord | null = this.selected;
      if (current !== null) {
        this.revealRecord(current);
      }
      return true;
    }
    if (action === KeyAction.SELECT_FIRST) {
      if (this.hits.length > 0) {
        this.setSelection(this.hits[0].record);
      }
      return true;
    }
    if (action === KeyAction.COPY_FILE) {
      const current: FileRecord | null = this.selected;
      if (current !== null) {
        this.copyFile(current);
      }
      return true;
    }
    if (action === KeyAction.COPY_PATH) {
      const current: FileRecord | null = this.selected;
      if (current !== null) {
        this.copyPath(current);
      }
      return true;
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

    // 跨多个根目录的整体任务：一次取批量租约，根目录之间不释放，期间其他修改操作一律返回 busy
    const batch: number = svc.beginScanBatch();
    if (batch <= 0) {
      this.toast('正在更新索引，请稍候');
      return;
    }

    // 本轮批量扫描的取消令牌：进度区的「停止」按钮只请求取消，由扫描循环与根目录边界响应
    const token: ScanCancelToken = new ScanCancelToken();
    this.scanToken = token;
    this.scanCancelRequested = false;

    let scannedOk: number = 0;
    let upserts: number = 0;
    let removed: number = 0;
    let issuesFound: number = 0;
    let failedName: string = '';
    let failedMessage: string = '';
    const stop: ScanStopSummary = new ScanStopSummary();

    this.scanning = true;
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
        this.scanning = true;
        this.scanningRootId = target.id;
        this.progress = null;
        const hooks: ScanHooks = new ScanHooks();
        hooks.onProgress = (p: ScanProgress) => {
          if (this.scanToken === token) {
            this.progress = p;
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
            this.refreshFromService();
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
        this.refreshFromService();
      }
    } finally {
      svc.endScanBatch(batch);
      if (this.scanToken === token) {
        this.scanToken = null;
      }
      this.scanCancelRequested = false;
      this.scanningRootId = '';
      this.progress = null;
      this.refreshFromService();
    }
    this.runSearch();

    stop.completed = scannedOk;
    const stopMessage: string = describeScanStop(stop);
    if (stopMessage.length > 0) {
      this.toast(stopMessage);
      return;
    }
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

  /** 进度区「停止」按钮：请求取消当前扫描（幂等；枚举阶段立即中止，写入阶段写完当前根目录后停止） */
  private stopScan(): void {
    const token: ScanCancelToken | null = this.scanToken;
    if (!this.scanning || token === null || this.scanCancelRequested) {
      return;
    }
    token.requestCancel(Date.now());
    this.scanCancelRequested = true;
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
      const result: MutationResult = await svc.removeRoot(rootId);
      if (!result.ok) {
        this.toast(result.message.length > 0 ? result.message : '移除失败：索引位置不存在');
        return;
      }
      if (this.activeRootId === rootId) {
        this.activeRootId = '';
      }
      this.refreshFromService();
      this.runSearch();
      this.toast(result.message.length > 0 ? result.message : '已移除索引位置及其本地缓存');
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
    const result: MutationResult = svc.clearIssues();
    if (!result.ok) {
      this.toast(result.message.length > 0 ? result.message : '正在更新索引，请稍候');
      return;
    }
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

  private scanStatusText(): string {
    if (this.scanCancelRequested) {
      return '正在停止更新索引…';
    }
    const p: ScanProgress | null = this.progress;
    if (p === null) {
      return '正在更新索引…';
    }
    if (p.phase === ScanPhase.APPLYING && p.applyTotal > 0) {
      return '正在更新索引「' + p.rootName + '」… 写入 ' + formatNumber(p.applied) + ' / ' +
        formatNumber(p.applyTotal) + ' 项';
    }
    if (p.rootName.length === 0) {
      return '正在更新索引…';
    }
    const base: string = '正在索引「' + p.rootName + '」… 已发现 ' + formatNumber(p.filesSeen) + ' 项';
    if (isLargeScan(p.filesSeen)) {
      return base + '（条目较多，可随时停止）';
    }
    return base;
  }

  // ------------------------------------------------------------------
  // 局部视图
  // ------------------------------------------------------------------

  private renameTitle(): string {
    const target: FileRecord | null = this.renameTarget;
    return target !== null && target.isDir ? '重命名文件夹' : '重命名文件';
  }

  private renameDirLabel(): string {
    const target: FileRecord | null = this.renameTarget;
    return target !== null ? friendlyPath(target.dir) : '';
  }

  private renameOriginalLabel(): string {
    const target: FileRecord | null = this.renameTarget;
    return target !== null ? target.name : '';
  }

  @Builder
  SummaryBar() {
    Row() {
      if (this.scanning) {
        LoadingProgress()
          .width(14)
          .height(14)
          .color(C_ACCENT)
        Text(this.scanStatusText())
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT)
          .margin({ left: 8 })
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '55%' })
        if (this.query.trim().length > 0 || this.hasActiveFilter()) {
          Text('· 当前显示 ' + formatNumber(this.total) + ' 个匹配项')
            .fontSize(12)
            .fontColor(C_TEXT_3)
            .margin({ left: 5 })
            .maxLines(1)
        }
      } else if (this.query.trim().length > 0 || this.hasActiveFilter()) {
        Text('找到 ' + formatNumber(this.total) + ' 个匹配项')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_TEXT)
        Text(this.elapsedMs.toFixed(1) + ' ms')
          .fontSize(10.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_ACCENT)
          .backgroundColor(C_ACCENT_SOFT)
          .borderRadius(6)
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .margin({ left: 8 })
      } else {
        Text('共索引 ' + formatNumber(this.totalIndexed) + ' 项')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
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

      // 停止按钮固定在右侧（不随左侧进度文字长度移动），扫描期间可随时点击
      if (this.scanning) {
        Text(this.scanCancelRequested ? '正在停止…' : '停止')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.scanCancelRequested ? C_TEXT_4 : C_RED)
          .backgroundColor(this.scanCancelRequested ? C_FILL_1 : C_RED_BG)
          .border({ width: 1, color: this.scanCancelRequested ? C_BORDER : C_RED_BORDER })
          .borderRadius(11)
          .padding({ left: 10, right: 10, top: 3, bottom: 3 })
          .margin({ right: 10 })
          .onClick(() => {
            this.stopScan();
          })
      }

      if (this.selected !== null && !this.scanning) {
        Row() {
          Image($r('app.media.ic_edit'))
            .width(11)
            .height(11)
            .fillColor(C_TEXT_3)
          Text('F2 重命名')
            .fontSize(11)
            .fontColor(C_TEXT_3)
            .margin({ left: 4 })
        }
        .alignItems(VerticalAlign.Center)
        .margin({ right: 10 })
      }

      if (this.activeRootId.length > 0) {
        Row() {
          Text('位置：' + this.rootNameFor(this.activeRootId))
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_ACCENT)
            .maxLines(1)
            .constraintSize({ maxWidth: 168 })
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Image($r('app.media.ic_close'))
            .width(10)
            .height(10)
            .fillColor(C_ACCENT)
            .margin({ left: 6 })
        }
        .height(26)
        .padding({ left: 10, right: 8 })
        .backgroundColor(C_ACCENT_SOFT)
        .border({ width: 1, color: C_ACCENT_BORDER })
        .borderRadius(13)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.selectRoot('');
          this.focusSearch();
        })
      }
    }
    .width('100%')
    .height(28)
    .margin({ bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  RenameOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(C_OVERLAY)
        .onClick(() => {
          this.closeRename();
        })

      Column() {
        Row() {
          Stack() {
            Image($r('app.media.ic_edit'))
              .width(20)
              .height(20)
              .fillColor(C_ON_ACCENT)
          }
          .width(44)
          .height(44)
          .borderRadius(14)
          .linearGradient({
            angle: 135,
            colors: [[C_ACCENT_GRAD_START, 0.0], [C_ACCENT_GRAD_END, 1.0]]
          })
          .shadow({ radius: 14, color: C_SHADOW_CARD, offsetY: 5 })

          Column() {
            Text(this.renameTitle())
              .fontSize(17.5)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
            Text('所在位置：' + this.renameDirLabel())
              .fontSize(11.5)
              .fontColor(C_TEXT_3)
              .margin({ top: 3 })
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 13, right: 10 })

          Stack() {
            Image($r('app.media.ic_close'))
              .width(13)
              .height(13)
              .fillColor(C_TEXT_3)
          }
          .width(30)
          .height(30)
          .borderRadius(9)
          .backgroundColor(C_FILL_1)
          .onClick(() => {
            this.closeRename();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text('新名称')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_2)
          .width('100%')
          .margin({ top: 22, bottom: 8 })

        TextInput({
          text: this.renameValue,
          controller: this.renameController,
          placeholder: '输入新的文件或文件夹名称'
        })
          .id(RENAME_INPUT_ID)
          .width('100%')
          .height(46)
          .fontSize(15)
          .fontColor(C_TEXT)
          .placeholderColor(C_TEXT_4)
          .placeholderFont({ size: 14 })
          .backgroundColor(C_FILL_1)
          .borderRadius(12)
          .border({
            width: 1.5,
            color: this.renameLiveError().length > 0 ? C_RED :
              (this.renameFocused ? C_ACCENT : C_BORDER)
          })
          .padding({ left: 14, right: 14 })
          .caretColor(C_ACCENT)
          .enterKeyType(EnterKeyType.Done)
          .onChange((value: string) => {
            this.renameValue = value;
            if (this.renameError.length > 0) {
              this.renameError = '';
            }
          })
          .onFocus(() => {
            this.renameFocused = true;
          })
          .onBlur(() => {
            this.renameFocused = false;
          })
          .onSubmit((enterKey: EnterKeyType) => {
            this.confirmRename();
          })

        if (this.renameLiveError().length > 0) {
          Text(this.renameLiveError())
            .fontSize(12)
            .fontColor(C_RED)
            .lineHeight(17)
            .width('100%')
            .margin({ top: 9 })
        } else {
          Text('原名称：' + this.renameOriginalLabel() + ' · Enter 确认，Esc 取消')
            .fontSize(11.5)
            .fontColor(C_TEXT_3)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 9 })
        }

        if (this.renameBusy && this.renameCopying) {
          Column() {
            Row() {
              Row()
                .width(this.renameCopyPercent().toString() + '%')
                .height(6)
                .backgroundColor(C_ACCENT)
                .borderRadius(3)
            }
            .width('100%')
            .height(6)
            .backgroundColor(C_FILL_1)
            .borderRadius(3)
            .justifyContent(FlexAlign.Start)

            Text(this.renameCopyHint())
              .fontSize(11.5)
              .fontColor(C_TEXT_3)
              .lineHeight(17)
              .width('100%')
              .margin({ top: 8 })
          }
          .width('100%')
          .margin({ top: 12 })
        }

        Row() {
          Text(this.renameBusy ? (this.renameCancelRequested ? '正在取消…' : '取消复制') : '取消')
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.renameBusy && !this.renameCopying ? C_TEXT_4 : C_TEXT_2)
            .textAlign(TextAlign.Center)
            .height(42)
            .layoutWeight(1)
            .backgroundColor(C_SURFACE)
            .border({ width: 1, color: C_BORDER })
            .borderRadius(11)
            .onClick(() => {
              if (this.renameBusy) {
                if (this.renameCopying) {
                  this.renameCancelRequested = true;
                }
                return;
              }
              this.closeRename();
            })

          Text(this.renameBusy ? (this.renameCopying ? '复制中…' : '重命名中…') : '重命名')
            .fontSize(13.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_ON_ACCENT)
            .textAlign(TextAlign.Center)
            .height(42)
            .layoutWeight(1)
            .backgroundColor(this.renameCanSubmit() ? C_ACCENT : C_ACCENT_DISABLED)
            .borderRadius(11)
            .margin({ left: 10 })
            .onClick(() => {
              this.confirmRename();
            })
        }
        .width('100%')
        .margin({ top: 22 })
      }
      .width(484)
      .padding({ left: 24, right: 24, top: 22, bottom: 22 })
      .backgroundColor(C_SURFACE)
      .borderRadius(22)
      .border({ width: 1, color: C_BORDER_SOFT })
      .shadow({ radius: 48, color: C_SHADOW_FLOAT, offsetY: 18 })
      .onClick(() => {
      })
    }
    .width('100%')
    .height('100%')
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
              return this.handleKey(event, KeySource.TEXT_INPUT);
            },
            onTextSelectionChanged: (selected: boolean) => {
              this.searchTextSelected = selected;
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
            .padding({ left: 20, right: 14, top: 8 })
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
                onRename: (rec: FileRecord) => {
                  this.openRename(rec);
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
          .padding({ left: 20, right: 14, top: 10, bottom: 16 })
          .onClick(() => {
            if (!this.settingsOpen && !this.renameOpen) {
              this.focusSearch();
            }
          })
        }
        .layoutWeight(1)
        .height('100%')
        .backgroundColor(Color.Transparent)

        DetailPanel({
          record: $selected,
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
          onRename: (rec: FileRecord) => {
            this.openRename(rec);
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
      .linearGradient({
        angle: 145,
        colors: [[C_BG_GRAD_START, 0.0], [C_BG_GRAD_END, 1.0]]
      })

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

      if (this.renameOpen) {
        this.RenameOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG_GRAD_END)
    .onKeyEvent((event: KeyEvent) => {
      if (this.handleKey(event, KeySource.GLOBAL)) {
        event.stopPropagation();
      }
    })
  }
}
