import {
  FileKind,
  FileRecord,
  HighlightRange,
  IndexStats,
  ParsedQuery,
  QueryTerm,
  QueryTermType,
  SearchHit,
  SearchRequest,
  SearchResult,
  SortBy
} from './Models';
import { buildHighlightRanges, highlightTerms } from './Highlights';
import { SizeBounds, sizeBoundsForFilter, TimeBounds, timeBoundsForFilter } from './QueryParser';
import { RankedItem, TopKCollector } from './TopK';
import { intersectAll } from './PostingOps';
import { SEARCH_LIMIT } from './Limits';

/**
 * 协作式检索控制：每处理 chunkSize 个候选让出一次事件循环，
 * 并通过 shouldCancel 响应「已有更新的查询」等取消请求。
 * 让出期间索引可能被修改（扫描应用、重命名）：候选 id 只增不复用，
 * 失效记录读到 null 即跳过，最终结果在下一次查询到来时会被丢弃。
 */
export class SearchControl {
  shouldCancel: () => boolean = () => false;
  yieldFn: () => Promise<void> = () => Promise.resolve();
  chunkSize: number = 20000;
}

/** 单次检索的公共上下文（同步与协作式两条路径共用，保证结果一致） */
class SearchContext {
  parsed: ParsedQuery = new ParsedQuery();
  relevance: boolean = false;
  matchPath: boolean = false;
  timeBounds: TimeBounds | null = null;
  sizeBounds: SizeBounds | null = null;
  texts: string[] = [];
  hasTextQuery: boolean = false;
  candidates: number[] | null = null;
  collector: TopKCollector = new TopKCollector(0, (a: RankedItem, b: RankedItem): number => 0);
}

/**
 * 内存搜索索引
 * ------------------------------------------------------------------
 * - 主存储：records 数组（墓碑删除，定期 compact），pathToId 做路径去重与更新定位；
 * - 名称三元组倒排：trigram -> 记录 id 列表，用于在「文件名模式」下快速缩小候选集；
 * - 路径/完整路径模式、短词（< 3 字符）回退全量扫描；
 * - 所有查询条件在候选集上二次校验，保证倒排只是加速结构，不影响正确性。
 */
export class SearchIndex {
  private records: (FileRecord | null)[] = [];
  private pathToId: Map<string, number> = new Map();
  private trigrams: Map<string, number[]> = new Map();
  private aliveCount: number = 0;
  private deadCount: number = 0;
  private folderCount: number = 0;
  private fileCount: number = 0;
  /** 批量应用嵌套深度：>0 时暂不触发 compact，由批量结束后的空闲调度统一处理 */
  private bulkDepth: number = 0;
  /** 结构变更序号：每次增删记录递增，用于协作式重建判断期间是否被修改 */
  private mutationSeq: number = 0;
  /** 协作式重建进行中标记，避免并发重建 */
  private rebuilding: boolean = false;
  /**
   * 正在进行的协作式检索数量。>0 时禁止 compact（compact 会按顺序重新编号记录 id，
   * 让协程让出期间持有的候选 id 指向别的记录）；墓碑清理推迟到检索结束后由空闲调度处理。
   */
  private activeSearches: number = 0;

  private resetStorage(): void {
    this.records = [];
    this.pathToId = new Map();
    this.trigrams = new Map();
    this.aliveCount = 0;
    this.deadCount = 0;
    this.folderCount = 0;
    this.fileCount = 0;
  }

  /** 用完整记录集重建索引（启动加载缓存、测试） */
  load(records: FileRecord[]): void {
    this.resetStorage();
    for (let i = 0; i < records.length; i++) {
      this.addRecordInternal(records[i]);
    }
  }

  clear(): void {
    this.resetStorage();
  }

  size(): number {
    return this.aliveCount;
  }

  stats(): IndexStats {
    const s: IndexStats = new IndexStats();
    s.total = this.aliveCount;
    s.files = this.fileCount;
    s.folders = this.folderCount;
    s.dead = this.deadCount;
    s.trigrams = this.trigrams.size;
    return s;
  }

