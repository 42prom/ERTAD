import { createHash } from 'node:crypto';
import { Router, raw } from 'express';
import { z } from 'zod';
import { retryDeadlockedTransaction } from '../../db/client';
import { SecurityService } from '../../services/security';
import { computeLookupHmac } from '../../services/secretEncryption';
import { requireAdmin } from '../../middleware/auth';
import { requireAdminCsrf } from '../../middleware/adminAuthorization';
import type { AdminSessionIdentity } from '../../services/adminSession';
import { ReviewError } from '../governance/reviews';
import { publishRealtimeSignal } from './realtime';
import { createEvidenceStore, type EvidenceStore } from '../work/evidence';
import {
  MAX_MATERIAL_BYTES,
  MAX_VIDEO_BYTES,
  normalizeMediaImageWebp,
  richMediaFormat,
  sendRangeMediaResponse,
  validateVideoMedia,
} from '../work/attachmentNormalizer';
import { decisionCommand } from '../decisions/polls';
import { workCommand } from '../work/tasks';
import {
  rankFeedItems,
  type FeedCard,
  type FeedMode,
  type FeedScope,
} from './feedRanking';

const uuid = z.string().uuid();
const org = z.object({ organizationId: uuid });
const id = org.extend({ id: uuid });
const write = org.extend({ key: uuid });
const writeId = id.extend({ key: uuid });
const page = z.coerce.number().int().min(1).max(100).default(1);
const limitSchema = z.coerce.number().int().min(1).max(100).default(50);

const tagArray = z
  .array(z.string().trim().min(2).max(32))
  .max(2)
  .default([]);

const schemas = {
  units: org.strict(),
  actor_tags: org.strict(),
  list_posts: org
    .extend({
      page,
      limit: limitSchema,
      scope: z.enum(['all', 'my_unit', 'official', 'saved']).default('all'),
      tag: z.string().trim().min(1).max(32).optional(),
      unitId: uuid.optional(),
    })
    .strict(),
  post_detail: id.strict(),
  comments: id.extend({ page: z.coerce.number().int().min(1).max(200).default(1) }).strict(),
  reports: org.extend({ page: z.coerce.number().int().min(1).max(200).default(1) }).strict(),
  create_post: write
    .extend({
      unitId: uuid,
      audienceScope: z.enum(['unit_only', 'unit_and_descendants']).default('unit_only'),
      postKind: z.enum(['member', 'official', 'quote']).default('member'),
      body: z.string().trim().min(1).max(2000),
      tags: tagArray,
      quotedPostId: uuid.optional(),
      attachmentId: uuid.optional(),
      publicShareable: z.boolean().default(false),
    })
    .strict(),
  edit_post: writeId
    .extend({
      body: z.string().trim().min(1).max(2000),
      tags: z.array(z.string().trim().min(2).max(32)).max(2).optional(),
    })
    .strict(),
  delete_post: writeId.strict(),
  react: writeId
    .extend({
      emoji: z.enum(['heart', 'like', 'confirm', 'eyes', 'celebrate']),
    })
    .strict(),
  bookmark: writeId.strict(),
  ack: writeId.strict(),
  comment: writeId
    .extend({
      body: z.string().trim().min(1).max(1500),
      parentCommentId: uuid.optional(),
    })
    .strict(),
  delete_comment: writeId.extend({ commentId: uuid }).strict(),
  pin: writeId.extend({ pinned: z.boolean().default(true) }).strict(),
  promote: writeId
    .extend({
      decisionId: uuid.optional(),
      workId: uuid.optional(),
    })
    .strict()
    .refine((v) => Boolean(v.decisionId) !== Boolean(v.workId)),
  report: writeId
    .extend({
      commentId: uuid.optional(),
      category: z.enum(['spam', 'abuse', 'privacy', 'other']),
    })
    .strict(),
  resolve_report: write
    .extend({
      reportId: uuid,
      outcome: z.enum(['keep', 'remove']),
    })
    .strict(),
  impressions: org
    .extend({
      postIds: z.array(uuid).min(1).max(50),
    })
    .strict(),
};

