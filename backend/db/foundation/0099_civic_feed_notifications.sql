-- Migration 0099: Smart Anti-Fatigue Feed Notifications & Quiet Hours (ADR-018 Phase 4)
-- Adds user-configurable Asia/Tbilisi quiet hours (default 22:00-09:00),
-- syncs anti-fatigue Civic Feed alerts (feed_official_post, feed_comment_reply,
-- bounded feed_activity_digest) into domain_notification_outbox, and enforces
-- scheduled_for <= clock_timestamp() inside ertad.claim_notification_deliveries.

ALTER TABLE ertad.member_notification_preferences
  ADD COLUMN IF NOT EXISTS quiet_hours_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS quiet_start_hour smallint NOT NULL DEFAULT 22
    CHECK (quiet_start_hour BETWEEN 0 AND 23),
  ADD COLUMN IF NOT EXISTS quiet_end_hour smallint NOT NULL DEFAULT 9
    CHECK (quiet_end_hour BETWEEN 0 AND 23);

CREATE OR REPLACE FUNCTION ertad.next_allowed_notification_time(
  p_enabled boolean,
  p_start smallint,
  p_end smallint,
  p_now timestamptz DEFAULT clock_timestamp()
) RETURNS timestamptz
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_local timestamp;
  v_hour integer;
  v_local_day timestamp;
BEGIN
  IF NOT COALESCE(p_enabled, true) OR p_start IS NULL OR p_end IS NULL OR p_start = p_end THEN
    RETURN p_now;
  END IF;

  v_local := p_now AT TIME ZONE 'Asia/Tbilisi';
  v_hour := EXTRACT(HOUR FROM v_local)::integer;
  v_local_day := date_trunc('day', v_local);

  IF p_start > p_end THEN
    IF v_hour >= p_start THEN
      RETURN ((v_local_day + interval '1 day') + make_interval(hours => p_end::integer)) AT TIME ZONE 'Asia/Tbilisi';
    ELSIF v_hour < p_end THEN
      RETURN (v_local_day + make_interval(hours => p_end::integer)) AT TIME ZONE 'Asia/Tbilisi';
    END IF;
  ELSE
    IF v_hour >= p_start AND v_hour < p_end THEN
      RETURN (v_local_day + make_interval(hours => p_end::integer)) AT TIME ZONE 'Asia/Tbilisi';
    END IF;
  END IF;

  RETURN p_now;
END;
$$;