  countRoot(rootId: string): IndexStats {
    const s: IndexStats = new IndexStats();
    for (let id = 0; id < this.records.length; id++) {
      const rec: FileRecord | null = this.records[id];
      if (rec === null || rec.rootId !== rootId) {
        continue;
      }
      s.total++;
      if (rec.isDir) {
        s.folders++;
      } else {
        s.files++;
      }
    }
    return s;
  }

  exportRecords(): FileRecord[] {
    const out: FileRecord[] = [];
    for (let id = 0; id < this.records.length; id++) {
      const rec: FileRecord | null = this.records[id];
      if (rec !== null) {
        out.push(rec);
      }
    }
    return out;
  }

  /** 按完整路径取当前存活记录（重命名 / 冲突判断用） */
  getRecord(path: string): FileRecord | null {
    const id: number | undefined = this.pathToId.get(path);
    if (id === undefined) {
      return null;
    }
    return this.records[id];
  }

  /** 增量添加或更新单条记录（同路径覆盖旧版本） */
  addRecord(rec: FileRecord): void {
    const existing: number | undefined = this.pathToId.get(rec.path);
    if (existing !== undefined) {
      this.removeId(existing);
    }
    this.addRecordInternal(rec);
    this.maybeCompact();
  }

  private addRecordInternal(rec: FileRecord): number {
    const id: number = this.records.length;
    this.records.push(rec);
    this.mutationSeq++;
    this.pathToId.set(rec.path, id);
    this.aliveCount++;
    if (rec.isDir) {
      this.folderCount++;
    } else {
      this.fileCount++;
    }
    this.indexNameGrams(id, rec.lowerName);
    return id;
  }

  private indexNameGrams(id: number, lowerName: string): void {
    const len: number = lowerName.length;
    if (len < 3) {
      return;
    }
    const seen: Set<string> = new Set();
    for (let i = 0; i <= len - 3; i++) {
      const gram: string = lowerName.substring(i, i + 3);
      if (seen.has(gram)) {
        continue;
      }
      seen.add(gram);
      const posting: number[] | undefined = this.trigrams.get(gram);
      if (posting === undefined) {
        this.trigrams.set(gram, [id]);
      } else {
        posting.push(id);
      }
    }
  }

  private removeId(id: number): boolean {
    const rec: FileRecord | null = this.records[id];
    if (rec === null) {
      return false;
    }
    this.records[id] = null;
    this.mutationSeq++;
    if (this.pathToId.get(rec.path) === id) {
      this.pathToId.delete(rec.path);
    }
    this.aliveCount--;
    this.deadCount++;
    if (rec.isDir) {
      this.folderCount--;
    } else {
      this.fileCount--;
    }
    return true;
  }

  removePath(path: string): boolean {
    const id: number | undefined = this.pathToId.get(path);
    if (id === undefined) {
      return false;
    }
    return this.removeId(id);
  }

  /** 删除某路径及其整棵子树（目录被删除/改名为文件/被排除时使用） */
  removeByPrefix(prefix: string): number {
    let removed: number = 0;
    for (let id = 0; id < this.records.length; id++) {
      const rec: FileRecord | null = this.records[id];
      if (rec === null) {
        continue;
      }
      if (rec.path === prefix || rec.path.startsWith(prefix + '/')) {
        if (this.removeId(id)) {
          removed++;
        }
      }
    }
    return removed;
  }

  removeRoot(rootId: string): number {
    let removed: number = 0;
    for (let id = 0; id < this.records.length; id++) {
      const rec: FileRecord | null = this.records[id];
      if (rec !== null && rec.rootId === rootId) {
        if (this.removeId(id)) {
          removed++;
        }
      }
    }
    this.maybeCompact();
    return removed;
  }

  /** 批量应用期间暂停自动 compact（可嵌套），退出最外层时再按需触发 */
  beginBulk(): void {
    this.bulkDepth++;
  }

