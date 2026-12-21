-- Migration 0098: ERTAD Civic Stream (Civic Action Feed & Ranking Foundation, ADR-018)
-- Adds tenant- and unit-scoped feed posts, EXIF-normalized image attachments,
-- threaded comments, reactions, bookmarks, official acknowledgements, unique impressions,
-- moderation reports, idempotency receipts, and feed notification preferences.
-- Enforces least-privilege access exclusively via SECURITY DEFINER ertad.feed_command
-- with org-scoped locking (ertad.org_scoped_lock).

CREATE TABLE ertad.feed_posts (
  organization_id uuid NOT NULL REFERENCES ertad.organizations(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  unit_id uuid NOT NULL,
  scope_path uuid[] NOT NULL,
  author_id uuid NOT NULL REFERENCES ertad.member_users(id),
  audience_scope text NOT NULL DEFAULT 'unit_only'
    CHECK (audience_scope IN ('unit_only', 'unit_and_descendants')),
  post_kind text NOT NULL DEFAULT 'member'
    CHECK (post_kind IN ('member', 'official', 'quote')),
  body text NOT NULL
    CHECK ((removed AND body = '') OR (NOT removed AND length(btrim(body)) BETWEEN 1 AND 2000)),
  tags text[] NOT NULL DEFAULT '{}'::text[]
    CHECK (cardinality(tags) <= 2),
  quoted_post_id uuid,
  promoted_decision_id uuid,
  promoted_work_id uuid,
  is_pinned boolean NOT NULL DEFAULT false,
  public_shareable boolean NOT NULL DEFAULT false,
  edited_at timestamptz,
  removed boolean NOT NULL DEFAULT false,
  removed_by uuid REFERENCES ertad.member_users(id),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, id),
  FOREIGN KEY (organization_id, unit_id) REFERENCES ertad.units(organization_id, id),
  FOREIGN KEY (organization_id, quoted_post_id) REFERENCES ertad.feed_posts(organization_id, id),
  CHECK (post_kind <> 'quote' OR quoted_post_id IS NOT NULL),
  CHECK (quoted_post_id IS DISTINCT FROM id)
);

CREATE INDEX feed_posts_org_created_idx
  ON ertad.feed_posts (organization_id, created_at DESC, id)
  WHERE NOT removed;

CREATE INDEX feed_posts_org_unit_idx
  ON ertad.feed_posts (organization_id, unit_id, created_at DESC)
  WHERE NOT removed;

CREATE INDEX feed_posts_org_pinned_idx
  ON ertad.feed_posts (organization_id, unit_id, audience_scope)
  WHERE is_pinned AND NOT removed;

CREATE TABLE ertad.feed_attachments (
  organization_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  post_id uuid,
  uploader_id uuid NOT NULL REFERENCES ertad.member_users(id),
  request_key uuid NOT NULL,
  state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'ready', 'purged')),
  media_type text NOT NULL CHECK (media_type IN ('image/png')),
  source_digest text NOT NULL CHECK (source_digest ~ '^[0-9a-f]{64}$'),
  digest text NOT NULL CHECK (digest ~ '^[0-9a-f]{64}$'),
  bytes integer NOT NULL CHECK (bytes BETWEEN 1 AND 5242880),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz NOT NULL DEFAULT (clock_timestamp() + interval '90 days'),
  PRIMARY KEY (organization_id, id),
  UNIQUE (organization_id, uploader_id, request_key),
  FOREIGN KEY (organization_id, post_id) REFERENCES ertad.feed_posts(organization_id, id)
);

CREATE INDEX feed_attachments_post_idx
  ON ertad.feed_attachments (organization_id, post_id)
  WHERE state = 'ready';

CREATE TABLE ertad.feed_comments (
  organization_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL,
  author_id uuid NOT NULL REFERENCES ertad.member_users(id),
  parent_comment_id uuid,
  body text NOT NULL
    CHECK ((removed AND body = '') OR (NOT removed AND length(btrim(body)) BETWEEN 1 AND 1500)),
  removed boolean NOT NULL DEFAULT false,
  removed_by uuid REFERENCES ertad.member_users(id),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, id),
  FOREIGN KEY (organization_id, post_id) REFERENCES ertad.feed_posts(organization_id, id),
  FOREIGN KEY (organization_id, parent_comment_id) REFERENCES ertad.feed_comments(organization_id, id),
  CHECK (parent_comment_id IS DISTINCT FROM id)
);

CREATE INDEX feed_comments_post_idx
  ON ertad.feed_comments (organization_id, post_id, created_at ASC, id);

CREATE TABLE ertad.feed_reactions (
  organization_id uuid NOT NULL,
  post_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES ertad.member_users(id),
  emoji text NOT NULL CHECK (emoji IN ('heart', 'like', 'confirm', 'eyes', 'celebrate')),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, post_id, user_id, emoji),
  FOREIGN KEY (organization_id, post_id) REFERENCES ertad.feed_posts(organization_id, id)
);

CREATE TABLE ertad.feed_bookmarks (
  organization_id uuid NOT NULL,
  post_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES ertad.member_users(id),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, post_id, user_id),
  FOREIGN KEY (organization_id, post_id) REFERENCES ertad.feed_posts(organization_id, id)
);

CREATE INDEX feed_bookmarks_user_idx
  ON ertad.feed_bookmarks (organization_id, user_id, created_at DESC);

CREATE TABLE ertad.feed_acks (
  organization_id uuid NOT NULL,
  post_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES ertad.member_users(id),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, post_id, user_id),
  FOREIGN KEY (organization_id, post_id) REFERENCES ertad.feed_posts(organization_id, id)
);

CREATE TABLE ertad.feed_impressions (
  organization_id uuid NOT NULL,
  post_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES ertad.member_users(id),
  seen_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, post_id, user_id),
  FOREIGN KEY (organization_id, post_id) REFERENCES ertad.feed_posts(organization_id, id)
);

CREATE INDEX feed_impressions_user_idx
  ON ertad.feed_impressions (organization_id, user_id, seen_at DESC);