REVOKE ALL ON FUNCTION ertad.next_allowed_notification_time(boolean, smallint, smallint, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.next_allowed_notification_time(boolean, smallint, smallint, timestamptz) TO ertad_app;

CREATE OR REPLACE FUNCTION ertad.own_notifications_command(
  sid uuid,
  token text,
  op text,
  payload jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  acc record;
  prefs ertad.member_notification_preferences;
  queued integer := 0;
  v_scheduled timestamptz;
BEGIN
  IF op IS NULL OR op NOT IN ('read', 'update', 'sync_outbox') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid notification operation';
  END IF;
  SELECT * INTO acc FROM ertad.lock_own_account_session(sid, token, false);

  INSERT INTO ertad.member_notification_preferences (admin_user_id)
  VALUES (acc.admin_user_id)
  ON CONFLICT (admin_user_id) DO NOTHING;

  IF op = 'update' THEN
    UPDATE ertad.member_notification_preferences
       SET event_reminders = COALESCE((payload->>'eventReminders')::boolean, event_reminders),
           task_deadlines = COALESCE((payload->>'taskDeadlines')::boolean, task_deadlines),
           approval_digests = COALESCE((payload->>'approvalDeadlines')::boolean, (payload->>'approvalDigests')::boolean, approval_digests),
           channel_mentions = COALESCE((payload->>'channelMentions')::boolean, channel_mentions),
           feed_mode = COALESCE(NULLIF(btrim(payload->>'feedMode'), ''), feed_mode),
           quiet_hours_enabled = COALESCE((payload->>'quietHoursEnabled')::boolean, quiet_hours_enabled),
           quiet_start_hour = COALESCE((payload->>'quietStartHour')::smallint, quiet_start_hour),
           quiet_end_hour = COALESCE((payload->>'quietEndHour')::smallint, quiet_end_hour),
           updated_at = clock_timestamp()
     WHERE admin_user_id = acc.admin_user_id;
  END IF;

  SELECT * INTO prefs
  FROM ertad.member_notification_preferences
  WHERE admin_user_id = acc.admin_user_id;

  IF op = 'sync_outbox' THEN
    v_scheduled := ertad.next_allowed_notification_time(
      prefs.quiet_hours_enabled,
      prefs.quiet_start_hour,
      prefs.quiet_end_hour,
      clock_timestamp()
    );

    IF prefs.event_reminders THEN
      WITH inserted AS (
        INSERT INTO ertad.domain_notification_outbox (
          organization_id, admin_user_id, kind, reference_id, summary_title, scheduled_for
        )
        SELECT DISTINCT m.organization_id, acc.admin_user_id, 'event_reminder_48h', e.id, 'Upcoming event within 48h', v_scheduled
        FROM ertad.member_users mu
        JOIN ertad.memberships m ON m.user_id = mu.id AND m.status = 'active'
          AND m.valid_from <= clock_timestamp() AND (m.valid_until IS NULL OR m.valid_until > clock_timestamp())
        JOIN ertad.organizations o ON o.id = m.organization_id AND o.status = 'active'
        JOIN ertad.positions p ON p.organization_id = m.organization_id AND p.id = m.position_id AND p.status = 'active'
        JOIN ertad.mobilization_events e ON e.organization_id = m.organization_id AND e.status = 'open'
          AND e.starts_at > clock_timestamp() AND e.starts_at <= clock_timestamp() + interval '48 hours'
        WHERE mu.web_account_id = acc.admin_user_id
          AND mu.status = 'active'
          AND ertad.event_visible(mu.id, e)
        ON CONFLICT (admin_user_id, kind, reference_id) DO NOTHING
        RETURNING 1
      )
      SELECT queued + count(*) INTO queued FROM inserted;
    END IF;

    IF prefs.task_deadlines THEN
      WITH inserted AS (
        INSERT INTO ertad.domain_notification_outbox (
          organization_id, admin_user_id, kind, reference_id, summary_title, scheduled_for
        )
        SELECT DISTINCT m.organization_id, acc.admin_user_id, 'task_deadline_24h', w.id, 'Task deadline within 24h', v_scheduled
        FROM ertad.member_users mu
        JOIN ertad.memberships m ON m.user_id = mu.id AND m.status = 'active'
          AND m.valid_from <= clock_timestamp() AND (m.valid_until IS NULL OR m.valid_until > clock_timestamp())
        JOIN ertad.organizations o ON o.id = m.organization_id AND o.status = 'active'
        JOIN ertad.positions p ON p.organization_id = m.organization_id AND p.id = m.position_id AND p.status = 'active'
        JOIN ertad.work_items w ON w.organization_id = m.organization_id AND w.status = 'open'
          AND w.deadline > clock_timestamp() AND w.deadline <= clock_timestamp() + interval '24 hours'
        WHERE mu.web_account_id = acc.admin_user_id
          AND mu.status = 'active'
          AND ertad.work_visible(mu.id, w)
        ON CONFLICT (admin_user_id, kind, reference_id) DO NOTHING
        RETURNING 1
      )
      SELECT queued + count(*) INTO queued FROM inserted;
    END IF;

    IF prefs.feed_mode <> 'off' THEN
      -- Official & pinned announcements in visible units (exempt from noise throttling).
      WITH inserted AS (
        INSERT INTO ertad.domain_notification_outbox (
          organization_id, admin_user_id, kind, reference_id, summary_title, scheduled_for
        )
        SELECT DISTINCT fp.organization_id, acc.admin_user_id, 'feed_official_post', fp.id, 'Official civic update', v_scheduled
        FROM ertad.member_users mu
        JOIN ertad.memberships m ON m.user_id = mu.id AND m.status = 'active'
          AND m.valid_from <= clock_timestamp() AND (m.valid_until IS NULL OR m.valid_until > clock_timestamp())
        JOIN ertad.feed_posts fp ON fp.organization_id = m.organization_id
          AND NOT fp.removed
          AND (fp.post_kind = 'official' OR fp.is_pinned)
          AND fp.author_id <> mu.id
          AND fp.created_at >= clock_timestamp() - interval '24 hours'
        WHERE mu.web_account_id = acc.admin_user_id
          AND mu.status = 'active'
          AND ertad.feed_post_visible(mu.id, fp)
        ON CONFLICT (admin_user_id, kind, reference_id) DO NOTHING
        RETURNING 1
      )
      SELECT queued + count(*) INTO queued FROM inserted;

      -- Direct replies to the member's posts or parent comments.
      WITH inserted AS (
        INSERT INTO ertad.domain_notification_outbox (
          organization_id, admin_user_id, kind, reference_id, summary_title, scheduled_for
        )
        SELECT DISTINCT c.organization_id, acc.admin_user_id, 'feed_comment_reply', c.id, 'New reply in civic feed', v_scheduled
        FROM ertad.member_users mu
        JOIN ertad.memberships m ON m.user_id = mu.id AND m.status = 'active'
          AND m.valid_from <= clock_timestamp() AND (m.valid_until IS NULL OR m.valid_until > clock_timestamp())
        JOIN ertad.feed_comments c ON c.organization_id = m.organization_id
          AND NOT c.removed
          AND c.author_id <> mu.id
          AND c.created_at >= clock_timestamp() - interval '24 hours'
        JOIN ertad.feed_posts fp ON fp.organization_id = c.organization_id
          AND fp.id = c.post_id
          AND NOT fp.removed
        LEFT JOIN ertad.feed_comments pc ON pc.organization_id = c.organization_id
          AND pc.id = c.parent_comment_id
        WHERE mu.web_account_id = acc.admin_user_id
          AND mu.status = 'active'
          AND (fp.author_id = mu.id OR pc.author_id = mu.id)
          AND ertad.feed_post_visible(mu.id, fp)
        ON CONFLICT (admin_user_id, kind, reference_id) DO NOTHING
        RETURNING 1
      )
      SELECT queued + count(*) INTO queued FROM inserted;
    END IF;

    IF prefs.feed_mode = 'all' THEN
      -- Bounded peer activity digest (max 3 per sync to prevent notification fatigue).
      WITH candidates AS (
        SELECT DISTINCT ON (fp.id) fp.organization_id, fp.id, fp.created_at
        FROM ertad.member_users mu
        JOIN ertad.memberships m ON m.user_id = mu.id AND m.status = 'active'
          AND m.valid_from <= clock_timestamp() AND (m.valid_until IS NULL OR m.valid_until > clock_timestamp())
        JOIN ertad.feed_posts fp ON fp.organization_id = m.organization_id
          AND NOT fp.removed
          AND fp.post_kind = 'member'
          AND NOT fp.is_pinned
          AND fp.author_id <> mu.id
          AND fp.created_at >= clock_timestamp() - interval '24 hours'
        WHERE mu.web_account_id = acc.admin_user_id
          AND mu.status = 'active'
          AND ertad.feed_post_visible(mu.id, fp)
        ORDER BY fp.id, fp.created_at DESC
      ),
      bounded AS (
        SELECT organization_id, id
        FROM candidates
        ORDER BY created_at DESC, id
        LIMIT 3
      ),
      inserted AS (
        INSERT INTO ertad.domain_notification_outbox (
          organization_id, admin_user_id, kind, reference_id, summary_title, scheduled_for
        )
        SELECT b.organization_id, acc.admin_user_id, 'feed_activity_digest', b.id, 'Community feed digest', v_scheduled
        FROM bounded b
        ON CONFLICT (admin_user_id, kind, reference_id) DO NOTHING
        RETURNING 1
      )
      SELECT queued + count(*) INTO queued FROM inserted;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'adminUserId', acc.admin_user_id,
    'preferences', jsonb_build_object(
      'eventReminders', prefs.event_reminders,
      'taskDeadlines', prefs.task_deadlines,
      'approvalDigests', prefs.approval_digests,
      'channelMentions', prefs.channel_mentions,
      'feedMode', prefs.feed_mode,
      'quietHoursEnabled', prefs.quiet_hours_enabled,
      'quietStartHour', prefs.quiet_start_hour,
      'quietEndHour', prefs.quiet_end_hour,
      'updatedAt', prefs.updated_at
    ),
    'newlyQueued', queued,
    'recentQueued', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', o.id,
        'kind', o.kind,
        'title', o.summary_title,
        'scheduledFor', o.scheduled_for,
        'deliveredAt', o.delivered_at
      ) ORDER BY o.created_at DESC, o.id DESC)
      FROM (
        SELECT id, kind, summary_title, scheduled_for, delivered_at, created_at
        FROM ertad.domain_notification_outbox
        WHERE admin_user_id = acc.admin_user_id
        ORDER BY created_at DESC, id DESC
        LIMIT 15
      ) o
    ), '[]'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION ertad.own_notifications_command(uuid, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.own_notifications_command(uuid, text, text, jsonb) TO ertad_app;

CREATE OR REPLACE FUNCTION ertad.claim_notification_deliveries(
  p_limit integer DEFAULT 20
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_limit integer := GREATEST(1, LEAST(COALESCE(p_limit, 20), 100));
  v_items jsonb;
BEGIN
  WITH due AS (
    SELECT d.id
    FROM ertad.notification_channel_deliveries d
    JOIN ertad.domain_notification_outbox o ON o.id = d.outbox_id
    WHERE o.scheduled_for <= clock_timestamp()
      AND (
        (d.status = 'queued' AND d.next_attempt_at <= clock_timestamp())
        OR (d.status = 'sending' AND d.lease_expires_at IS NOT NULL AND d.lease_expires_at <= clock_timestamp())
      )
    ORDER BY d.next_attempt_at ASC
    LIMIT v_limit
    FOR UPDATE OF d SKIP LOCKED
  ),
  claimed AS (
    UPDATE ertad.notification_channel_deliveries d
    SET status = 'sending',
        attempts = d.attempts + 1,
        lease_expires_at = clock_timestamp() + interval '2 minutes'
    FROM due
    WHERE d.id = due.id
    RETURNING d.*
  )
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'deliveryId', c.id,
      'outboxId', c.outbox_id,
      'channel', c.channel,
      'attempts', c.attempts,
      'kind', o.kind,
      'title', o.summary_title,
      'handleCipher', mc.handle_cipher,
      'publicConfig', pi.public_config,
      'secretCipher', pi.secret_cipher
    )
  ), '[]'::jsonb)
  INTO v_items
  FROM claimed c
  JOIN ertad.domain_notification_outbox o ON o.id = c.outbox_id
  LEFT JOIN ertad.member_notification_channels mc
    ON mc.member_id = c.member_id AND mc.channel = c.channel
  LEFT JOIN ertad.platform_integrations pi
    ON pi.provider = CASE c.channel
      WHEN 'push' THEN 'fcm_push'
      WHEN 'telegram' THEN 'telegram_bot'
      WHEN 'whatsapp' THEN 'whatsapp_business'
      WHEN 'viber' THEN 'viber_bot'
    END;

  RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION ertad.claim_notification_deliveries(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.claim_notification_deliveries(integer) TO ertad_app;