  /**
   * 结束批量应用。suppressCompact=true 时不在此刻同步 compact，
   * 由调用方在空闲时通过 compactCooperative 分批重建（避免长时间阻塞 UI 线程）。
   */
  endBulk(suppressCompact: boolean = false): void {
    if (this.bulkDepth > 0) {
      this.bulkDepth--;
    }
    if (this.bulkDepth === 0 && !suppressCompact) {
      this.maybeCompact();
    }
  }

  /**
   * 分批 upsert 记录（records[from, to)），仅收录 rootId 匹配的记录；同名路径覆盖旧版本。
   * 不触发 compact，调用方需用 beginBulk/endBulk 包裹并在批次之间自行让出。
   * 返回实际新增的条数。
   */
  addRecordsBatch(records: FileRecord[], rootId: string, from: number, to: number): number {
    const start: number = from < 0 ? 0 : from;
    const end: number = to > records.length ? records.length : to;
    let added: number = 0;
    for (let i = start; i < end; i++) {
      const rec: FileRecord = records[i];
      if (rec.rootId !== rootId) {
        continue;
      }
      // 极端情况下（缓存脏数据）同一路径重复出现，保底覆盖
      const existing: number | undefined = this.pathToId.get(rec.path);
      if (existing !== undefined) {
        this.removeId(existing);
      }
      this.addRecordInternal(rec);
      added++;
    }
    return added;
  }

  /** 应用扫描删除项：先整棵子树前缀，再单个路径 */
  applyRemovals(removedPaths: string[], removedPrefixes: string[]): void {
    for (let i = 0; i < removedPrefixes.length; i++) {
      this.removeByPrefix(removedPrefixes[i]);
    }
    for (let i = 0; i < removedPaths.length; i++) {
      this.removePath(removedPaths[i]);
    }
  }

  /** 全量替换某个根目录的全部记录（首次索引 / 重建索引） */
  replaceRoot(rootId: string, records: FileRecord[]): void {
    this.beginBulk();
    try {
      this.removeRoot(rootId);
      this.addRecordsBatch(records, rootId, 0, records.length);
    } finally {
      this.endBulk();
    }
  }

  /** 增量应用扫描结果：先删除，再 upsert */
  applyDelta(rootId: string, upserts: FileRecord[], removedPaths: string[], removedPrefixes: string[]): void {
    this.beginBulk();
    try {
      this.applyRemovals(removedPaths, removedPrefixes);
      this.addRecordsBatch(upserts, rootId, 0, upserts.length);
    } finally {
      this.endBulk();
    }
  }

  /** 按条件批量清理（排除规则变化时使用），返回删除条数 */
  pruneWhere(predicate: (rec: FileRecord) => boolean): number {
    let removed: number = 0;
    for (let id = 0; id < this.records.length; id++) {
      const rec: FileRecord | null = this.records[id];
      if (rec !== null && predicate(rec)) {
        if (this.removeId(id)) {
          removed++;
        }
      }
    }
    this.maybeCompact();
    return removed;
  }

  /** 墓碑是否已达到需要重建结构的阈值 */
  needsCompact(): boolean {
    return this.deadCount >= 2048 && this.deadCount * 10 >= this.aliveCount * 3;
  }

  private maybeCompact(): void {
    // 批量应用、协作式检索、协作式重建期间都不得同步 compact（会重排记录 id，并打断在途协程）
    if (this.bulkDepth > 0 || this.activeSearches > 0 || this.rebuilding) {
      return;
    }
    if (this.needsCompact()) {
      this.compact();
    }
  }

  /** 清理墓碑并重建倒排；也作为索引结构异常时的自愈入口 */
  rebuildStructures(): void {
    this.compact();
  }

  private compact(): void {
    const alive: FileRecord[] = this.exportRecords();
    this.resetStorage();
    for (let i = 0; i < alive.length; i++) {
      this.addRecordInternal(alive[i]);
    }
  }