CREATE TABLE ertad.feed_reports (
  organization_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL,
  comment_id uuid,
  reporter_id uuid NOT NULL REFERENCES ertad.member_users(id),
  category text NOT NULL CHECK (category IN ('spam', 'abuse', 'privacy', 'other')),
  outcome text CHECK (outcome IN ('keep', 'remove')),
  reviewer_id uuid REFERENCES ertad.member_users(id),
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, id),
  FOREIGN KEY (organization_id, post_id) REFERENCES ertad.feed_posts(organization_id, id),
  FOREIGN KEY (organization_id, comment_id) REFERENCES ertad.feed_comments(organization_id, id)
);

CREATE UNIQUE INDEX feed_reports_unique_reporter_idx
  ON ertad.feed_reports (
    organization_id,
    post_id,
    COALESCE(comment_id, '00000000-0000-0000-0000-000000000000'::uuid),
    reporter_id
  );

CREATE INDEX feed_reports_open_idx
  ON ertad.feed_reports (organization_id, created_at ASC, id)
  WHERE outcome IS NULL;

CREATE TABLE ertad.feed_receipts (
  organization_id uuid NOT NULL REFERENCES ertad.organizations(id),
  actor_id uuid NOT NULL REFERENCES ertad.member_users(id),
  key uuid NOT NULL,
  fingerprint text NOT NULL CHECK (fingerprint ~ '^[a-f0-9]{64}$'),
  response jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (organization_id, actor_id, key)
);

-- Extend notification preferences & outbox kinds for anti-fatigue Civic Feed alerts.
ALTER TABLE ertad.member_notification_preferences
  ADD COLUMN IF NOT EXISTS feed_mode text NOT NULL DEFAULT 'important_only'
  CHECK (feed_mode IN ('important_only', 'all', 'off'));

DO $$
DECLARE
  v_conname text;
BEGIN
  FOR v_conname IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'ertad'
      AND t.relname = 'domain_notification_outbox'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) ILIKE '%kind%'
  LOOP
    EXECUTE format('ALTER TABLE ertad.domain_notification_outbox DROP CONSTRAINT %I', v_conname);
  END LOOP;

  ALTER TABLE ertad.domain_notification_outbox
    ADD CONSTRAINT domain_notification_outbox_kind_check
    CHECK (kind IN (
      'event_reminder_48h',
      'task_deadline_24h',
      'pending_approval_digest',
      'channel_mention',
      'feed_official_post',
      'feed_comment_reply',
      'feed_activity_digest'
    ));
END $$;

CREATE FUNCTION ertad.feed_actor_restricted(p_actor uuid, p_org uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1
    FROM ertad.channel_restrictions r
    WHERE r.organization_id = p_org
      AND r.subject_id = p_actor
      AND r.expires_at > pg_catalog.clock_timestamp()
      AND r.outcome IS DISTINCT FROM 'lift'
  );
$$;

CREATE FUNCTION ertad.feed_post_visible(p_actor uuid, p ertad.feed_posts) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT EXISTS (
    SELECT 1
    FROM ertad.organizations o
    JOIN ertad.memberships ms ON ms.organization_id = o.id AND ms.user_id = p_actor
    WHERE o.id = p.organization_id
      AND o.status = 'active'
      AND ertad.member_membership_state(ms) = 'active'
  )
  AND p.scope_path = ertad.unit_path(p.organization_id, p.unit_id)
  AND CASE
    WHEN p.audience_scope = 'unit_and_descendants' THEN
      EXISTS (
        SELECT 1
        FROM ertad.units du
        WHERE du.organization_id = p.organization_id
          AND du.status = 'active'
          AND (du.id = p.unit_id OR p.unit_id = ANY(ertad.unit_path(p.organization_id, du.id)))
          AND ertad.review_has_scope(p_actor, p.organization_id, du.id, 'channel.read')
      )
    ELSE
      EXISTS (
        SELECT 1
        FROM ertad.units u
        WHERE u.organization_id = p.organization_id
          AND u.id = p.unit_id
          AND u.status = 'active'
          AND ertad.review_has_scope(p_actor, p.organization_id, p.unit_id, 'channel.read')
      )
  END;
$$;

