import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import {
  FileKind,
  FileRecord,
  IndexIssue,
  IndexRoot,
  IndexStats,
  ParsedQuery,
  ScanProgress,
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
import { formatNumber } from '../core/Formatters';
import {
  KeyAction,
  KeyContext,
  KeyInput,
  KeySource,
  KeyToken,
  routeKey
} from '../core/KeyRouting';
import { describeScanStatus } from '../core/ScanControl';
import { buildDiagnostics, DiagnosticsInput } from '../core/Diagnostics';
import { nextClockDelayMs, startOfLocalDay } from '../core/ClockPolicy';
import { APP_VERSION_FALLBACK } from '../common/AppInfo';
import { Notice, NoticeAction, NoticeTone } from '../common/Notice';
import { deriveNotices, NoticeInput } from '../core/Notices';
import {
  C_ACCENT,
  C_ACCENT_BORDER,
  C_ACCENT_SOFT,
  C_AMBER,
  C_BG_GRAD_END,
  C_BG_GRAD_START,
  C_BORDER,
  C_FILL_1,
  C_RED,
  C_RED_BG,
  C_RED_BORDER,
  C_TEXT,
  C_TEXT_3,
  C_TEXT_4,
  SEARCH_INPUT_ID
} from '../common/Theme';
import {
  STR_CLIPBOARD_UNAVAILABLE,
  STR_COPY_NAME_OK,
  STR_COPY_PATH_OK,
  STR_DIAGNOSTICS_COPIED
} from '../common/Strings';
import { IndexService, InitResult, RenameCopyHooks, RenameResult } from '../services/IndexService';
import { IndexController, IndexHost } from '../services/IndexController';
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
import { RenameDialog } from '../components/RenameDialog';

const SEARCH_DEBOUNCE_MS: number = 110;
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
  /** 相对时间基准（侧栏最近更新、设置抽屉位置与异常时间），按需在文案可能变化的边界附近刷新 */
  @State nowMs: number = Date.now();
  /** 结果行时间基准：当天本地零点，只在跨天时变化一次，避免分钟级时钟触发 300 行结果重复计算 */
  @State dayAnchorMs: number = startOfLocalDay(Date.now());
  @State ready: boolean = false;

  // 界面状态
  @State settingsOpen: boolean = false;
  @State appearance: number = APPEARANCE_SYSTEM;
  @State dismissedIds: string[] = [];
  @State extraNotices: Notice[] = [];
  /** 顶部横幅（由 core/Notices.deriveNotices 纯函数派生；状态变化时计算一次，build 直接使用） */
  @State notices: Notice[] = [];

  // 重命名弹窗：页面只保留目标记录，输入、校验、复制进度等状态由 RenameDialog 自身持有
  @State renameTarget: FileRecord | null = null;

  private service: IndexService | null = null;
  private controller: IndexController | null = null;
  private searchSeq: number = 0;
  /** 重命名弹窗提交中（由 RenameDialog 回调同步；用于 Esc 关闭守卫） */
  private renameBusyFlag: boolean = false;
  /** 搜索框内是否存在非空文本选区（决定搜索框来源的 Ctrl+C 是复制文本还是复制文件） */
  private searchTextSelected: boolean = false;
  private abilityContext: common.UIAbilityContext | null = null;
  private debounceTimer: number = -1;
  private clockTimer: number = -1;
  private clockStopped: boolean = false;

  // ------------------------------------------------------------------
  // 生命周期
  // ------------------------------------------------------------------

  aboutToAppear(): void {
    try {
      const hostContext: common.Context | undefined = this.getUIContext().getHostContext();
      if (hostContext === undefined) {
        throw new Error('无法获取应用上下文');
      }
      this.abilityContext = hostContext as common.UIAbilityContext;
      this.service = new IndexService(this.abilityContext);
      // 后台保存结束（成功或失败）后刷新保存状态，及时更新「索引未能写入缓存」横幅
      this.service.setOnSaveSettled(() => {
        this.refreshFromService();
      });
      this.controller = new IndexController(this.service, this.abilityContext);
      const host: IndexHost = new IndexHost();
      host.onToast = (message: string): void => {
        this.toast(message);
      };
      host.onDataChanged = (): void => {
        this.refreshFromService();
      };
      host.onSearch = (): void => {
        this.runSearch();
      };
      host.onOpenSettings = (): void => {
        this.settingsOpen = true;
        this.scheduleClock();
      };
      host.onActiveRoot = (rootId: string): void => {
        this.activeRootId = rootId;
      };
      host.onScanState = (scanning: boolean, scanningRootId: string, progress: ScanProgress | null,
        cancelRequested: boolean): void => {
        this.scanning = scanning;
        this.scanningRootId = scanningRootId;
        this.progress = progress;
        this.scanCancelRequested = cancelRequested;
      };
      this.controller.setHost(host);
      this.appearance = AppearanceService.load(this.abilityContext);
    } catch (error) {
      this.extraNotices = [new Notice('env_fail', NoticeTone.ERROR, '无法获取应用上下文',
        '索引服务未能启动，请重启应用后重试。', NoticeAction.NONE, '')];
      this.refreshNotices();
      this.ready = true;
      return;
    }
    this.applyClock(Date.now());
    this.scheduleClock();
    this.initialize();
  }

  aboutToDisappear(): void {
    if (this.debounceTimer >= 0) {
      clearTimeout(this.debounceTimer);
      this.debounceTimer = -1;
    }
    if (this.clockTimer >= 0) {
      clearTimeout(this.clockTimer);
      this.clockTimer = -1;
    }
    this.clockStopped = true;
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
      const ctrl: IndexController | null = this.controller;
      if (ctrl !== null) {
        await ctrl.refreshOnStartup();
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const msg: string = err.message !== undefined && err.message.length > 0 ? err.message : '未知错误';
      this.extraNotices = [new Notice('init_fail', NoticeTone.ERROR, '初始化本地索引失败', msg,
        NoticeAction.OPEN_SETTINGS, '打开设置')];
      this.refreshNotices();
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
    this.refreshNotices();
    this.scheduleClock();
  }

  private applyClock(now: number): void {
    this.nowMs = now;
    const day: number = startOfLocalDay(now);
    if (day > 0 && day !== this.dayAnchorMs) {
      this.dayAnchorMs = day;
    }
  }

  /** 当前确实以相对时间展示的时间戳：侧栏「最近更新」、设置抽屉打开时各位置的上次扫描 / 完整校验与异常时间 */
  private collectClockTimestamps(): number[] {
    const list: number[] = [];
    for (let i = 0; i < this.roots.length; i++) {
      const root: IndexRoot = this.roots[i];
      if (root.lastScanAt > 0) {
        list.push(root.lastScanAt);
      }
      if (this.settingsOpen && root.lastFullScanAt > 0) {
        list.push(root.lastFullScanAt);
      }
    }
    if (this.settingsOpen) {
      for (let i = 0; i < this.issues.length; i++) {
        list.push(this.issues[i].time);
      }
    }
    return list;
  }

  /** 按「下一次文案可能变化的时刻」安排下一次时钟刷新（最长 60 秒，跨天零点必醒） */
  private scheduleClock(): void {
    if (this.clockStopped) {
      return;
    }
    if (this.clockTimer >= 0) {
      clearTimeout(this.clockTimer);
      this.clockTimer = -1;
    }
    const delay: number = nextClockDelayMs(Date.now(), this.collectClockTimestamps());
    this.clockTimer = setTimeout(() => {
      this.clockTimer = -1;
      if (this.clockStopped) {
        return;
      }
      this.applyClock(Date.now());
      this.scheduleClock();
    }, delay);
  }

  /** 重新派生顶部横幅（纯函数 deriveNotices，状态变化时调用一次，避免在 build 中重复计算） */
  private refreshNotices(): void {
    const input: NoticeInput = new NoticeInput();
    input.roots = this.roots;
    input.issues = this.issues;
    input.saveOk = this.saveOk;
    input.saveMessage = this.saveMessage;
    input.extraNotices = this.extraNotices;
    input.dismissedIds = this.dismissedIds;
    this.notices = deriveNotices(input);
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
    this.applyClock(now);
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
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.selectRoot(rootId);
      return;
    }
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
      this.toast(STR_CLIPBOARD_UNAVAILABLE);
    }
  }

  private async copyPath(rec: FileRecord): Promise<void> {
    try {
      const res: ActionResult = await FileActions.copyText(rec.path);
      this.toast(res.ok ? STR_COPY_PATH_OK : res.message);
    } catch (error) {
      this.toast(STR_CLIPBOARD_UNAVAILABLE);
    }
  }

  private async copyName(rec: FileRecord): Promise<void> {
    try {
      const res: ActionResult = await FileActions.copyText(rec.name);
      this.toast(res.ok ? STR_COPY_NAME_OK : res.message);
    } catch (error) {
      this.toast(STR_CLIPBOARD_UNAVAILABLE);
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
    // 只需设置目标记录：RenameDialog 挂载后会自行初始化输入值、焦点与选区
    this.renameBusyFlag = false;
    this.renameTarget = rec;
  }

  private closeRename(): void {
    if (this.renameBusyFlag) {
      return;
    }
    this.renameTarget = null;
    this.focusSearch();
  }

  /** 弹窗提交成功后的收尾：关闭弹窗、同步选中项、刷新列表并按结果提示 */
  private handleRenamed(res: RenameResult, newName: string, target: FileRecord): void {
    this.renameBusyFlag = false;
    this.renameTarget = null;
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
      this.renameTarget !== null,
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
      this.scheduleClock();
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
  // 控制器委托：流程实现位于 services/IndexController（页面只转发调用）
  // ------------------------------------------------------------------

  private refreshAll(full: boolean): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.refreshAll(full);
    }
  }

  /** 生成诊断信息并复制到剪切板：只含版本、统计、根目录状态与最近异常，不含完整路径 */
  private copyDiagnostics(): void {
    const input: DiagnosticsInput = new DiagnosticsInput();
    input.version = APP_VERSION_FALLBACK;
    input.nowMs = Date.now();
    input.stats = this.stats;
    input.roots = this.roots;
    input.issues = this.issues;
    input.saveOk = this.saveOk;
    input.saveMessage = this.saveMessage;
    const text: string = buildDiagnostics(input);
    FileActions.copyText(text).then((res: ActionResult) => {
      this.toast(res.ok ? STR_DIAGNOSTICS_COPIED : res.message);
    });
  }

  private stopScan(): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.stopScan();
    }
  }

  private addRootFlow(): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.addRootFlow();
    }
  }

  private reauthorizeFlow(rootId: string): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.reauthorizeFlow(rootId);
    }
  }

  private removeRootFlow(rootId: string): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.removeRootFlow(rootId);
    }
  }

  private rebuildRoot(rootId: string): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.runScan([rootId], true);
    }
  }

  private addExcludeFlow(rule: string): boolean {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      return ctrl.addExcludeFlow(rule);
    }
    return false;
  }

  private removeExcludeFlow(rule: string): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.removeExcludeFlow(rule);
    }
  }

  private clearIssuesFlow(): void {
    const ctrl: IndexController | null = this.controller;
    if (ctrl !== null) {
      ctrl.clearIssuesFlow();
    }
  }

  private openSettings(): void {
    this.refreshFromService();
    this.settingsOpen = true;
    this.scheduleClock();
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

  private dismissNotice(n: Notice): void {
    if (this.dismissedIds.indexOf(n.id) < 0) {
      this.dismissedIds = this.dismissedIds.concat([n.id]);
    }
    this.refreshNotices();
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
    return describeScanStatus(this.scanCancelRequested, this.progress);
  }

  // ------------------------------------------------------------------
  // 局部视图
  // ------------------------------------------------------------------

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
            scopeName: this.activeRootId.length > 0 ? this.rootNameFor(this.activeRootId) : '',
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

          if (this.notices.length > 0) {
            Column() {
              NoticeBanner({
                notices: this.notices,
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
                dayAnchorMs: this.dayAnchorMs,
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
            if (!this.settingsOpen && this.renameTarget === null) {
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
            this.scheduleClock();
            this.focusSearch();
          },
          onAddRoot: () => {
            this.addRootFlow();
          },
          onReauth: (rootId: string) => {
            this.reauthorizeFlow(rootId);
          },
          onRebuild: (rootId: string) => {
            this.rebuildRoot(rootId);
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
          },
          onFullRefresh: () => {
            this.refreshAll(true);
          },
          onCopyDiagnostics: () => {
            this.copyDiagnostics();
          }
        })
      }

      if (this.renameTarget !== null) {
        RenameDialog({
          target: this.renameTarget,
          renameAction: (target: FileRecord, newName: string, hooks: RenameCopyHooks): Promise<RenameResult> => {
            const svc: IndexService | null = this.service;
            if (svc === null) {
              return Promise.resolve(new RenameResult());
            }
            return svc.renameRecord(target.path, newName, hooks);
          },
          onRenamed: (res: RenameResult, newName: string, target: FileRecord) => {
            this.handleRenamed(res, newName, target);
          },
          onClosed: () => {
            this.closeRename();
          },
          onBusyChange: (busy: boolean) => {
            this.renameBusyFlag = busy;
          }
        })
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