export type FeedOperation = keyof typeof schemas;

const READ_ONLY_FEED_OPS = new Set<FeedOperation>([
  'units',
  'actor_tags',
  'list_posts',
  'post_detail',
  'comments',
  'reports',
]);

const REALTIME_MUTATIONS = new Set<FeedOperation>([
  'create_post',
  'edit_post',
  'delete_post',
  'react',
  'ack',
  'comment',
  'delete_comment',
  'pin',
  'promote',
  'resolve_report',
]);

const unifiedFeedQuerySchema = org
  .extend({
    mode: z.enum(['for_you', 'latest']).default('for_you'),
    scope: z.enum(['all', 'my_unit', 'official', 'action', 'saved']).default('all'),
    tag: z.string().trim().min(1).max(32).optional(),
    unitId: uuid.optional(),
    page: z.coerce.number().int().min(1).max(100).default(1),
    limit: z.coerce.number().int().min(1).max(25).default(20),
  })
  .strict();

function mapFeedDbError(error: unknown): never {
  const code = (error as { code?: string }).code;
  if (code === '42501') throw new ReviewError(403, 'ACCESS_DENIED');
  if (code === 'P0428') throw new ReviewError(428, 'ADMIN_STEP_UP_REQUIRED');
  if (code === 'P0409' || code === '23505') throw new ReviewError(409, 'FEED_CONFLICT');
  if (code === 'P0429') throw new ReviewError(429, 'FEED_RATE_LIMIT');
  if (['22023', '22P02', '23514', '23502'].includes(code ?? '')) {
    throw new ReviewError(400, 'INVALID_REQUEST');
  }
  throw error;
}