  /**
   * 协作式重建：每批 chunk 条记录让出一次事件循环，期间旧结构仍可正常响应查询。
   * 构建完成后若索引未被其他操作修改（mutationSeq 不变）则整体替换结构并返回 true；
   * 若期间被修改、或无需重建则放弃本次结果并返回 false（稍后可再次调用）。
   */
  async compactCooperative(yieldFn: () => Promise<void>, chunk: number = 4000): Promise<boolean> {
    if (this.rebuilding || this.activeSearches > 0 || !this.needsCompact()) {
      return false;
    }
    this.rebuilding = true;
    try {
      const seq: number = this.mutationSeq;
      const alive: FileRecord[] = this.exportRecords();
      const temp: SearchIndex = new SearchIndex();
      const step: number = chunk > 0 ? Math.floor(chunk) : 4000;
      for (let i = 0; i < alive.length; i += step) {
        if (this.mutationSeq !== seq) {
          return false;
        }
        const end: number = Math.min(alive.length, i + step);
        for (let j = i; j < end; j++) {
          temp.addRecordInternal(alive[j]);
        }
        await yieldFn();
      }
      if (this.mutationSeq !== seq) {
        return false;
      }
      this.records = temp.records;
      this.pathToId = temp.pathToId;
      this.trigrams = temp.trigrams;
      this.aliveCount = temp.aliveCount;
      this.deadCount = temp.deadCount;
      this.folderCount = temp.folderCount;
      this.fileCount = temp.fileCount;
      return true;
    } finally {
      this.rebuilding = false;
    }
  }

  // ------------------------------------------------------------------
  // 查询
  // ------------------------------------------------------------------

  /**
   * 同步检索：候选集（多词倒排求交）+ 有界 Top-K 堆，不再构造全量命中数组与全量排序。
   * 索引规模很大时界面应改用 searchCooperative 分片让出，避免长时间占用 UI 线程。
   */
  search(request: SearchRequest): SearchResult {
    const startedAt: number = Date.now();
    const ctx: SearchContext = this.prepareSearch(request, startedAt);
    const collector: TopKCollector = ctx.collector;
    if (ctx.candidates !== null) {
      for (let i = 0; i < ctx.candidates.length; i++) {
        const rec: FileRecord | null = this.records[ctx.candidates[i]];
        if (rec === null) {
          continue;
        }
        if (this.passesFilters(rec, request, ctx.timeBounds, ctx.sizeBounds)) {
          collector.offer(rec, ctx.relevance ? this.computeScore(rec, ctx.parsed, ctx.matchPath) : 0);
        }
      }
    } else {
      for (let id = 0; id < this.records.length; id++) {
        const rec: FileRecord | null = this.records[id];
        if (rec === null) {
          continue;
        }
        if (this.passesFilters(rec, request, ctx.timeBounds, ctx.sizeBounds)) {
          collector.offer(rec, ctx.relevance ? this.computeScore(rec, ctx.parsed, ctx.matchPath) : 0);
        }
      }
    }
    return this.buildResult(ctx, collector, startedAt);
  }

  /**
   * 协作式检索：每处理 chunkSize 个候选让出一次事件循环并检查取消标记。
   * 返回 null 表示已被取消（调用方应丢弃结果）；结果与同步 search 完全一致。
   */
  async searchCooperative(request: SearchRequest, control: SearchControl): Promise<SearchResult | null> {
    this.activeSearches++;
    try {
      return await this.searchCooperativeInner(request, control);
    } finally {
      this.activeSearches--;
    }
  }

