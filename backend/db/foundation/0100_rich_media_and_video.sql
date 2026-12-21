-- Rich media attachments: WebP photo optimization, dimensions, and short video support
-- across Civic Feed and Group Channels while preserving strict privacy and integrity bounds.

ALTER TABLE ertad.feed_attachments
  ADD COLUMN IF NOT EXISTS width integer CHECK (width IS NULL OR width BETWEEN 1 AND 8192),
  ADD COLUMN IF NOT EXISTS height integer CHECK (height IS NULL OR height BETWEEN 1 AND 8192),
  ADD COLUMN IF NOT EXISTS duration_ms integer CHECK (duration_ms IS NULL OR duration_ms BETWEEN 0 AND 600000);

ALTER TABLE ertad.channel_attachments
  ADD COLUMN IF NOT EXISTS width integer CHECK (width IS NULL OR width BETWEEN 1 AND 8192),
  ADD COLUMN IF NOT EXISTS height integer CHECK (height IS NULL OR height BETWEEN 1 AND 8192),
  ADD COLUMN IF NOT EXISTS duration_ms integer CHECK (duration_ms IS NULL OR duration_ms BETWEEN 0 AND 600000);

DO $$
DECLARE
  v_conname text;
BEGIN
  -- Replace CHECK constraints on feed_attachments
  FOR v_conname IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'ertad'
      AND t.relname = 'feed_attachments'
      AND c.contype = 'c'
      AND (
        pg_get_constraintdef(c.oid) ILIKE '%media_type%'
        OR pg_get_constraintdef(c.oid) ILIKE '%bytes%'
      )
  LOOP
    EXECUTE format('ALTER TABLE ertad.feed_attachments DROP CONSTRAINT %I', v_conname);
  END LOOP;

  ALTER TABLE ertad.feed_attachments
    ADD CONSTRAINT feed_attachments_media_type_check
      CHECK (media_type IN ('image/png', 'image/webp', 'image/jpeg', 'video/mp4', 'video/webm')),
    ADD CONSTRAINT feed_attachments_bytes_check
      CHECK (
        (media_type LIKE 'image/%' AND bytes BETWEEN 1 AND 5242880)
        OR (media_type LIKE 'video/%' AND bytes BETWEEN 1 AND 26214400)
      );

  -- Replace CHECK constraints on channel_attachments
  FOR v_conname IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'ertad'
      AND t.relname = 'channel_attachments'
      AND c.contype = 'c'
      AND (
        pg_get_constraintdef(c.oid) ILIKE '%media_type%'
        OR pg_get_constraintdef(c.oid) ILIKE '%bytes%'
      )
  LOOP
    EXECUTE format('ALTER TABLE ertad.channel_attachments DROP CONSTRAINT %I', v_conname);
  END LOOP;

  ALTER TABLE ertad.channel_attachments
    ADD CONSTRAINT channel_attachments_media_type_check
      CHECK (media_type IN ('image/png', 'image/webp', 'image/jpeg', 'application/pdf', 'video/mp4', 'video/webm')),
    ADD CONSTRAINT channel_attachments_bytes_check
      CHECK (
        ((media_type LIKE 'image/%' OR media_type = 'application/pdf') AND bytes BETWEEN 1 AND 5242880)
        OR (media_type LIKE 'video/%' AND bytes BETWEEN 1 AND 26214400)
      );
END $$;