CREATE FUNCTION ertad.feed_post_view(p_actor uuid, p ertad.feed_posts) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT pg_catalog.jsonb_build_object(
    'id', p.id,
    'unitId', p.unit_id,
    'unitName', (
      SELECT u.name FROM ertad.units u
      WHERE u.organization_id = p.organization_id AND u.id = p.unit_id
    ),
    'audienceScope', p.audience_scope,
    'postKind', p.post_kind,
    'isOfficial', (p.post_kind = 'official'),
    'body', CASE WHEN p.removed THEN '' ELSE p.body END,
    'tags', COALESCE(p.tags, '{}'::text[]),
    'isPinned', p.is_pinned,
    'publicShareable', p.public_shareable,
    'editedAt', p.edited_at,
    'removed', p.removed,
    'createdAt', p.created_at,
    'mine', (p.author_id = p_actor),
    'author', ertad.direct_peer_summary(p.organization_id, p.author_id),
    'reactions', COALESCE((
      SELECT pg_catalog.jsonb_object_agg(rc.emoji, rc.cnt)
      FROM (
        SELECT fr.emoji, count(*)::int AS cnt
        FROM ertad.feed_reactions fr
        WHERE fr.organization_id = p.organization_id AND fr.post_id = p.id
        GROUP BY fr.emoji
      ) rc
    ), '{}'::jsonb),
    'myReactions', COALESCE((
      SELECT pg_catalog.jsonb_agg(fr.emoji ORDER BY fr.emoji)
      FROM ertad.feed_reactions fr
      WHERE fr.organization_id = p.organization_id AND fr.post_id = p.id AND fr.user_id = p_actor
    ), '[]'::jsonb),
    'reactionsCount', (
      SELECT count(*)::int FROM ertad.feed_reactions fr
      WHERE fr.organization_id = p.organization_id AND fr.post_id = p.id
    ),
    'commentsCount', (
      SELECT count(*)::int FROM ertad.feed_comments fc
      WHERE fc.organization_id = p.organization_id AND fc.post_id = p.id AND NOT fc.removed
    ),
    'latestCommentAt', (
      SELECT max(fc.created_at) FROM ertad.feed_comments fc
      WHERE fc.organization_id = p.organization_id AND fc.post_id = p.id AND NOT fc.removed
    ),
    'acksCount', (
      SELECT count(*)::int FROM ertad.feed_acks fa
      WHERE fa.organization_id = p.organization_id AND fa.post_id = p.id
    ),
    'myAck', EXISTS (
      SELECT 1 FROM ertad.feed_acks fa
      WHERE fa.organization_id = p.organization_id AND fa.post_id = p.id AND fa.user_id = p_actor
    ),
    'myBookmarked', EXISTS (
      SELECT 1 FROM ertad.feed_bookmarks fb
      WHERE fb.organization_id = p.organization_id AND fb.post_id = p.id AND fb.user_id = p_actor
    ),
    'viewsCount', (
      SELECT count(*)::int FROM ertad.feed_impressions fi
      WHERE fi.organization_id = p.organization_id AND fi.post_id = p.id
    ),
    'seenAt', (
      SELECT fi.seen_at FROM ertad.feed_impressions fi
      WHERE fi.organization_id = p.organization_id AND fi.post_id = p.id AND fi.user_id = p_actor
    ),
    'attachmentIds', COALESCE((
      SELECT pg_catalog.jsonb_agg(fa.id ORDER BY fa.created_at, fa.id)
      FROM ertad.feed_attachments fa
      WHERE fa.organization_id = p.organization_id AND fa.post_id = p.id AND fa.state = 'ready'
    ), '[]'::jsonb),
    'quotedPost', CASE
      WHEN p.quoted_post_id IS NULL THEN NULL
      ELSE (
        SELECT CASE
          WHEN qp.removed OR NOT ertad.feed_post_visible(p_actor, qp) THEN NULL
          ELSE pg_catalog.jsonb_build_object(
            'id', qp.id,
            'unitId', qp.unit_id,
            'unitName', (
              SELECT qu.name FROM ertad.units qu
              WHERE qu.organization_id = qp.organization_id AND qu.id = qp.unit_id
            ),
            'audienceScope', qp.audience_scope,
            'postKind', qp.post_kind,
            'body', qp.body,
            'tags', COALESCE(qp.tags, '{}'::text[]),
            'createdAt', qp.created_at,
            'author', ertad.direct_peer_summary(qp.organization_id, qp.author_id)
          )
        END
        FROM ertad.feed_posts qp
        WHERE qp.organization_id = p.organization_id AND qp.id = p.quoted_post_id
      )
    END,
    'promotedDecisionId', p.promoted_decision_id,
    'promotedWorkId', p.promoted_work_id,
    'canManage', ertad.review_has_scope(p_actor, p.organization_id, p.unit_id, 'channel.manage'),
    'canModerate', ertad.review_has_scope(p_actor, p.organization_id, p.unit_id, 'channel.moderate'),
    'canEdit', (
      NOT p.removed
      AND p.author_id = p_actor
      AND pg_catalog.clock_timestamp() <= p.created_at + interval '15 minutes'
    )
  );
$$;