export async function feedCommand(
  session: Pick<AdminSessionIdentity, 'sessionId' | 'sessionTokenHash'>,
  op: FeedOperation,
  input: unknown
): Promise<any> {
  const parsed = schemas[op].safeParse(input);
  if (!parsed.success) throw new ReviewError(400, 'INVALID_REQUEST');
  const args = parsed.data;
  const isRead = READ_ONLY_FEED_OPS.has(op);
  const needsReceipt = !isRead && op !== 'impressions';
  const fingerprint = needsReceipt
    ? computeLookupHmac('feed-retry', 'ertad-feed-retry-v1\0' + op + '\0' + JSON.stringify(args))
    : null;
  const params = [
    session.sessionId,
    session.sessionTokenHash,
    op,
    args.organizationId,
    JSON.stringify(args),
    fingerprint,
  ];
  try {
    const out = await retryDeadlockedTransaction(async (client) => {
      await client.query('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
      const sql = 'SELECT ertad.feed_command($1,$2,$3,$4,$5,$6) AS result';
      const result = (await client.query(sql, params)).rows[0].result;
      if (isRead) {
        return result.data;
      }
      await SecurityService.logAuditEventInTransaction(client, 'FEED_COMMAND', result.audit);
      if (op === 'impressions') {
        return result.data;
      }
      return (await client.query(sql, params)).rows[0].result.data;
    });
    if (REALTIME_MUTATIONS.has(op)) {
      publishRealtimeSignal({
        topic: 'feed',
        organizationId: args.organizationId,
      });
    }
    return out;
  } catch (error) {
    mapFeedDbError(error);
  }
}

const attachmentUploadSchema = write.strict();
const attachmentDownloadSchema = org.extend({ attachmentId: uuid }).strict();
const digest = (bytes: Buffer) => createHash('sha256').update(bytes).digest('hex');
const feedObjectKey = (orgId: string, idValue: string) => `feed-files/${orgId}/${idValue}.bin`;

async function feedAttachmentDb(
  session: Pick<AdminSessionIdentity, 'sessionId' | 'sessionTokenHash'>,
  op: 'attachment_reserve' | 'attachment_ready' | 'attachment_download',
  args: Record<string, unknown>,
  onCommit?: (record: any) => Promise<Buffer | void>
) {
  const params = [
    session.sessionId,
    session.sessionTokenHash,
    op,
    args.organizationId,
    JSON.stringify(args),
    null,
  ];
  try {
    return await retryDeadlockedTransaction(async (client) => {
      await client.query('SET TRANSACTION ISOLATION LEVEL READ COMMITTED');
      const sql = 'SELECT ertad.feed_command($1,$2,$3,$4,$5,$6) AS result';
      const first = (await client.query(sql, params)).rows[0].result;
      if (op === 'attachment_download') {
        const bytes = onCommit ? await onCommit(first.data) : undefined;
        return { data: first.data, bytes };
      }
      await SecurityService.logAuditEventInTransaction(client, 'FEED_COMMAND', first.audit);
      const current = (await client.query(sql, params)).rows[0].result;
      const bytes = onCommit ? await onCommit(current.data) : undefined;
      return { data: current.data, bytes };
    });
  } catch (error) {
    mapFeedDbError(error);
  }
}

export async function feedAttachmentUpload(
  session: Pick<AdminSessionIdentity, 'sessionId' | 'sessionTokenHash'>,
  input: unknown,
  body: unknown,
  contentType: string,
  store: EvidenceStore
) {
  const parsed = attachmentUploadSchema.safeParse(input);
  if (!parsed.success) throw new ReviewError(400, 'INVALID_REQUEST');
  const scope = parsed.data;
  const format = richMediaFormat(body, contentType);
  if (format !== 'image' && format !== 'video') {
    throw new ReviewError(400, 'INVALID_MATERIAL_FILE');
  }
  const bytes = body as Buffer;
  const mediaType =
    format === 'video' ? validateVideoMedia(bytes, contentType) : 'image/webp';
  const reserveArgs = {
    ...scope,
    sourceDigest: digest(bytes),
    bytes: bytes.length,
    mediaType,
  };
  const reserved = (await feedAttachmentDb(session, 'attachment_reserve', reserveArgs)).data;
  if (reserved.state === 'ready') return { id: reserved.id, mediaType };
  let normalized: Buffer;
  let width: number | undefined;
  let height: number | undefined;
  if (format === 'image') {
    const out = await normalizeMediaImageWebp(bytes);
    normalized = out.bytes;
    width = out.width;
    height = out.height;
  } else {
    normalized = bytes;
  }
  await feedAttachmentDb(session, 'attachment_reserve', reserveArgs, async (current) => {
    if (current.state !== 'ready') {
      await store.put(feedObjectKey(scope.organizationId, current.id), normalized);
    }
  });
  return (
    await feedAttachmentDb(session, 'attachment_ready', {
      ...reserveArgs,
      attachmentId: reserved.id,
      digest: digest(normalized),
      bytes: normalized.length,
      ...(width !== undefined ? { width } : {}),
      ...(height !== undefined ? { height } : {}),
    })
  ).data;
}

export async function feedAttachmentDownload(
  session: Pick<AdminSessionIdentity, 'sessionId' | 'sessionTokenHash'>,
  input: unknown,
  store: EvidenceStore
) {
  const parsed = attachmentDownloadSchema.safeParse(input);
  if (!parsed.success) throw new ReviewError(400, 'INVALID_REQUEST');
  const args = parsed.data;
  const result = await feedAttachmentDb(session, 'attachment_download', args, async (record) => {
    const rawBytes = await store.get(feedObjectKey(args.organizationId, record.id));
    if (rawBytes.length !== record.bytes || digest(rawBytes) !== record.digest) {
      throw new Error('Feed attachment integrity check failed');
    }
    richMediaFormat(rawBytes, record.mediaType);
    return rawBytes;
  });
  return { bytes: result.bytes as Buffer, mediaType: result.data.mediaType as string };
}

function postRowToCard(post: Record<string, any>): FeedCard {
  const tags = Array.isArray(post.tags) ? post.tags.map(String) : [];
  const author = (post.author ?? {}) as Record<string, unknown>;
  return {
    id: String(post.id),
    kind: 'post',
    unitId: String(post.unitId ?? ''),
    unitName: String(post.unitName ?? ''),
    authorId: typeof author.memberId === 'string' ? author.memberId : undefined,
    createdAt: String(post.createdAt ?? new Date().toISOString()),
    isPinned: post.isPinned === true,
    isOfficial: post.isOfficial === true || post.postKind === 'official',
    tags,
    commentsCount: Number(post.commentsCount ?? 0),
    reactionsCount: Number(post.reactionsCount ?? 0),
    actionsCount: Number(post.acksCount ?? 0) + (post.quotedPost ? 1 : 0),
    viewsCount: Number(post.viewsCount ?? 0),
    seenAt: typeof post.seenAt === 'string' ? post.seenAt : null,
    latestCommentAt: typeof post.latestCommentAt === 'string' ? post.latestCommentAt : null,
    needsAction: false,
    deadlineAt: null,
    payload: post,
  };
}

function decisionRowToCard(poll: Record<string, any>): FeedCard {
  const canVote = poll.canVote === true && poll.voted !== true;
  const status = String(poll.status ?? 'open').toLowerCase();
  const closesAt = typeof poll.closesAt === 'string' ? poll.closesAt : null;
  return {
    id: `poll:${poll.id}`,
    kind: 'poll',
    unitId: String(poll.unitId ?? ''),
    unitName: String(poll.unitName ?? ''),
    createdAt: typeof poll.createdAt === 'string' ? poll.createdAt : (closesAt ?? new Date().toISOString()),
    isPinned: false,
    isOfficial: true,
    tags: constPollTags(),
    commentsCount: 0,
    reactionsCount: 0,
    actionsCount: Number(poll.participation ?? 0),
    viewsCount: Number(poll.electorate ?? 0),
    seenAt: poll.voted === true ? new Date().toISOString() : null,
    latestCommentAt: null,
    needsAction: canVote && status === 'open',
    deadlineAt: closesAt,
    payload: poll,
  };
}

function constPollTags(): string[] {
  return [];
}

function workRowToCard(task: Record<string, any>): FeedCard {
  const used = Number(task.used ?? 0);
  const capacity = Number(task.capacity ?? 1);
  const openSlots = task.status === 'open' && used < capacity;
  return {
    id: `task:${task.id}`,
    kind: 'task',
    unitId: String(task.unitId ?? ''),
    unitName: String(task.unitName ?? ''),
    createdAt:
      typeof task.createdAt === 'string'
        ? task.createdAt
        : (typeof task.deadline === 'string' ? task.deadline : new Date().toISOString()),
    isPinned: false,
    isOfficial: true,
    tags: [],
    commentsCount: 0,
    reactionsCount: 0,
    actionsCount: used,
    viewsCount: capacity,
    seenAt: null,
    latestCommentAt: null,
    needsAction: task.canParticipate === true && openSlots,
    deadlineAt: typeof task.deadline === 'string' ? task.deadline : null,
    payload: task,
  };
}

function eventRowToCard(ev: Record<string, any>): FeedCard {
  const hasRsvp = Boolean(ev.myRsvp);
  return {
    id: `event:${ev.id}`,
    kind: 'event',
    unitId: String(ev.unitId ?? ''),
    unitName: String(ev.unitName ?? ''),
    createdAt: typeof ev.startsAt === 'string' ? ev.startsAt : new Date().toISOString(),
    isPinned: false,
    isOfficial: true,
    tags: [],
    commentsCount: 0,
    reactionsCount: 0,
    actionsCount: Number(ev.goingCount ?? 0),
    viewsCount: Number(ev.capacityLimit ?? 0),
    seenAt: hasRsvp ? new Date().toISOString() : null,
    latestCommentAt: null,
    needsAction: ev.status === 'open' && !hasRsvp,
    deadlineAt: typeof ev.startsAt === 'string' ? ev.startsAt : null,
    payload: ev,
  };
}

async function ignoreForbidden<T>(fn: () => Promise<T>): Promise<T | null> {
  try {
    return await fn();
  } catch (err) {
    if (err instanceof ReviewError && err.statusCode === 403) {
      return null;
    }
    throw err;
  }
}

export async function getUnifiedFeed(
  session: Pick<AdminSessionIdentity, 'sessionId' | 'sessionTokenHash'>,
  rawQuery: unknown
) {
  const parsed = unifiedFeedQuerySchema.safeParse(rawQuery);
  if (!parsed.success) throw new ReviewError(400, 'INVALID_REQUEST');
  const { organizationId, mode, scope, tag, unitId, page: pageNum, limit } = parsed.data;

  const unitsRes = await feedCommand(session, 'units', { organizationId });
  const actorUnitIds = new Set<string>(
    Array.isArray(unitsRes?.items) ? unitsRes.items.map((u: { id: string }) => String(u.id)) : []
  );

  let actorTags = new Set<string>();
  if (mode === 'for_you') {
    const tagsRes = await feedCommand(session, 'actor_tags', { organizationId });
    if (Array.isArray(tagsRes?.tags)) {
      actorTags = new Set(tagsRes.tags.map((t: unknown) => String(t).toLowerCase()));
    }
  }

  const cards: FeedCard[] = [];

  if (scope !== 'action') {
    const postRes = await feedCommand(session, 'list_posts', {
      organizationId,
      scope: scope as Exclude<FeedScope, 'action'>,
      ...(tag ? { tag } : {}),
      ...(unitId ? { unitId } : {}),
      page: 1,
      limit: 60,
    });
    for (const post of postRes?.items ?? []) {
      cards.push(postRowToCard(post));
    }
  }

  // Merge active polls, work items, and events when relevant and no tag filter narrows to tagged posts.
  const includeActions = !tag && (scope === 'all' || scope === 'my_unit' || scope === 'action');
  if (includeActions) {
    const [pollsRes, workRes, eventsRes] = await Promise.all([
      ignoreForbidden(() =>
        decisionCommand(session, 'list', {
          organizationId,
          view: 'open',
          ...(unitId ? { unitId } : {}),
          page: 1,
        })
      ),
      ignoreForbidden(() =>
        workCommand(session, 'list', {
          organizationId,
          view: 'open',
          ...(unitId ? { unitId } : {}),
          page: 1,
        })
      ),
      ignoreForbidden(() =>
        workCommand(session, 'event_list', {
          organizationId,
          status: 'open',
          ...(unitId ? { unitId } : {}),
          page: 1,
        })
      ),
    ]);

    const keepForScope = (unit: string) => scope !== 'my_unit' || actorUnitIds.has(unit);

    for (const poll of pollsRes?.items ?? []) {
      const card = decisionRowToCard(poll);
      if (keepForScope(card.unitId)) cards.push(card);
    }
    for (const task of workRes?.items ?? []) {
      const card = workRowToCard(task);
      if (keepForScope(card.unitId)) cards.push(card);
    }
    for (const ev of eventsRes?.items ?? []) {
      const card = eventRowToCard(ev);
      if (keepForScope(card.unitId)) cards.push(card);
    }
  }

  const ranked = rankFeedItems(cards, {
    mode: mode as FeedMode,
    actorUnitIds,
    actorTags,
  });

  const total = ranked.items.length;
  const start = (pageNum - 1) * limit;
  const items = ranked.items.slice(start, start + limit);

  return {
    items,
    page: pageNum,
    limit,
    total,
    hasMore: start + items.length < total,
    caughtUpAfterId: ranked.caughtUpAfterId,
    mode,
    scope,
  };
}

export function createFeedRouter(
  storeFactory = () => createEvidenceStore(process.env, MAX_VIDEO_BYTES)
): Router {
  const router = Router();
  let store: EvidenceStore | undefined;
  const storage = () => (store ??= storeFactory());

  router.use(requireAdmin);

  router.get('/', async (req, res, next) => {
    try {
      res.json(await getUnifiedFeed(req.adminSession!, req.query));
    } catch (e) {
      next(e);
    }
  });

  router.get('/units', async (req, res, next) => {
    try {
      res.json(await feedCommand(req.adminSession!, 'units', req.query));
    } catch (e) {
      next(e);
    }
  });

  router.get('/reports', async (req, res, next) => {
    try {
      res.json(await feedCommand(req.adminSession!, 'reports', req.query));
    } catch (e) {
      next(e);
    }
  });

  router.get('/posts/:id', async (req, res, next) => {
    try {
      res.json(
        await feedCommand(req.adminSession!, 'post_detail', {
          organizationId: req.query.organizationId,
          id: req.params.id,
        })
      );
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts', requireAdminCsrf, async (req, res, next) => {
    try {
      res.status(201).json(await feedCommand(req.adminSession!, 'create_post', req.body));
    } catch (e) {
      next(e);
    }
  });

  router.patch('/posts/:id', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(
        await feedCommand(req.adminSession!, 'edit_post', {
          ...body,
          id: req.params.id,
        })
      );
    } catch (e) {
      next(e);
    }
  });

  router.delete('/posts/:id', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(
        await feedCommand(req.adminSession!, 'delete_post', {
          organizationId: body.organizationId ?? req.query.organizationId,
          key: body.key ?? req.query.key,
          id: req.params.id,
        })
      );
    } catch (e) {
      next(e);
    }
  });

  router.post(
    '/attachments',
    requireAdminCsrf,
    raw({
      type: [
        'image/png',
        'image/jpeg',
        'image/webp',
        'video/mp4',
        'video/webm',
        'video/quicktime',
      ],
      limit: MAX_VIDEO_BYTES,
      inflate: false,
    }),
    async (req, res, next) => {
      try {
        res
          .status(201)
          .json(
            await feedAttachmentUpload(
              req.adminSession!,
              req.query,
              req.body,
              req.get('content-type')?.split(';')[0] ?? '',
              storage()
            )
          );
      } catch (e) {
        next(e);
      }
    }
  );

  router.get('/attachments/:id', async (req, res, next) => {
    try {
      const file = await feedAttachmentDownload(
        req.adminSession!,
        {
          organizationId: req.query.organizationId,
          attachmentId: req.params.id,
        },
        storage()
      );
      sendRangeMediaResponse(req, res, file);
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts/:id/react', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(await feedCommand(req.adminSession!, 'react', { ...body, id: req.params.id }));
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts/:id/bookmark', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(await feedCommand(req.adminSession!, 'bookmark', { ...body, id: req.params.id }));
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts/:id/ack', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(await feedCommand(req.adminSession!, 'ack', { ...body, id: req.params.id }));
    } catch (e) {
      next(e);
    }
  });

  router.get('/posts/:id/comments', async (req, res, next) => {
    try {
      res.json(
        await feedCommand(req.adminSession!, 'comments', {
          organizationId: req.query.organizationId,
          id: req.params.id,
          ...(req.query.page !== undefined ? { page: req.query.page } : {}),
        })
      );
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts/:id/comments', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res
        .status(201)
        .json(await feedCommand(req.adminSession!, 'comment', { ...body, id: req.params.id }));
    } catch (e) {
      next(e);
    }
  });

  router.delete('/posts/:id/comments/:commentId', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(
        await feedCommand(req.adminSession!, 'delete_comment', {
          organizationId: body.organizationId ?? req.query.organizationId,
          key: body.key ?? req.query.key,
          id: req.params.id,
          commentId: req.params.commentId,
        })
      );
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts/:id/pin', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(await feedCommand(req.adminSession!, 'pin', { ...body, id: req.params.id }));
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts/:id/promote', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(await feedCommand(req.adminSession!, 'promote', { ...body, id: req.params.id }));
    } catch (e) {
      next(e);
    }
  });

  router.post('/posts/:id/report', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(await feedCommand(req.adminSession!, 'report', { ...body, id: req.params.id }));
    } catch (e) {
      next(e);
    }
  });

  router.post('/reports/:reportId/resolve', requireAdminCsrf, async (req, res, next) => {
    try {
      const body = req.body && typeof req.body === 'object' ? req.body : {};
      res.json(
        await feedCommand(req.adminSession!, 'resolve_report', {
          ...body,
          reportId: req.params.reportId,
        })
      );
    } catch (e) {
      next(e);
    }
  });

  router.post('/impressions', requireAdminCsrf, async (req, res, next) => {
    try {
      res.json(await feedCommand(req.adminSession!, 'impressions', req.body));
    } catch (e) {
      next(e);
    }
  });

  return router;
}