  private async searchCooperativeInner(request: SearchRequest, control: SearchControl): Promise<SearchResult | null> {
    const startedAt: number = Date.now();
    const ctx: SearchContext = this.prepareSearch(request, startedAt);
    const collector: TopKCollector = ctx.collector;
    const step: number = control.chunkSize > 0 ? Math.floor(control.chunkSize) : 20000;
    let sinceYield: number = 0;
    if (ctx.candidates !== null) {
      // 快照候选 id：让出期间倒排 posting 可能被裁剪或追加，快照保证本轮语义稳定
      const candidates: number[] = ctx.candidates.slice();
      for (let i = 0; i < candidates.length; i++) {
        const rec: FileRecord | null = this.records[candidates[i]];
        if (rec !== null && this.passesFilters(rec, request, ctx.timeBounds, ctx.sizeBounds)) {
          collector.offer(rec, ctx.relevance ? this.computeScore(rec, ctx.parsed, ctx.matchPath) : 0);
        }
        sinceYield++;
        if (sinceYield >= step) {
          sinceYield = 0;
          if (control.shouldCancel()) {
            return null;
          }
          await control.yieldFn();
          if (control.shouldCancel()) {
            return null;
          }
        }
      }
    } else {
      for (let id = 0; id < this.records.length; id++) {
        const rec: FileRecord | null = this.records[id];
        if (rec !== null && this.passesFilters(rec, request, ctx.timeBounds, ctx.sizeBounds)) {
          collector.offer(rec, ctx.relevance ? this.computeScore(rec, ctx.parsed, ctx.matchPath) : 0);
        }
        sinceYield++;
        if (sinceYield >= step) {
          sinceYield = 0;
          if (control.shouldCancel()) {
            return null;
          }
          await control.yieldFn();
          if (control.shouldCancel()) {
            return null;
          }
        }
      }
    }
    if (control.shouldCancel()) {
      return null;
    }
    return this.buildResult(ctx, collector, startedAt);
  }

  /** 构造一次检索的公共上下文（筛选边界、排序规则、Top-K 收集器、候选集） */
  private prepareSearch(request: SearchRequest, startedAt: number): SearchContext {
    const filters = request.filters;
    const parsed = request.parsed;
    const ctx: SearchContext = new SearchContext();
    ctx.parsed = parsed;
    ctx.relevance = filters.sortBy === SortBy.RELEVANCE;
    ctx.matchPath = filters.matchPath;
    ctx.timeBounds = timeBoundsForFilter(filters.time, request.nowMs);
    ctx.sizeBounds = sizeBoundsForFilter(filters.size);
    const limit: number = filters.limit > 0 ? filters.limit : SEARCH_LIMIT;
    ctx.texts = highlightTerms(parsed);
    ctx.hasTextQuery = ctx.texts.length > 0;
    ctx.candidates = this.pickCandidates(parsed, filters.matchPath);
    let effectiveSort: SortBy = filters.sortBy;
    if (effectiveSort === SortBy.RELEVANCE && !ctx.hasTextQuery) {
      effectiveSort = SortBy.MTIME;
    }
    const sort: SortBy = effectiveSort;
    const descending: boolean = filters.sortDesc;
    ctx.collector = new TopKCollector(limit, (a: RankedItem, b: RankedItem): number =>
      this.compareRanked(a, b, sort, descending));
    return ctx;
  }

  private buildResult(ctx: SearchContext, collector: TopKCollector, startedAt: number): SearchResult {
    const result: SearchResult = new SearchResult();
    const ranked: RankedItem[] = collector.items();
    const total: number = collector.total();
    result.total = total;
    result.totalIndexed = this.aliveCount;
    for (let i = 0; i < ranked.length; i++) {
      const rec: FileRecord = ranked[i].record;
      const ranges: HighlightRange[] = ctx.hasTextQuery ? buildHighlightRanges(rec.name, ctx.texts) : [];
      result.hits.push(new SearchHit(rec, ranked[i].score, ranges));
    }
    result.truncated = total > ranked.length;
    result.elapsedMs = Math.max(0, Date.now() - startedAt);
    return result;
  }

  /**
   * 候选集选择：仅在文件名模式、存在长度 >= 3 的正向文本词时使用倒排。
   * 每个词先对其全部三元组 posting 求交，再对多个词的交集求交；
   * 任一词的三元组不存在即必无结果，直接返回空候选；无可用词时返回 null（全量扫描）。
   */
  private pickCandidates(parsed: ParsedQuery, matchPath: boolean): number[] | null {
    if (matchPath) {
      return null;
    }
    const lists: number[][] = [];
    for (let i = 0; i < parsed.terms.length; i++) {
      const term: QueryTerm = parsed.terms[i];
      if (term.negated || term.text.length < 3) {
        continue;
      }
      if (term.type !== QueryTermType.PLAIN && term.type !== QueryTermType.NAME) {
        continue;
      }
      const posting: number[] = this.termPostings(term.text);
      if (posting.length === 0) {
        return [];
      }
      lists.push(posting);
    }
    if (lists.length === 0) {
      return null;
    }
    if (lists.length === 1) {
      return lists[0];
    }
    return intersectAll(lists);
  }