CREATE FUNCTION ertad.feed_command(
  sid uuid,
  token text,
  op text,
  org uuid,
  input jsonb,
  fingerprint text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_actor uuid;
  v_writing boolean;
  v_receipt ertad.feed_receipts;
  v_post ertad.feed_posts;
  v_quoted ertad.feed_posts;
  v_comment ertad.feed_comments;
  v_parent_comment ertad.feed_comments;
  v_report ertad.feed_reports;
  v_att ertad.feed_attachments;
  v_unit_id uuid;
  v_scope text;
  v_kind text;
  v_body text;
  v_tags text[];
  v_raw_tag text;
  v_clean_tags text[];
  v_quoted_id uuid;
  v_att_id uuid;
  v_public_shareable boolean;
  v_new_id uuid;
  v_page integer;
  v_limit integer;
  v_scope_filter text;
  v_tag_filter text;
  v_result jsonb;
  v_changed boolean := true;
  v_post_id_item text;
  v_pid uuid;
  v_target_author uuid;
  v_emoji text;
  v_reacted boolean;
  v_bookmarked boolean;
  v_pinned boolean;
  v_dec_id uuid;
  v_work_id uuid;
BEGIN
  IF op IS NULL OR op NOT IN (
    'units', 'list_posts', 'post_detail', 'comments', 'reports', 'actor_tags',
    'create_post', 'edit_post', 'delete_post',
    'react', 'bookmark', 'ack',
    'comment', 'delete_comment',
    'pin', 'promote',
    'report', 'resolve_report',
    'impressions',
    'attachment_reserve', 'attachment_ready', 'attachment_download'
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid feed operation';
  END IF;

  v_writing := op IN (
    'create_post', 'edit_post', 'delete_post',
    'react', 'bookmark', 'ack',
    'comment', 'delete_comment',
    'pin', 'promote',
    'report', 'resolve_report',
    'impressions',
    'attachment_reserve', 'attachment_ready'
  );

  v_actor := ertad.review_identity(sid, token, op IN ('pin', 'resolve_report'));

  IF org IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Organization required';
  END IF;

  IF v_writing THEN
    PERFORM 1 FROM ertad.organizations WHERE id = org AND status = 'active' FOR UPDATE;
  ELSE
    PERFORM 1 FROM ertad.organizations WHERE id = org AND status = 'active' FOR SHARE;
  END IF;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Organization unavailable';
  END IF;

  IF v_writing THEN
    PERFORM ertad.org_scoped_lock(org, 'feed');
  END IF;
  PERFORM ertad.review_identity(sid, token, op IN ('pin', 'resolve_report'));

  IF NOT EXISTS (
    SELECT 1
    FROM ertad.units u
    WHERE u.organization_id = org
      AND u.status = 'active'
      AND ertad.review_has_scope(v_actor, org, u.id, 'channel.read')
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Feed unavailable';
  END IF;

  IF v_writing AND op NOT IN ('impressions', 'attachment_reserve', 'attachment_ready') THEN
    IF fingerprint IS NULL OR fingerprint !~ '^[a-f0-9]{64}$' OR NULLIF(input->>'key', '') IS NULL THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Request identity required';
    END IF;
    SELECT * INTO v_receipt
    FROM ertad.feed_receipts
    WHERE organization_id = org AND actor_id = v_actor AND key = (input->>'key')::uuid;
    IF FOUND THEN
      IF v_receipt.fingerprint <> fingerprint THEN
        RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Retry conflict';
      END IF;
      RETURN pg_catalog.jsonb_build_object(
        'data', v_receipt.response,
        'audit', pg_catalog.jsonb_build_object(
          'actorId', v_actor,
          'organizationId', org,
          'operation', op,
          'changed', false
        )
      );
    END IF;
  END IF;

  IF op = 'units' THEN
    SELECT pg_catalog.jsonb_build_object(
      'items', COALESCE((
        SELECT pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', u.id,
            'name', u.name,
            'canPostUnit', ertad.review_has_scope(v_actor, org, u.id, 'channel.post') AND NOT ertad.feed_actor_restricted(v_actor, org),
            'canPostDescendants', ertad.review_has_scope(v_actor, org, u.id, 'channel.manage') AND NOT ertad.feed_actor_restricted(v_actor, org),
            'canModerate', ertad.review_has_scope(v_actor, org, u.id, 'channel.moderate')
          ) ORDER BY u.name, u.id
        )
        FROM ertad.units u
        WHERE u.organization_id = org
          AND u.status = 'active'
          AND ertad.review_has_scope(v_actor, org, u.id, 'channel.read')
      ), '[]'::jsonb),
      'restricted', ertad.feed_actor_restricted(v_actor, org)
    ) INTO v_result;

  ELSIF op = 'actor_tags' THEN
    SELECT pg_catalog.jsonb_build_object(
      'tags', COALESCE((
        SELECT pg_catalog.jsonb_agg(t.tag ORDER BY t.weight DESC, t.tag ASC)
        FROM (
          SELECT x.tag, count(*)::int AS weight
          FROM (
            SELECT unnest(fp.tags) AS tag
            FROM ertad.feed_reactions fr
            JOIN ertad.feed_posts fp ON fp.organization_id = fr.organization_id AND fp.id = fr.post_id
            WHERE fr.organization_id = org AND fr.user_id = v_actor AND NOT fp.removed
            UNION ALL
            SELECT unnest(fp.tags) AS tag
            FROM ertad.feed_comments fc
            JOIN ertad.feed_posts fp ON fp.organization_id = fc.organization_id AND fp.id = fc.post_id
            WHERE fc.organization_id = org AND fc.author_id = v_actor AND NOT fc.removed AND NOT fp.removed
          ) x
          GROUP BY x.tag
          ORDER BY weight DESC, x.tag ASC
          LIMIT 10
        ) t
      ), '[]'::jsonb)
    ) INTO v_result;

  ELSIF op = 'list_posts' THEN
    v_page := COALESCE((input->>'page')::integer, 1);
    v_limit := COALESCE((input->>'limit')::integer, 50);
    v_scope_filter := COALESCE(input->>'scope', 'all');
    v_tag_filter := NULLIF(pg_catalog.lower(pg_catalog.btrim(COALESCE(input->>'tag', ''))), '');
    v_unit_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'unitId', '')), '')::uuid;

    IF v_page NOT BETWEEN 1 AND 100 OR v_limit NOT BETWEEN 1 AND 100
      OR v_scope_filter NOT IN ('all', 'my_unit', 'official', 'saved') THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid feed pagination or scope';
    END IF;

    WITH visible AS MATERIALIZED (
      SELECT p.*
      FROM ertad.feed_posts p
      WHERE p.organization_id = org
        AND NOT p.removed
        AND ertad.feed_post_visible(v_actor, p)
        AND (v_unit_id IS NULL OR p.unit_id = v_unit_id)
        AND (v_tag_filter IS NULL OR v_tag_filter = ANY(p.tags))
        AND CASE v_scope_filter
          WHEN 'my_unit' THEN ertad.review_has_scope(v_actor, org, p.unit_id, 'channel.read')
          WHEN 'official' THEN p.post_kind = 'official' OR p.audience_scope = 'unit_and_descendants'
          WHEN 'saved' THEN EXISTS (
            SELECT 1 FROM ertad.feed_bookmarks fb
            WHERE fb.organization_id = org AND fb.post_id = p.id AND fb.user_id = v_actor
          )
          ELSE true
        END
    ),
    paged AS (
      SELECT *
      FROM visible
      ORDER BY is_pinned DESC, created_at DESC, id DESC
      LIMIT v_limit OFFSET (v_page - 1) * v_limit
    )
    SELECT pg_catalog.jsonb_build_object(
      'items', COALESCE((
        SELECT pg_catalog.jsonb_agg(
          ertad.feed_post_view(v_actor, pg)
          ORDER BY pg.is_pinned DESC, pg.created_at DESC, pg.id DESC
        )
        FROM paged pg
      ), '[]'::jsonb),
      'total', (SELECT count(*)::int FROM visible),
      'page', v_page,
      'limit', v_limit
    ) INTO v_result;

  ELSIF op = 'post_detail' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    v_result := ertad.feed_post_view(v_actor, v_post);

  ELSIF op = 'comments' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    v_page := COALESCE((input->>'page')::integer, 1);
    IF v_page NOT BETWEEN 1 AND 200 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid page';
    END IF;
    WITH visible AS MATERIALIZED (
      SELECT c.*
      FROM ertad.feed_comments c
      WHERE c.organization_id = org AND c.post_id = v_post.id AND NOT c.removed
    ),
    paged AS (
      SELECT * FROM visible ORDER BY created_at ASC, id ASC LIMIT 50 OFFSET (v_page - 1) * 50
    )
    SELECT pg_catalog.jsonb_build_object(
      'items', COALESCE((
        SELECT pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', c.id,
            'postId', c.post_id,
            'parentCommentId', c.parent_comment_id,
            'body', c.body,
            'mine', (c.author_id = v_actor),
            'canDelete', (c.author_id = v_actor OR ertad.review_has_scope(v_actor, org, v_post.unit_id, 'channel.moderate')),
            'author', ertad.direct_peer_summary(org, c.author_id),
            'createdAt', c.created_at
          ) ORDER BY c.created_at ASC, c.id ASC
        )
        FROM paged c
      ), '[]'::jsonb),
      'total', (SELECT count(*)::int FROM visible),
      'page', v_page
    ) INTO v_result;

  ELSIF op = 'reports' THEN
    v_page := COALESCE((input->>'page')::integer, 1);
    IF v_page NOT BETWEEN 1 AND 200 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid page';
    END IF;
    WITH visible AS MATERIALIZED (
      SELECT
        r.id,
        r.post_id,
        r.comment_id,
        r.category,
        r.created_at,
        fp.unit_id,
        fp.body AS post_body,
        fc.body AS comment_body
      FROM ertad.feed_reports r
      JOIN ertad.feed_posts fp ON fp.organization_id = r.organization_id AND fp.id = r.post_id
      LEFT JOIN ertad.feed_comments fc ON fc.organization_id = r.organization_id AND fc.id = r.comment_id
      WHERE r.organization_id = org
        AND r.outcome IS NULL
        AND r.reporter_id <> v_actor
        AND COALESCE(fc.author_id, fp.author_id) <> v_actor
        AND ertad.review_has_scope(v_actor, org, fp.unit_id, 'channel.moderate')
    ),
    paged AS (
      SELECT * FROM visible ORDER BY created_at ASC, id ASC LIMIT 25 OFFSET (v_page - 1) * 25
    )
    SELECT pg_catalog.jsonb_build_object(
      'items', COALESCE((
        SELECT pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'id', p.id,
            'postId', p.post_id,
            'commentId', p.comment_id,
            'unitId', p.unit_id,
            'category', p.category,
            'excerpt', pg_catalog.left(COALESCE(p.comment_body, p.post_body), 240),
            'createdAt', p.created_at
          ) ORDER BY p.created_at ASC, p.id ASC
        )
        FROM paged p
      ), '[]'::jsonb),
      'total', (SELECT count(*)::int FROM visible),
      'page', v_page
    ) INTO v_result;

  ELSIF op = 'attachment_download' THEN
    SELECT * INTO v_att
    FROM ertad.feed_attachments
    WHERE organization_id = org AND id = (input->>'attachmentId')::uuid AND state = 'ready';
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attachment unavailable';
    END IF;
    IF v_att.post_id IS NULL THEN
      IF v_att.uploader_id <> v_actor THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attachment unavailable';
      END IF;
    ELSE
      SELECT * INTO v_post
      FROM ertad.feed_posts
      WHERE organization_id = org AND id = v_att.post_id;
      IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attachment unavailable';
      END IF;
    END IF;
    v_result := pg_catalog.jsonb_build_object(
      'id', v_att.id,
      'mediaType', v_att.media_type,
      'digest', v_att.digest,
      'bytes', v_att.bytes
    );

  ELSIF op = 'attachment_reserve' THEN
    IF ertad.feed_actor_restricted(v_actor, org) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Feed posting restricted';
    END IF;
    SELECT * INTO v_att
    FROM ertad.feed_attachments
    WHERE organization_id = org
      AND uploader_id = v_actor
      AND request_key = (input->>'key')::uuid;
    IF FOUND THEN
      IF v_att.source_digest <> (input->>'sourceDigest') OR v_att.media_type <> (input->>'mediaType') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Retry conflict';
      END IF;
      v_changed := false;
    ELSE
      INSERT INTO ertad.feed_attachments (
        organization_id, uploader_id, request_key, state, media_type, source_digest, digest, bytes
      ) VALUES (
        org,
        v_actor,
        (input->>'key')::uuid,
        'pending',
        input->>'mediaType',
        input->>'sourceDigest',
        input->>'sourceDigest',
        (input->>'bytes')::integer
      ) RETURNING * INTO v_att;
    END IF;
    v_result := pg_catalog.jsonb_build_object('id', v_att.id, 'state', v_att.state);

  ELSIF op = 'attachment_ready' THEN
    SELECT * INTO v_att
    FROM ertad.feed_attachments
    WHERE organization_id = org AND id = (input->>'attachmentId')::uuid AND uploader_id = v_actor
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attachment unavailable';
    END IF;
    IF v_att.state = 'ready' THEN
      IF v_att.digest <> (input->>'digest') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Retry conflict';
      END IF;
      v_changed := false;
    ELSE
      UPDATE ertad.feed_attachments
      SET state = 'ready', digest = input->>'digest', bytes = (input->>'bytes')::integer
      WHERE organization_id = org AND id = v_att.id
      RETURNING * INTO v_att;
    END IF;
    v_result := pg_catalog.jsonb_build_object('id', v_att.id, 'mediaType', v_att.media_type, 'state', v_att.state);

  ELSIF op = 'create_post' THEN
    IF ertad.feed_actor_restricted(v_actor, org) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Feed posting restricted';
    END IF;

    v_unit_id := (input->>'unitId')::uuid;
    v_scope := COALESCE(input->>'audienceScope', 'unit_only');
    v_kind := COALESCE(input->>'postKind', 'member');
    v_body := pg_catalog.btrim(COALESCE(input->>'body', ''));
    v_public_shareable := COALESCE((input->>'publicShareable')::boolean, false);
    v_quoted_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'quotedPostId', '')), '')::uuid;
    v_att_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'attachmentId', '')), '')::uuid;

    IF v_scope NOT IN ('unit_only', 'unit_and_descendants')
      OR v_kind NOT IN ('member', 'official', 'quote')
      OR length(v_body) NOT BETWEEN 1 AND 2000 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid feed post payload';
    END IF;

    IF v_quoted_id IS NOT NULL AND v_kind = 'member' THEN
      v_kind := 'quote';
    END IF;
    IF v_kind = 'quote' AND v_quoted_id IS NULL THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Quoted post id required';
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM ertad.units u
      WHERE u.organization_id = org AND u.id = v_unit_id AND u.status = 'active'
    ) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Unit unavailable';
    END IF;

    IF v_scope = 'unit_and_descendants' OR v_kind = 'official' OR v_public_shareable THEN
      IF NOT ertad.review_has_scope(v_actor, org, v_unit_id, 'channel.manage')
        OR NOT ertad.review_has_scope(v_actor, org, v_unit_id, 'channel.read') THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Official feed broadcast unavailable';
      END IF;
    ELSE
      IF NOT ertad.review_has_scope(v_actor, org, v_unit_id, 'channel.post')
        OR NOT ertad.review_has_scope(v_actor, org, v_unit_id, 'channel.read') THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Feed posting unavailable in unit';
      END IF;
    END IF;

    IF (
      SELECT count(*)
      FROM ertad.feed_posts fp
      WHERE fp.organization_id = org
        AND fp.author_id = v_actor
        AND fp.created_at > pg_catalog.clock_timestamp() - interval '1 hour'
    ) >= 10 THEN
      RAISE EXCEPTION USING ERRCODE = 'P0429', MESSAGE = 'Feed post rate limit exceeded';
    END IF;

    -- Parse & sanitize up to 2 tags
    v_clean_tags := '{}'::text[];
    IF jsonb_typeof(input->'tags') = 'array' THEN
      IF pg_catalog.jsonb_array_length(input->'tags') > 2 THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Maximum 2 tags allowed';
      END IF;
      FOR v_raw_tag IN SELECT pg_catalog.jsonb_array_elements_text(input->'tags')
      LOOP
        v_raw_tag := pg_catalog.lower(pg_catalog.btrim(regexp_replace(COALESCE(v_raw_tag, ''), '^#+', '')));
        IF length(v_raw_tag) NOT BETWEEN 2 AND 32 THEN
          RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid tag length';
        END IF;
        IF NOT (v_raw_tag = ANY(v_clean_tags)) THEN
          v_clean_tags := array_append(v_clean_tags, v_raw_tag);
        END IF;
      END LOOP;
    END IF;

    -- Scope-safe Quote Guard: never widen a unit_only post across units or descendants.
    IF v_quoted_id IS NOT NULL THEN
      SELECT * INTO v_quoted
      FROM ertad.feed_posts
      WHERE organization_id = org AND id = v_quoted_id;
      IF NOT FOUND OR v_quoted.removed OR NOT ertad.feed_post_visible(v_actor, v_quoted) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Quoted post unavailable';
      END IF;
      IF v_quoted.audience_scope = 'unit_only'
        AND (v_scope <> 'unit_only' OR v_unit_id <> v_quoted.unit_id) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Scope-safe sharing violation';
      END IF;
    END IF;

    INSERT INTO ertad.feed_posts (
      organization_id, unit_id, scope_path, author_id, audience_scope,
      post_kind, body, tags, quoted_post_id, public_shareable
    ) VALUES (
      org, v_unit_id, ertad.unit_path(org, v_unit_id), v_actor, v_scope,
      v_kind, v_body, v_clean_tags, v_quoted_id, v_public_shareable
    ) RETURNING * INTO v_post;

    IF v_att_id IS NOT NULL THEN
      UPDATE ertad.feed_attachments
      SET post_id = v_post.id
      WHERE organization_id = org
        AND id = v_att_id
        AND uploader_id = v_actor
        AND state = 'ready'
        AND post_id IS NULL;
      IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Attachment unavailable';
      END IF;
    END IF;

    v_result := ertad.feed_post_view(v_actor, v_post);

  ELSIF op = 'edit_post' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid
    FOR UPDATE;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) OR v_post.author_id <> v_actor THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post edit unavailable';
    END IF;
    IF pg_catalog.clock_timestamp() > v_post.created_at + interval '15 minutes' THEN
      RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = '15-minute edit window expired';
    END IF;
    v_body := pg_catalog.btrim(COALESCE(input->>'body', ''));
    IF length(v_body) NOT BETWEEN 1 AND 2000 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid post body';
    END IF;

    v_clean_tags := v_post.tags;
    IF input ? 'tags' AND jsonb_typeof(input->'tags') = 'array' THEN
      IF pg_catalog.jsonb_array_length(input->'tags') > 2 THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Maximum 2 tags allowed';
      END IF;
      v_clean_tags := '{}'::text[];
      FOR v_raw_tag IN SELECT pg_catalog.jsonb_array_elements_text(input->'tags')
      LOOP
        v_raw_tag := pg_catalog.lower(pg_catalog.btrim(regexp_replace(COALESCE(v_raw_tag, ''), '^#+', '')));
        IF length(v_raw_tag) NOT BETWEEN 2 AND 32 THEN
          RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid tag length';
        END IF;
        IF NOT (v_raw_tag = ANY(v_clean_tags)) THEN
          v_clean_tags := array_append(v_clean_tags, v_raw_tag);
        END IF;
      END LOOP;
    END IF;

    UPDATE ertad.feed_posts
    SET body = v_body, tags = v_clean_tags, edited_at = pg_catalog.clock_timestamp()
    WHERE organization_id = org AND id = v_post.id
    RETURNING * INTO v_post;
    v_result := ertad.feed_post_view(v_actor, v_post);

  ELSIF op = 'delete_post' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid
    FOR UPDATE;
    IF NOT FOUND OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    IF v_post.author_id <> v_actor AND NOT ertad.review_has_scope(v_actor, org, v_post.unit_id, 'channel.moderate') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post deletion forbidden';
    END IF;
    IF NOT v_post.removed THEN
      UPDATE ertad.feed_posts
      SET removed = true, body = '', is_pinned = false, removed_by = v_actor
      WHERE organization_id = org AND id = v_post.id;
    END IF;
    v_result := pg_catalog.jsonb_build_object('id', v_post.id, 'removed', true);

  ELSIF op = 'react' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    v_emoji := input->>'emoji';
    IF v_emoji NOT IN ('heart', 'like', 'confirm', 'eyes', 'celebrate') THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid emoji';
    END IF;
    DELETE FROM ertad.feed_reactions
    WHERE organization_id = org AND post_id = v_post.id AND user_id = v_actor AND emoji = v_emoji;
    IF FOUND THEN
      v_reacted := false;
    ELSE
      INSERT INTO ertad.feed_reactions (organization_id, post_id, user_id, emoji)
      VALUES (org, v_post.id, v_actor, v_emoji);
      v_reacted := true;
    END IF;
    v_result := pg_catalog.jsonb_build_object(
      'id', v_post.id,
      'emoji', v_emoji,
      'active', v_reacted,
      'post', ertad.feed_post_view(v_actor, v_post)
    );

  ELSIF op = 'bookmark' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    DELETE FROM ertad.feed_bookmarks
    WHERE organization_id = org AND post_id = v_post.id AND user_id = v_actor;
    IF FOUND THEN
      v_bookmarked := false;
    ELSE
      INSERT INTO ertad.feed_bookmarks (organization_id, post_id, user_id)
      VALUES (org, v_post.id, v_actor);
      v_bookmarked := true;
    END IF;
    v_result := pg_catalog.jsonb_build_object('id', v_post.id, 'bookmarked', v_bookmarked);

  ELSIF op = 'ack' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    INSERT INTO ertad.feed_acks (organization_id, post_id, user_id)
    VALUES (org, v_post.id, v_actor)
    ON CONFLICT DO NOTHING;
    v_result := pg_catalog.jsonb_build_object(
      'id', v_post.id,
      'myAck', true,
      'acksCount', (SELECT count(*)::int FROM ertad.feed_acks WHERE organization_id = org AND post_id = v_post.id)
    );

  ELSIF op = 'comment' THEN
    IF ertad.feed_actor_restricted(v_actor, org) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Feed commenting restricted';
    END IF;
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    IF (
      SELECT count(*)
      FROM ertad.feed_comments fc
      WHERE fc.organization_id = org
        AND fc.author_id = v_actor
        AND fc.created_at > pg_catalog.clock_timestamp() - interval '1 minute'
    ) >= 30 THEN
      RAISE EXCEPTION USING ERRCODE = 'P0429', MESSAGE = 'Comment rate limit exceeded';
    END IF;
    v_body := pg_catalog.btrim(COALESCE(input->>'body', ''));
    IF length(v_body) NOT BETWEEN 1 AND 1500 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid comment body';
    END IF;
    v_new_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'parentCommentId', '')), '')::uuid;
    IF v_new_id IS NOT NULL THEN
      SELECT * INTO v_parent_comment
      FROM ertad.feed_comments
      WHERE organization_id = org AND id = v_new_id AND post_id = v_post.id AND NOT removed;
      IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Parent comment unavailable';
      END IF;
    END IF;
    INSERT INTO ertad.feed_comments (
      organization_id, post_id, author_id, parent_comment_id, body
    ) VALUES (
      org, v_post.id, v_actor, v_new_id, v_body
    ) RETURNING * INTO v_comment;
    v_result := pg_catalog.jsonb_build_object(
      'id', v_comment.id,
      'postId', v_comment.post_id,
      'parentCommentId', v_comment.parent_comment_id,
      'body', v_comment.body,
      'mine', true,
      'canDelete', true,
      'author', ertad.direct_peer_summary(org, v_actor),
      'createdAt', v_comment.created_at
    );

  ELSIF op = 'delete_comment' THEN
    SELECT * INTO v_comment
    FROM ertad.feed_comments
    WHERE organization_id = org AND post_id = (input->>'id')::uuid AND id = (input->>'commentId')::uuid
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Comment unavailable';
    END IF;
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = v_comment.post_id;
    IF NOT FOUND OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Comment unavailable';
    END IF;
    IF v_comment.author_id <> v_actor AND NOT ertad.review_has_scope(v_actor, org, v_post.unit_id, 'channel.moderate') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Comment deletion forbidden';
    END IF;
    IF NOT v_comment.removed THEN
      UPDATE ertad.feed_comments
      SET removed = true, body = '', removed_by = v_actor
      WHERE organization_id = org AND id = v_comment.id;
    END IF;
    v_result := pg_catalog.jsonb_build_object('id', v_comment.id, 'removed', true);

  ELSIF op = 'pin' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid
    FOR UPDATE;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    IF NOT ertad.review_has_scope(v_actor, org, v_post.unit_id, 'channel.manage') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Pin requires unit management scope';
    END IF;
    v_pinned := COALESCE((input->>'pinned')::boolean, true);
    IF v_pinned THEN
      UPDATE ertad.feed_posts
      SET is_pinned = false
      WHERE organization_id = org
        AND unit_id = v_post.unit_id
        AND audience_scope = v_post.audience_scope
        AND is_pinned
        AND id <> v_post.id;
    END IF;
    UPDATE ertad.feed_posts
    SET is_pinned = v_pinned
    WHERE organization_id = org AND id = v_post.id
    RETURNING * INTO v_post;
    v_result := ertad.feed_post_view(v_actor, v_post);

  ELSIF op = 'promote' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid
    FOR UPDATE;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    IF NOT ertad.review_has_scope(v_actor, org, v_post.unit_id, 'channel.manage') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Promote requires unit management scope';
    END IF;
    v_dec_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'decisionId', '')), '')::uuid;
    v_work_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'workId', '')), '')::uuid;
    IF (v_dec_id IS NULL AND v_work_id IS NULL) OR (v_dec_id IS NOT NULL AND v_work_id IS NOT NULL) THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Exactly one target decisionId or workId required';
    END IF;
    IF v_dec_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM ertad.decisions d WHERE d.organization_id = org AND d.id = v_dec_id
    ) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Decision not found';
    END IF;
    IF v_work_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM ertad.work_items w WHERE w.organization_id = org AND w.id = v_work_id
    ) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Work item not found';
    END IF;
    UPDATE ertad.feed_posts
    SET
      promoted_decision_id = COALESCE(v_dec_id, promoted_decision_id),
      promoted_work_id = COALESCE(v_work_id, promoted_work_id)
    WHERE organization_id = org AND id = v_post.id
    RETURNING * INTO v_post;
    v_result := ertad.feed_post_view(v_actor, v_post);

  ELSIF op = 'report' THEN
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_post.removed OR NOT ertad.feed_post_visible(v_actor, v_post) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Post unavailable';
    END IF;
    v_new_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'commentId', '')), '')::uuid;
    IF v_new_id IS NOT NULL THEN
      SELECT * INTO v_comment
      FROM ertad.feed_comments
      WHERE organization_id = org AND id = v_new_id AND post_id = v_post.id AND NOT removed;
      IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Comment unavailable';
      END IF;
      v_target_author := v_comment.author_id;
    ELSE
      v_target_author := v_post.author_id;
    END IF;
    IF v_target_author = v_actor THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Cannot report own content';
    END IF;
    INSERT INTO ertad.feed_reports (
      organization_id, post_id, comment_id, reporter_id, category
    ) VALUES (
      org, v_post.id, v_new_id, v_actor, input->>'category'
    )
    ON CONFLICT (
      organization_id,
      post_id,
      COALESCE(comment_id, '00000000-0000-0000-0000-000000000000'::uuid),
      reporter_id
    ) DO NOTHING;
    v_result := pg_catalog.jsonb_build_object('id', v_post.id, 'reported', true);

  ELSIF op = 'resolve_report' THEN
    SELECT * INTO v_report
    FROM ertad.feed_reports
    WHERE organization_id = org AND id = (input->>'reportId')::uuid
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Report unavailable';
    END IF;
    SELECT * INTO v_post
    FROM ertad.feed_posts
    WHERE organization_id = org AND id = v_report.post_id
    FOR UPDATE;
    IF NOT FOUND OR NOT ertad.review_has_scope(v_actor, org, v_post.unit_id, 'channel.moderate') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Moderation forbidden';
    END IF;
    IF v_report.comment_id IS NOT NULL THEN
      SELECT * INTO v_comment
      FROM ertad.feed_comments
      WHERE organization_id = org AND id = v_report.comment_id
      FOR UPDATE;
      v_target_author := v_comment.author_id;
    ELSE
      v_target_author := v_post.author_id;
    END IF;
    IF v_report.reporter_id = v_actor OR v_target_author = v_actor THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Independent moderator required';
    END IF;
    IF v_report.outcome IS NOT NULL THEN
      RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Report already resolved';
    END IF;
    IF input->>'outcome' NOT IN ('keep', 'remove') THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid outcome';
    END IF;
    IF input->>'outcome' = 'remove' THEN
      IF v_report.comment_id IS NOT NULL THEN
        UPDATE ertad.feed_comments
        SET removed = true, body = '', removed_by = v_actor
        WHERE organization_id = org AND id = v_report.comment_id AND NOT removed;
      ELSE
        UPDATE ertad.feed_posts
        SET removed = true, body = '', is_pinned = false, removed_by = v_actor
        WHERE organization_id = org AND id = v_report.post_id AND NOT removed;
      END IF;
    END IF;
    UPDATE ertad.feed_reports
    SET outcome = input->>'outcome', reviewer_id = v_actor, reviewed_at = pg_catalog.clock_timestamp()
    WHERE organization_id = org AND id = v_report.id;
    v_result := pg_catalog.jsonb_build_object('reportId', v_report.id, 'outcome', input->>'outcome');

  ELSIF op = 'impressions' THEN
    IF jsonb_typeof(input->'postIds') <> 'array' OR pg_catalog.jsonb_array_length(input->'postIds') > 50 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid postIds batch';
    END IF;
    FOR v_post_id_item IN SELECT pg_catalog.jsonb_array_elements_text(input->'postIds')
    LOOP
      v_pid := v_post_id_item::uuid;
      SELECT * INTO v_post FROM ertad.feed_posts WHERE organization_id = org AND id = v_pid;
      IF FOUND AND NOT v_post.removed AND ertad.feed_post_visible(v_actor, v_post) THEN
        INSERT INTO ertad.feed_impressions (organization_id, post_id, user_id, seen_at)
        VALUES (org, v_pid, v_actor, pg_catalog.clock_timestamp())
        ON CONFLICT (organization_id, post_id, user_id) DO NOTHING;
      END IF;
    END LOOP;
    v_result := pg_catalog.jsonb_build_object('recorded', true);
  END IF;

  IF v_writing AND op NOT IN ('impressions', 'attachment_reserve', 'attachment_ready') THEN
    INSERT INTO ertad.feed_receipts (organization_id, actor_id, key, fingerprint, response)
    VALUES (org, v_actor, (input->>'key')::uuid, fingerprint, v_result);
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'data', v_result,
    'audit', pg_catalog.jsonb_build_object(
      'actorId', v_actor,
      'organizationId', org,
      'operation', op,
      'postId', COALESCE(v_post.id, v_new_id),
      'changed', v_changed
    )
  );
END;
$$;

REVOKE ALL ON
  ertad.feed_posts,
  ertad.feed_attachments,
  ertad.feed_comments,
  ertad.feed_reactions,
  ertad.feed_bookmarks,
  ertad.feed_acks,
  ertad.feed_impressions,
  ertad.feed_reports,
  ertad.feed_receipts
FROM PUBLIC, ertad_app;

REVOKE ALL ON FUNCTION
  ertad.feed_actor_restricted(uuid, uuid),
  ertad.feed_post_visible(uuid, ertad.feed_posts),
  ertad.feed_post_view(uuid, ertad.feed_posts),
  ertad.feed_command(uuid, text, text, uuid, jsonb, text)
FROM PUBLIC, ertad_app;

GRANT EXECUTE ON FUNCTION ertad.feed_command(uuid, text, text, uuid, jsonb, text) TO ertad_app;
