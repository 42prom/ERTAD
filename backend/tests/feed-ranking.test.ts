import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { computeFeedScore, rankFeedItems, type FeedCard } from '../src/modules/communication/feedRanking';

function makeCard(overrides: Partial<FeedCard> = {}): FeedCard {
  const nowIso = '2026-12-15T12:00:00.000Z';
  return {
    id: overrides.id ?? 'post-1',
    kind: overrides.kind ?? 'post',
    unitId: overrides.unitId ?? 'unit-a',
    unitName: overrides.unitName ?? 'Group A',
    authorId: overrides.authorId ?? 'author-1',
    createdAt: overrides.createdAt ?? nowIso,
    isPinned: overrides.isPinned ?? false,
    isOfficial: overrides.isOfficial ?? false,
    tags: overrides.tags ?? [],
    commentsCount: overrides.commentsCount ?? 0,
    reactionsCount: overrides.reactionsCount ?? 0,
    actionsCount: overrides.actionsCount ?? 0,
    viewsCount: overrides.viewsCount ?? 0,
    seenAt: overrides.seenAt ?? null,
    latestCommentAt: overrides.latestCommentAt ?? null,
    needsAction: overrides.needsAction ?? false,
    deadlineAt: overrides.deadlineAt ?? null,
    payload: overrides.payload ?? {},
  };
}

describe('Civic Feed Ranking Engine (ADR-018)', () => {
  const nowMs = Date.parse('2026-12-15T12:00:00.000Z');
  const baseCtx = {
    actorUnitIds: new Set(['unit-a']),
    actorTags: new Set(['transport']),
    nowMs,
  };

  it('scores comments higher than reactions, applies local/authority/affinity boosts and time decay', () => {
    const plain = makeCard({ id: 'plain', unitId: 'unit-other', reactionsCount: 2 });
    const highComments = makeCard({
      id: 'comments',
      unitId: 'unit-a',
      isOfficial: true,
      tags: ['transport'],
      commentsCount: 3,
      reactionsCount: 2,
    });
    const stale = makeCard({
      id: 'stale',
      unitId: 'unit-a',
      commentsCount: 3,
      reactionsCount: 2,
      createdAt: '2026-12-12T12:00:00.000Z',
    });

    const plainScore = computeFeedScore(plain, baseCtx);
    const highScore = computeFeedScore(highComments, baseCtx);
    const staleScore = computeFeedScore(stale, baseCtx);

    expect(highScore).toBeGreaterThan(plainScore * 3);
    expect(highScore).toBeGreaterThan(staleScore * 10);
  });

  it('boosts urgent uncompleted polls/tasks and clears boost once acted upon', () => {
    const unvotedNearDeadline = makeCard({
      id: 'poll-urgent',
      kind: 'poll',
      unitId: 'unit-a',
      needsAction: true,
      deadlineAt: '2026-12-15T18:00:00.000Z',
    });
    const votedPoll = makeCard({
      ...unvotedNearDeadline,
      needsAction: false,
      seenAt: '2026-12-15T11:30:00.000Z',
    });

    expect(computeFeedScore(unvotedNearDeadline, baseCtx)).toBeGreaterThan(
      computeFeedScore(votedPoll, baseCtx) * 4
    );
  });

  it('demotes seen items unless a newer comment arrived after seenAt', () => {
    const unseen = makeCard({ id: 'u1', reactionsCount: 4 });
    const seenNoNew = makeCard({
      id: 'u2',
      reactionsCount: 4,
      seenAt: '2026-12-15T11:00:00.000Z',
      latestCommentAt: '2026-12-15T10:30:00.000Z',
    });
    const seenWithNewComment = makeCard({
      id: 'u3',
      reactionsCount: 4,
      seenAt: '2026-12-15T11:00:00.000Z',
      latestCommentAt: '2026-12-15T11:30:00.000Z',
    });

    expect(computeFeedScore(unseen, baseCtx)).toBeGreaterThan(computeFeedScore(seenNoNew, baseCtx) * 2);
    expect(computeFeedScore(seenWithNewComment, baseCtx)).toBeCloseTo(
      computeFeedScore(unseen, baseCtx),
      4
    );
  });

  it('caps pinned cards at 2, limits consecutive same-author posts to 2, and marks caughtUpAfterId', () => {
    const items: FeedCard[] = [
      makeCard({ id: 'pin-1', isPinned: true, createdAt: '2026-12-15T11:00:00.000Z' }),
      makeCard({ id: 'pin-2', isPinned: true, createdAt: '2026-12-15T10:00:00.000Z' }),
      makeCard({ id: 'pin-3', isPinned: true, createdAt: '2026-12-15T09:00:00.000Z' }),
      makeCard({ id: 'a1', authorId: 'spammer', reactionsCount: 20, createdAt: '2026-12-15T11:50:00.000Z' }),
      makeCard({ id: 'a2', authorId: 'spammer', reactionsCount: 18, createdAt: '2026-12-15T11:45:00.000Z' }),
      makeCard({ id: 'a3', authorId: 'spammer', reactionsCount: 16, createdAt: '2026-12-15T11:40:00.000Z' }),
      makeCard({ id: 'other', authorId: 'neighbor', reactionsCount: 1, createdAt: '2026-12-15T11:30:00.000Z' }),
      makeCard({
        id: 'old-seen',
        authorId: 'neighbor-2',
        createdAt: '2026-12-11T10:00:00.000Z',
        seenAt: '2026-12-12T10:00:00.000Z',
      }),
    ];

    const ranked = rankFeedItems(items, { mode: 'for_you', ...baseCtx });
    const ids = ranked.items.map((x) => x.id);

    // Top 2 are pin-1 & pin-2 (newest pinned); pin-3 drops into regular pool
    expect(ids.slice(0, 2)).toEqual(['pin-1', 'pin-2']);

    // Regular items never show 3 consecutive posts by 'spammer' when 'other' exists
    const regularIds = ids.slice(2);
    expect(regularIds.indexOf('other')).toBeLessThan(regularIds.indexOf('a3'));

    // Caught-up divider appears right before old/seen archive items
    expect(ranked.caughtUpAfterId).toBeTruthy();
    expect(ranked.caughtUpAfterId).not.toBe('old-seen');

    // Latest mode preserves strict chronological order for regular items
    const latest = rankFeedItems(items, { mode: 'latest', ...baseCtx });
    expect(latest.items.slice(0, 2).map((x) => x.id)).toEqual(['pin-1', 'pin-2']);
    expect(latest.items[2].id).toBe('a1');
  });

  it('defines quiet hours & anti-fatigue feed notification sync in Migration 0099', () => {
    const sqlPath = resolve(__dirname, '..', 'db', 'foundation', '0099_civic_feed_notifications.sql');
    const sql = readFileSync(sqlPath, 'utf8');
    expect(sql).toContain('ertad.next_allowed_notification_time');
    expect(sql).toContain("'feed_official_post'");
    expect(sql).toContain("'feed_comment_reply'");
    expect(sql).toContain("'feed_activity_digest'");
    expect(sql).toContain('o.scheduled_for <= clock_timestamp()');
  });
});