  /**
   * 读取某个三元组的 posting 并惰性剔除其中已删除（墓碑）的记录 id。
   * 不修改入参 id 顺序（posting 始终升序）；空结果返回空数组。
   */
  private livePosting(gram: string): number[] {
    const posting: number[] | undefined = this.trigrams.get(gram);
    if (posting === undefined) {
      return [];
    }
    let write: number = 0;
    for (let i = 0; i < posting.length; i++) {
      const id: number = posting[i];
      if (this.records[id] !== null) {
        posting[write] = id;
        write++;
      }
    }
    if (write < posting.length) {
      // 原地收缩：保证索引内部数组永远不含墓碑 id，也不会让旧引用出现重复 id
      posting.length = write;
    }
    return posting;
  }

  /**
   * 计算某个文本词（小写、长度 >= 3）的候选 id 列表：
   * 对该词去重后的所有三元组 posting 求交（结果升序）。任三元组无 posting 返回空。
   */
  private termPostings(lowerTerm: string): number[] {
    if (lowerTerm.length < 3) {
      return [];
    }
    const lists: number[][] = [];
    const seen: Set<string> = new Set();
    for (let i = 0; i <= lowerTerm.length - 3; i++) {
      const gram: string = lowerTerm.substring(i, i + 3);
      if (seen.has(gram)) {
        continue;
      }
      seen.add(gram);
      const posting: number[] = this.livePosting(gram);
      if (posting.length === 0) {
        return [];
      }
      lists.push(posting);
    }
    return intersectAll(lists);
  }

  private passesFilters(rec: FileRecord, request: SearchRequest, timeBounds: TimeBounds | null,
    sizeBounds: SizeBounds | null): boolean {
    const filters = request.filters;
    if (filters.rootId.length > 0 && rec.rootId !== filters.rootId) {
      return false;
    }
    if (filters.kind !== FileKind.ANY && rec.kind !== filters.kind) {
      return false;
    }
    if (timeBounds !== null) {
      if (rec.mtime < timeBounds.startMs) {
        return false;
      }
      if (timeBounds.endMs >= 0 && rec.mtime >= timeBounds.endMs) {
        return false;
      }
    }
    if (sizeBounds !== null) {
      if (rec.isDir) {
        return false;
      }
      if (rec.size < sizeBounds.minSize) {
        return false;
      }
      if (sizeBounds.maxSize >= 0 && rec.size > sizeBounds.maxSize) {
        return false;
      }
    }
    for (let i = 0; i < request.parsed.terms.length; i++) {
      if (!this.matchesTerm(rec, request.parsed.terms[i], filters.matchPath)) {
        return false;
      }
    }
    return true;
  }

  private matchesTerm(rec: FileRecord, term: QueryTerm, matchPath: boolean): boolean {
    // 否定普通词：只要文件名或完整路径命中就排除，便于用 -node_modules 之类的词排除整棵子树
    if (term.negated && term.type === QueryTermType.PLAIN) {
      return !(rec.lowerName.includes(term.text) || rec.lowerPath.includes(term.text));
    }
    const positive: boolean = this.matchesPositive(rec, term, matchPath);
    return term.negated ? !positive : positive;
  }

