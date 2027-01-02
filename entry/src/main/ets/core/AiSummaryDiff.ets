/**
 * AI 摘要：主索引差异 → 更新计划（设计方案 §6.1 / §6.2）
 * ------------------------------------------------------------------
 * 纯函数：把「主索引里属于文本类候选的文件集合」与「已生成的摘要条目」对比，
 * 产出需要生成（new / changed / model / retry）、需要删除（孤儿）与保持不变的三类结果。
 * 不改动主索引的任何数据，只读文件元信息。
 */
import { FileRecord, IndexRoot, RootStatus } from './Models';
import { AiQueueItem, AiQueueReason, AiSummaryDoc, AiSummaryStatus } from './AiSummaryModels';
import { classifyCandidate, CandidateClass } from './AiSummaryPolicy';
import { ExcludeMatcher } from './ExcludeRules';
import { fingerprintForFile, isStaleDoc } from './AiSummaryPolicy';

/** 候选文件（只含元信息，不含内容） */
export class DiffCandidate {
  path: string = '';
  rootId: string = '';
  size: number = 0;
  mtimeMs: number = 0;

  constructor(path: string = '', rootId: string = '', size: number = 0, mtimeMs: number = 0) {
    this.path = path;
    this.rootId = rootId;
    this.size = size;
    this.mtimeMs = mtimeMs;
  }
}

function queueNew(c: DiffCandidate, reason: AiQueueReason, nowMs: number, attempts: number): AiQueueItem {
  const item: AiQueueItem = new AiQueueItem(c.path, c.rootId, reason, nowMs, attempts);
  item.size = c.size;
  item.mtimeMs = c.mtimeMs;
  return item;
}

export class DiffOptions {
  modelKey: string = '';
  promptVersion: number = 0;
  policyVersion: number = 0;
  extractorVersion: number = 0;
  maxDocs: number = 0;
  nowMs: number = 0;
  /** 是否把上次失败且已达重试上限的条目跳过（默认跳过，等用户显式「重试失败项」） */
  skipExhaustedFailed: boolean = true;
}

export class DiffResult {
  /** 需要生成 / 重新生成的队列项（优先级已按原因计算） */
  toGenerate: AiQueueItem[] = [];
  /** 不再属于候选集合的已有条目路径（孤儿，应删除） */
  toRemove: string[] = [];
  /** 仅因模型 / 提示词 / 策略版本变化或显式 stale 需重生成的数量（已包含在 toGenerate 中） */
  staleCount: number = 0;
  unchanged: number = 0;
  /** 已达条数上限而未入队的新增文件数 */
  overLimit: number = 0;
  /** 不可生成（空 / 超大 / 非文本 / 被排除 / 隐藏）的候选数 */
  skipped: number = 0;
}

/**
 * 从主索引记录中筛出「文本类候选」：与 isTextExtension 白名单匹配、未排除、非隐藏 / 非符号链接。
 * 只读遍历，不做任何 IO。
 */
export function collectCandidates(records: FileRecord[], roots: IndexRoot[], excludes: string[]): DiffCandidate[] {
  const out: DiffCandidate[] = [];
  const matcher: ExcludeMatcher = new ExcludeMatcher(excludes);
  const rootById: Map<string, IndexRoot> = new Map<string, IndexRoot>();
  for (let i = 0; i < roots.length; i++) {
    rootById.set(roots[i].id, roots[i]);
  }
  for (let i = 0; i < records.length; i++) {
    const r: FileRecord = records[i];
    if (r.isDir) {
      continue;
    }
    const root: IndexRoot | undefined = rootById.get(r.rootId);
    const status: RootStatus = root === undefined ? RootStatus.READY : root.status;
    const cls: CandidateClass = classifyCandidate(r, status, matcher);
    if (cls !== CandidateClass.CANDIDATE) {
      continue;
    }
    out.push(new DiffCandidate(r.path, r.rootId, r.size, r.mtime));
  }
  return out;
}

/**
 * 对比已生成条目与候选集合，生成更新计划。
 * - 候选不在条目中：新增（受 maxDocs 限制）→ reason NEW；
 * - 条目存在且状态 OK：指纹不一致 → CHANGED；指纹一致但标记 stale / 版本过期 → MODEL；
 * - 条目状态 FAILED：未达重试上限 → RETRY（交由调用方按退避安排），否则跳过；
 * - 条目状态 EMPTY / TOO_LARGE / UNSUPPORTED：文件未变则跳过，文件变更则重新判定；
 * - 条目不在候选中：孤儿 → toRemove。
 */
export function planDiff(docs: AiSummaryDoc[], candidates: DiffCandidate[], opts: DiffOptions): DiffResult {
  const out: DiffResult = new DiffResult();
  const byPath: Map<string, AiSummaryDoc> = new Map<string, AiSummaryDoc>();
  for (let i = 0; i < docs.length; i++) {
    byPath.set(docs[i].path, docs[i]);
  }
  const candidatePaths: Set<string> = new Set<string>();
  let existingCount: number = docs.length;
  for (let i = 0; i < candidates.length; i++) {
    const c: DiffCandidate = candidates[i];
    candidatePaths.add(c.path);
    const doc: AiSummaryDoc | undefined = byPath.get(c.path);
    if (doc === undefined) {
      if (opts.maxDocs > 0 && existingCount >= opts.maxDocs) {
        out.overLimit += 1;
        continue;
      }
      out.toGenerate.push(queueNew(c, AiQueueReason.NEW, opts.nowMs, 0));
      existingCount += 1;
      continue;
    }
    const fp: string = fingerprintForFile(c.size, c.mtimeMs, opts.modelKey, opts.promptVersion,
      opts.policyVersion, opts.extractorVersion);
    if (doc.status === AiSummaryStatus.FAILED) {
      if (fp !== doc.fingerprint) {
        out.toGenerate.push(queueNew(c, AiQueueReason.CHANGED, opts.nowMs, 0));
      } else if (opts.skipExhaustedFailed && doc.attempts >= 3) {
        out.skipped += 1;
      } else {
        out.toGenerate.push(queueNew(c, AiQueueReason.RETRY, opts.nowMs, doc.attempts));
      }
      continue;
    }
    if (doc.status !== AiSummaryStatus.OK) {
      // EMPTY / TOO_LARGE / UNSUPPORTED / SKIPPED：文件内容未变不重试，变更后重新判定
      if (fp !== doc.fingerprint) {
        out.toGenerate.push(queueNew(c, AiQueueReason.CHANGED, opts.nowMs, 0));
      } else {
        out.skipped += 1;
      }
      continue;
    }
    if (fp !== doc.fingerprint) {
      out.toGenerate.push(queueNew(c, AiQueueReason.CHANGED, opts.nowMs, 0));
      continue;
    }
    if (doc.stale || isStaleDoc(doc, opts.modelKey, opts.promptVersion, opts.policyVersion, opts.extractorVersion)) {
      out.toGenerate.push(queueNew(c, AiQueueReason.MODEL, opts.nowMs, 0));
      out.staleCount += 1;
      continue;
    }
    out.unchanged += 1;
  }
  for (let i = 0; i < docs.length; i++) {
    if (!candidatePaths.has(docs[i].path)) {
      out.toRemove.push(docs[i].path);
    }
  }
  return out;
}