CREATE OR REPLACE FUNCTION ertad.feed_post_view(p_actor uuid, p ertad.feed_posts) RETURNS jsonb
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
    'attachments', COALESCE((
      SELECT pg_catalog.jsonb_agg(
        pg_catalog.jsonb_build_object(
          'id', fa.id,
          'mediaType', fa.media_type,
          'width', fa.width,
          'height', fa.height,
          'durationMs', fa.duration_ms
        ) ORDER BY fa.created_at, fa.id
      )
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

CREATE OR REPLACE FUNCTION ertad.channel_message_attachment(org uuid, ch uuid, msg uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT (
    SELECT jsonb_build_object(
      'id', a.id,
      'mediaType', a.media_type,
      'bytes', a.bytes,
      'width', a.width,
      'height', a.height,
      'durationMs', a.duration_ms
    )
    FROM ertad.channel_attachments a
    WHERE a.organization_id = org
      AND a.channel_id = ch
      AND a.message_id = msg
      AND a.state = 'ready'
      AND a.expires_at > clock_timestamp()
    ORDER BY a.created_at DESC, a.id DESC
    LIMIT 1
  )
$$;

ALTER FUNCTION ertad.feed_command(uuid, text, text, uuid, jsonb, text)
  RENAME TO feed_before_rich_media_command;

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
  v_res jsonb;
  v_att_id uuid;
  v_width integer;
  v_height integer;
  v_duration integer;
BEGIN
  v_res := ertad.feed_before_rich_media_command(sid, token, op, org, input, fingerprint);
  IF op = 'attachment_ready' THEN
    v_att_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'attachmentId', '')), '')::uuid;
    v_width := NULLIF(pg_catalog.btrim(COALESCE(input->>'width', '')), '')::integer;
    v_height := NULLIF(pg_catalog.btrim(COALESCE(input->>'height', '')), '')::integer;
    v_duration := NULLIF(pg_catalog.btrim(COALESCE(input->>'durationMs', '')), '')::integer;
    IF v_att_id IS NOT NULL AND (v_width IS NOT NULL OR v_height IS NOT NULL OR v_duration IS NOT NULL) THEN
      UPDATE ertad.feed_attachments
      SET
        width = COALESCE(v_width, width),
        height = COALESCE(v_height, height),
        duration_ms = COALESCE(v_duration, duration_ms)
      WHERE organization_id = org AND id = v_att_id;
      v_res := pg_catalog.jsonb_set(
        v_res,
        '{data}',
        (v_res->'data') || pg_catalog.jsonb_build_object(
          'width', v_width,
          'height', v_height,
          'durationMs', v_duration
        )
      );
    END IF;
  END IF;
  RETURN v_res;
END;
$$;

ALTER FUNCTION ertad.channel_command(uuid, text, text, uuid, jsonb, text)
  RENAME TO channel_before_rich_media_command;

CREATE FUNCTION ertad.channel_command(
  sid uuid,
  token text,
  op text,
  org uuid,
  input jsonb,
  fingerprint text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_res jsonb;
  v_att_id uuid;
  v_width integer;
  v_height integer;
  v_duration integer;
BEGIN
  v_res := ertad.channel_before_rich_media_command(sid, token, op, org, input, fingerprint);
  IF op = 'attachment_ready' THEN
    v_att_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'attachmentId', '')), '')::uuid;
    v_width := NULLIF(pg_catalog.btrim(COALESCE(input->>'width', '')), '')::integer;
    v_height := NULLIF(pg_catalog.btrim(COALESCE(input->>'height', '')), '')::integer;
    v_duration := NULLIF(pg_catalog.btrim(COALESCE(input->>'durationMs', '')), '')::integer;
    IF v_att_id IS NOT NULL AND (v_width IS NOT NULL OR v_height IS NOT NULL OR v_duration IS NOT NULL) THEN
      UPDATE ertad.channel_attachments
      SET
        width = COALESCE(v_width, width),
        height = COALESCE(v_height, height),
        duration_ms = COALESCE(v_duration, duration_ms)
      WHERE organization_id = org AND channel_id = (input->>'id')::uuid AND id = v_att_id;
      v_res := pg_catalog.jsonb_set(
        v_res,
        '{data}',
        (v_res->'data') || pg_catalog.jsonb_build_object(
          'width', v_width,
          'height', v_height,
          'durationMs', v_duration
        )
      );
    END IF;
  END IF;
  RETURN v_res;
END;
$$;

REVOKE ALL ON FUNCTION
  ertad.feed_before_rich_media_command(uuid, text, text, uuid, jsonb, text),
  ertad.channel_before_rich_media_command(uuid, text, text, uuid, jsonb, text),
  ertad.feed_post_view(uuid, ertad.feed_posts),
  ertad.channel_message_attachment(uuid, uuid, uuid)
FROM PUBLIC, ertad_app;

REVOKE ALL ON FUNCTION ertad.feed_command(uuid, text, text, uuid, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.feed_command(uuid, text, text, uuid, jsonb, text) TO ertad_app;

REVOKE ALL ON FUNCTION ertad.channel_command(uuid, text, text, uuid, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.channel_command(uuid, text, text, uuid, jsonb, text) TO ertad_app;