  private matchesPositive(rec: FileRecord, term: QueryTerm, matchPath: boolean): boolean {
    switch (term.type) {
      case QueryTermType.PLAIN:
        return matchPath ? rec.lowerPath.includes(term.text) : rec.lowerName.includes(term.text);
      case QueryTermType.NAME:
        return rec.lowerName.includes(term.text);
      case QueryTermType.PATH:
        return rec.lowerPath.includes(term.text);
      case QueryTermType.EXT:
        return !rec.isDir && term.values.indexOf(rec.ext) >= 0;
      case QueryTermType.KIND:
        return term.kinds.indexOf(rec.kind) >= 0;
      case QueryTermType.SIZE:
        if (rec.isDir) {
          return false;
        }
        if (term.minSize >= 0 && rec.size < term.minSize) {
          return false;
        }
        if (term.maxSize >= 0 && rec.size > term.maxSize) {
          return false;
        }
        return true;
      case QueryTermType.DATE:
        if (rec.mtime < term.startMs) {
          return false;
        }
        if (term.endMs >= 0 && rec.mtime >= term.endMs) {
          return false;
        }
        return true;
      default:
        return true;
    }
  }

  /**
   * 相关度：文件名完全匹配 > 词干（去扩展名）完全匹配 > 前缀 > 词边界 > 子串 > 仅路径命中。
   * 多个正向文本词得分累加；过滤类子句不计分。
   */
  private computeScore(rec: FileRecord, parsed: ParsedQuery, matchPath: boolean): number {
    let total: number = 0;
    for (let i = 0; i < parsed.terms.length; i++) {
      const term: QueryTerm = parsed.terms[i];
      if (term.negated || term.text.length === 0) {
        continue;
      }
      if (term.type === QueryTermType.NAME) {
        total += this.nameMatchScore(rec.lowerName, term.text);
      } else if (term.type === QueryTermType.PATH) {
        const nameScore: number = this.nameMatchScore(rec.lowerName, term.text);
        if (nameScore > 0) {
          total += nameScore;
        } else if (rec.lowerPath.includes(term.text)) {
          total += 24;
        }
      } else if (term.type === QueryTermType.PLAIN) {
        const nameScore: number = this.nameMatchScore(rec.lowerName, term.text);
        if (nameScore > 0) {
          total += nameScore;
        } else if (matchPath && rec.lowerPath.includes(term.text)) {
          total += 24;
        }
      }
    }
    return total;
  }

  private nameMatchScore(lowerName: string, lowerTerm: string): number {
    if (lowerName === lowerTerm) {
      return 300;
    }
    const dot: number = lowerName.lastIndexOf('.');
    if (dot > 0 && lowerName.substring(0, dot) === lowerTerm) {
      return 280;
    }
    if (lowerName.startsWith(lowerTerm)) {
      return 190;
    }
    let from: number = lowerName.indexOf(lowerTerm);
    if (from < 0) {
      return 0;
    }
    const separators: string = ' ._-([（【';
    while (from >= 0) {
      if (from === 0 || separators.includes(lowerName.charAt(from - 1))) {
        return 120;
      }
      from = lowerName.indexOf(lowerTerm, from + 1);
    }
    return 65;
  }

  private compareNames(a: FileRecord, b: FileRecord): number {
    if (a.lowerName < b.lowerName) {
      return -1;
    }
    if (a.lowerName > b.lowerName) {
      return 1;
    }
    if (a.lowerPath < b.lowerPath) {
      return -1;
    }
    if (a.lowerPath > b.lowerPath) {
      return 1;
    }
    return 0;
  }

  private compareRanked(a: RankedItem, b: RankedItem, sortBy: SortBy, descending: boolean): number {
    if (sortBy === SortBy.RELEVANCE) {
      if (a.score !== b.score) {
        return b.score - a.score;
      }
      if (a.record.mtime !== b.record.mtime) {
        return b.record.mtime - a.record.mtime;
      }
      return this.compareNames(a.record, b.record);
    }
    let diff: number = 0;
    if (sortBy === SortBy.NAME) {
      diff = this.compareNames(a.record, b.record);
    } else if (sortBy === SortBy.MTIME) {
      diff = a.record.mtime - b.record.mtime;
    } else if (sortBy === SortBy.SIZE) {
      diff = a.record.size - b.record.size;
    } else if (sortBy === SortBy.KIND) {
      diff = a.record.kind - b.record.kind;
    }
    if (diff !== 0) {
      return descending ? -diff : diff;
    }
    return this.compareNames(a.record, b.record);
  }
}
