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

class ScoredRecord {
  record: FileRecord;
  score: number;

  constructor(record: FileRecord, score: number) {
    this.record = record;
    this.score = score;
  }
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

  /** 全量替换某个根目录的全部记录（首次索引 / 重建索引） */
  replaceRoot(rootId: string, records: FileRecord[]): void {
    for (let id = 0; id < this.records.length; id++) {
      const rec: FileRecord | null = this.records[id];
      if (rec !== null && rec.rootId === rootId) {
        this.removeId(id);
      }
    }
    for (let i = 0; i < records.length; i++) {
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
    }
    this.maybeCompact();
  }

  /** 增量应用扫描结果：先删除，再 upsert */
  applyDelta(rootId: string, upserts: FileRecord[], removedPaths: string[], removedPrefixes: string[]): void {
    for (let i = 0; i < removedPrefixes.length; i++) {
      this.removeByPrefix(removedPrefixes[i]);
    }
    for (let i = 0; i < removedPaths.length; i++) {
      this.removePath(removedPaths[i]);
    }
    for (let i = 0; i < upserts.length; i++) {
      const rec: FileRecord = upserts[i];
      if (rec.rootId !== rootId) {
        continue;
      }
      const existing: number | undefined = this.pathToId.get(rec.path);
      if (existing !== undefined) {
        this.removeId(existing);
      }
      this.addRecordInternal(rec);
    }
    this.maybeCompact();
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

  private maybeCompact(): void {
    if (this.deadCount >= 2048 && this.deadCount * 10 >= this.aliveCount * 3) {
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

  // ------------------------------------------------------------------
  // 查询
  // ------------------------------------------------------------------

  search(request: SearchRequest): SearchResult {
    const startedAt: number = Date.now();
    const result: SearchResult = new SearchResult();
    const filters = request.filters;
    const parsed = request.parsed;
    const timeBounds: TimeBounds | null = timeBoundsForFilter(filters.time, request.nowMs);
    const sizeBounds: SizeBounds | null = sizeBoundsForFilter(filters.size);
    const limit: number = filters.limit > 0 ? filters.limit : 300;
    const texts: string[] = highlightTerms(parsed);
    const hasTextQuery: boolean = texts.length > 0;
    const candidates: number[] | null = this.pickCandidates(parsed, filters.matchPath);
    const scored: ScoredRecord[] = [];

    if (candidates !== null) {
      for (let i = 0; i < candidates.length; i++) {
        const rec: FileRecord | null = this.records[candidates[i]];
        if (rec === null) {
          continue;
        }
        if (this.passesFilters(rec, request, timeBounds, sizeBounds)) {
          const score: number = filters.sortBy === SortBy.RELEVANCE ?
            this.computeScore(rec, parsed, filters.matchPath) : 0;
          scored.push(new ScoredRecord(rec, score));
        }
      }
    } else {
      for (let id = 0; id < this.records.length; id++) {
        const rec: FileRecord | null = this.records[id];
        if (rec === null) {
          continue;
        }
        if (this.passesFilters(rec, request, timeBounds, sizeBounds)) {
          const score: number = filters.sortBy === SortBy.RELEVANCE ?
            this.computeScore(rec, parsed, filters.matchPath) : 0;
          scored.push(new ScoredRecord(rec, score));
        }
      }
    }

    let effectiveSort: SortBy = filters.sortBy;
    if (effectiveSort === SortBy.RELEVANCE && !hasTextQuery) {
      effectiveSort = SortBy.MTIME;
    }
    const descending: boolean = filters.sortDesc;
    scored.sort((a: ScoredRecord, b: ScoredRecord) => this.compareScored(a, b, effectiveSort, descending));

    result.total = scored.length;
    result.totalIndexed = this.aliveCount;
    const count: number = Math.min(limit, scored.length);
    for (let i = 0; i < count; i++) {
      const rec: FileRecord = scored[i].record;
      const ranges: HighlightRange[] = hasTextQuery ? buildHighlightRanges(rec.name, texts) : [];
      result.hits.push(new SearchHit(rec, scored[i].score, ranges));
    }
    result.truncated = scored.length > count;
    result.elapsedMs = Math.max(0, Date.now() - startedAt);
    return result;
  }

  /**
   * 候选集选择：仅在文件名模式、存在长度 >= 3 的正向文本词时使用倒排。
   * 取所有可用词中 posting 最短的一个；若任一词的三元组不存在，说明必无结果，直接返回空候选。
   */
  private pickCandidates(parsed: ParsedQuery, matchPath: boolean): number[] | null {
    if (matchPath) {
      return null;
    }
    let best: number[] | null = null;
    for (let i = 0; i < parsed.terms.length; i++) {
      const term: QueryTerm = parsed.terms[i];
      if (term.negated || term.text.length < 3) {
        continue;
      }
      if (term.type !== QueryTermType.PLAIN && term.type !== QueryTermType.NAME) {
        continue;
      }
      const posting: number[] | null = this.rarestPosting(term.text);
      if (posting === null) {
        continue;
      }
      if (posting.length === 0) {
        return [];
      }
      if (best === null || posting.length < best.length) {
        best = posting;
      }
    }
    return best;
  }

  private rarestPosting(lowerTerm: string): number[] | null {
    if (lowerTerm.length < 3) {
      return null;
    }
    let best: number[] | null = null;
    for (let i = 0; i <= lowerTerm.length - 3; i++) {
      const gram: string = lowerTerm.substring(i, i + 3);
      const posting: number[] | undefined = this.trigrams.get(gram);
      if (posting === undefined) {
        return [];
      }
      if (best === null || posting.length < best.length) {
        best = posting;
      }
    }
    return best;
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

  private compareScored(a: ScoredRecord, b: ScoredRecord, sortBy: SortBy, descending: boolean): number {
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
