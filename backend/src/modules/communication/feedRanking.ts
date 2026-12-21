export type FeedCardKind = 'post' | 'poll' | 'task' | 'event';
export type FeedMode = 'for_you' | 'latest';
export type FeedScope = 'all' | 'my_unit' | 'official' | 'action' | 'saved';

export interface FeedCard {
  id: string;
  kind: FeedCardKind;
  unitId: string;
  unitName: string;
  authorId?: string;
  createdAt: string;
  isPinned: boolean;
  isOfficial: boolean;
  tags: string[];
  commentsCount: number;
  reactionsCount: number;
  actionsCount: number;
  viewsCount: number;
  seenAt: string | null;
  latestCommentAt: string | null;
  needsAction: boolean;
  deadlineAt: string | null;
  payload: Record<string, unknown>;
}

export interface RankFeedContext {
  mode: FeedMode;
  actorUnitIds: ReadonlySet<string>;
  actorTags: ReadonlySet<string>;
  nowMs?: number;
}

export interface RankedFeedResult {
  items: Array<FeedCard & { score: number }>;
  caughtUpAfterId: string | null;
}

const MAX_PINNED_SLOTS = 2;
const MAX_CONSECUTIVE_AUTHOR = 2;
const CAUGHT_UP_WINDOW_MS = 48 * 60 * 60 * 1000;

export function computeFeedScore(item: FeedCard, ctx: Omit<RankFeedContext, 'mode'>): number {
  const nowMs = ctx.nowMs ?? Date.now();
  const createdMs = Date.parse(item.createdAt);
  const ageHours = Number.isFinite(createdMs) ? Math.max(0, (nowMs - createdMs) / 3_600_000) : 0;

  const baseEngagement =
    1 +
    4 * Math.max(0, item.commentsCount) +
    2 * Math.max(0, item.reactionsCount) +
    3 * Math.max(0, item.actionsCount) +
    0.2 * Math.max(0, item.viewsCount);

  const wAuthority = item.isOfficial ? 1.35 : 1.0;
  const wLocal = ctx.actorUnitIds.has(item.unitId) ? 1.25 : 1.0;

  let wUrgency = 1.0;
  if (item.needsAction) {
    const deadlineMs = item.deadlineAt ? Date.parse(item.deadlineAt) : NaN;
    const hoursUntilDeadline = Number.isFinite(deadlineMs) ? (deadlineMs - nowMs) / 3_600_000 : null;
    wUrgency = hoursUntilDeadline !== null && hoursUntilDeadline <= 24 ? 2.0 : 1.5;
  }

  let wSeen = 1.0;
  if (item.seenAt) {
    const seenMs = Date.parse(item.seenAt);
    const latestCommentMs = item.latestCommentAt ? Date.parse(item.latestCommentAt) : NaN;
    const hasNewDiscussion =
      Number.isFinite(latestCommentMs) && Number.isFinite(seenMs) && latestCommentMs > seenMs;
    if (!hasNewDiscussion) {
      wSeen = 0.35;
    }
  }

  let tagOverlap = 0;
  for (const tag of item.tags) {
    if (ctx.actorTags.has(tag.toLowerCase())) tagOverlap++;
  }
  const wAffinity = 1.0 + Math.min(0.3, tagOverlap * 0.15);

  const raw =
    (baseEngagement * wAuthority * wLocal * wUrgency * wAffinity * wSeen) /
    Math.pow(ageHours + 2, 1.5);
  return Math.round(raw * 10_000) / 10_000;
}

function applyAuthorDiversity<T extends FeedCard>(sorted: T[]): T[] {
  const remaining = [...sorted];
  const output: T[] = [];

  while (remaining.length > 0) {
    const tail = output.slice(-MAX_CONSECUTIVE_AUTHOR);
    const lastAuthor =
      tail.length === MAX_CONSECUTIVE_AUTHOR &&
      tail[0].authorId &&
      tail.every((item) => item.authorId === tail[0].authorId)
        ? tail[0].authorId
        : null;

    let pickIdx = 0;
    if (lastAuthor) {
      const altIdx = remaining.findIndex((item) => item.authorId !== lastAuthor);
      if (altIdx !== -1) pickIdx = altIdx;
    }
    output.push(remaining.splice(pickIdx, 1)[0]);
  }
  return output;
}

export function rankFeedItems(items: FeedCard[], ctx: RankFeedContext): RankedFeedResult {
  const nowMs = ctx.nowMs ?? Date.now();
  const scored = items.map((item) => ({
    ...item,
    score: computeFeedScore(item, {
      actorUnitIds: ctx.actorUnitIds,
      actorTags: ctx.actorTags,
      nowMs,
    }),
  }));

  const byCreatedDesc = (a: (typeof scored)[number], b: (typeof scored)[number]) =>
    Date.parse(b.createdAt) - Date.parse(a.createdAt) || a.id.localeCompare(b.id);

  const pinnedAll = scored.filter((item) => item.isPinned).sort(byCreatedDesc);
  const pinned = pinnedAll.slice(0, MAX_PINNED_SLOTS);
  const pinnedOverflow = pinnedAll.slice(MAX_PINNED_SLOTS);
  const regular = [...scored.filter((item) => !item.isPinned), ...pinnedOverflow];

  let orderedRegular: typeof scored;
  if (ctx.mode === 'latest') {
    orderedRegular = regular.sort(byCreatedDesc);
  } else {
    regular.sort((a, b) => b.score - a.score || byCreatedDesc(a, b));
    orderedRegular = applyAuthorDiversity(regular);
  }

  const ordered = [...pinned, ...orderedRegular];

  // Caught-Up divider sits right after the last fresh (<48h) unseen item
  // when older or previously seen items follow it.
  let lastFreshUnseenIdx = -1;
  for (let i = 0; i < ordered.length; i++) {
    const item = ordered[i];
    const createdMs = Date.parse(item.createdAt);
    const isFresh = Number.isFinite(createdMs) && nowMs - createdMs <= CAUGHT_UP_WINDOW_MS;
    if (isFresh && !item.seenAt) {
      lastFreshUnseenIdx = i;
    }
  }
  const caughtUpAfterId =
    lastFreshUnseenIdx >= 0 && lastFreshUnseenIdx < ordered.length - 1
      ? ordered[lastFreshUnseenIdx].id
      : null;

  return { items: ordered, caughtUpAfterId };
}
