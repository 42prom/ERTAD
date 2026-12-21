-- Migration 0103: Flagship Meta Ads–level audience segmentation, scale indexes,
-- server-persisted saved segments, server-side AND/OR combinator filtering,
-- exact 2..100,000+ live estimator (zero k>=10 hiding), engagement metrics
-- (scoped verified tasks & vote participation counts only), sorting & export.
-- Zero global advisory lock usage (uses ertad.org_scoped_lock only on segment writes).

-- 1) Scale indexes for 100k+ member filtering without N+1 scans
CREATE INDEX IF NOT EXISTS member_identity_proofs_seg_idx
  ON ertad.member_identity_proofs (member_id, assurance_level, sod_csca_verified);
CREATE INDEX IF NOT EXISTS mobile_device_bindings_member_status_idx
  ON ertad.mobile_device_bindings (member_id, status);
CREATE INDEX IF NOT EXISTS member_google_accounts_member_idx
  ON ertad.member_google_accounts (member_id);
CREATE INDEX IF NOT EXISTS member_contact_profiles_region_idx
  ON ertad.member_contact_profiles (region_code);
CREATE INDEX IF NOT EXISTS work_assignments_org_user_status_idx
  ON ertad.work_assignments (organization_id, user_id, status);
CREATE INDEX IF NOT EXISTS contribution_entries_org_user_unit_idx
  ON ertad.contribution_entries (organization_id, user_id, unit_id);
CREATE INDEX IF NOT EXISTS decision_named_votes_org_user_idx
  ON ertad.decision_named_votes (organization_id, user_id);
CREATE INDEX IF NOT EXISTS decision_anon_part_org_user_idx
  ON ertad.decision_anonymous_participation (organization_id, user_id);
CREATE INDEX IF NOT EXISTS decision_survey_resp_org_user_idx
  ON ertad.decision_survey_responses (organization_id, user_id);

-- 2) Server-persisted saved audience segments scoped to (organization_id, created_by)
CREATE TABLE IF NOT EXISTS ertad.member_audience_segments (
  organization_id uuid NOT NULL REFERENCES ertad.organizations(id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  created_by uuid NOT NULL REFERENCES ertad.member_users(id),
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 80),
  definition jsonb NOT NULL
    CHECK (jsonb_typeof(definition) = 'object' AND pg_catalog.octet_length(definition::text) <= 8192),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
  PRIMARY KEY (organization_id, id)
);

CREATE INDEX IF NOT EXISTS member_audience_segments_owner_idx
  ON ertad.member_audience_segments (organization_id, created_by, created_at DESC, id);

REVOKE ALL ON TABLE ertad.member_audience_segments FROM PUBLIC, ertad_app;

-- 3) Extend ertad.member_summary preserving 0092 canChange + 0085 verificationStatus
--    plus non-PII hasPhone/regionCode and strictly scoped engagement counts.
CREATE OR REPLACE FUNCTION ertad.member_summary(
  actor uuid,
  org uuid,
  member uuid,
  target uuid
) RETURNS jsonb
LANGUAGE sql
STABLE
SET search_path = pg_catalog
AS $$
  SELECT jsonb_build_object(
    'id', member,
    'displayName', (
      SELECT display_name
      FROM ertad.organization_member_labels
      WHERE organization_id = org AND member_id = member
    ),
    'memberships', COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', m.id,
          'unitId', m.unit_id,
          'unitName', u.name,
          'positionId', m.position_id,
          'positionName', p.name,
          'canChange', m.user_id <> actor
            AND ertad.review_has_scope(actor, org, m.unit_id, 'membership.propose')
            AND (
              (m.status IN ('active', 'suspended') AND m.valid_from <= clock_timestamp() AND (m.valid_until IS NULL OR m.valid_until > clock_timestamp()))
              OR ertad.membership_pause_available(m, 'suspend')
              OR ertad.membership_pause_available(m, 'resume')
            ),
          'status', ertad.member_membership_state(m),
          'validFrom', m.valid_from,
          'validUntil', m.valid_until
        )
        ORDER BY u.name, p.name, m.id
      )
      FROM ertad.member_memberships(actor, org, member, target) m
      JOIN ertad.units u ON u.organization_id = org AND u.id = m.unit_id
      JOIN ertad.positions p ON p.organization_id = org AND p.id = m.position_id
    ), '[]'::jsonb),
    'points', CASE
      WHEN EXISTS (SELECT 1 FROM ertad.member_points_scopes(actor, org, member, target)) THEN (
        SELECT COALESCE(sum(e.points), 0)::text
        FROM ertad.contribution_entries e
        WHERE e.organization_id = org
          AND e.user_id = member
          AND ertad.review_has_scope(actor, org, e.unit_id, 'contribution.read')
          AND EXISTS (
            SELECT 1
            FROM ertad.member_points_scopes(actor, org, member, target) s
            WHERE s.id = ANY(ertad.unit_path(org, e.unit_id))
          )
      )
      ELSE NULL
    END,
    'verificationStatus', (
      SELECT jsonb_build_object(
        'assuranceLevel', COALESCE(ip.assurance_level, 'unverified'),
        'sodCscaVerified', COALESCE(ip.sod_csca_verified, false),
        'citizenshipCountry', COALESCE(ip.citizenship_country, ''),
        'verifiedAt', ip.verified_at,
        'hasWebAccount', (mu.web_account_id IS NOT NULL),
        'hasPhone', (cp.phone_cipher IS NOT NULL),
        'regionCode', COALESCE(cp.region_code, ''),
        'documentCount', (
          SELECT count(*)::integer
          FROM ertad.member_verification_documents d
          WHERE d.member_id = member
        ),
        'activeDeviceCount', (
          SELECT count(*)::integer
          FROM ertad.mobile_device_bindings b
          WHERE b.member_id = member AND b.status = 'active'
        ),
        'linkedGoogleCount', (
          SELECT count(*)::integer
          FROM ertad.member_google_accounts g
          WHERE g.member_id = member
        )
      )
      FROM ertad.member_users mu
      LEFT JOIN ertad.member_identity_proofs ip ON ip.member_id = mu.id
      LEFT JOIN ertad.member_contact_profiles cp ON cp.member_id = mu.id
      WHERE mu.id = member
    ),
    'engagement', jsonb_build_object(
      'verifiedTasksCount', (
        SELECT count(*)::integer
        FROM ertad.work_assignments a
        JOIN ertad.work_items w
          ON w.organization_id = a.organization_id AND w.id = a.work_id
        WHERE a.organization_id = org
          AND a.user_id = member
          AND a.status = 'verified'
          AND ertad.member_unit_visible(actor, org, w.unit_id)
          AND (target IS NULL OR target = ANY(ertad.unit_path(org, w.unit_id)))
      ),
      'votesCount', (
        SELECT count(DISTINCT vp.decision_id)::integer
        FROM (
          SELECT v.decision_id FROM ertad.decision_named_votes v
          WHERE v.organization_id = org AND v.user_id = member
          UNION
          SELECT sr.decision_id FROM ertad.decision_survey_responses sr
          WHERE sr.organization_id = org AND sr.user_id = member
          UNION
          SELECT ap.decision_id FROM ertad.decision_anonymous_participation ap
          WHERE ap.organization_id = org AND ap.user_id = member
        ) vp
        JOIN ertad.decisions d
          ON d.organization_id = org AND d.id = vp.decision_id
        WHERE ertad.member_unit_visible(actor, org, d.unit_id)
          AND (target IS NULL OR target = ANY(ertad.unit_path(org, d.unit_id)))
      )
    )
  )
$$;

REVOKE ALL ON FUNCTION ertad.member_summary(uuid, uuid, uuid, uuid) FROM PUBLIC, ertad_app;

-- 4) Upgrade ertad.member_directory_command with full AND/OR server-side segmentation,
--    live estimator (zero k>=10 hiding), engagement metrics, sorting, export, and saved segments.
CREATE OR REPLACE FUNCTION ertad.member_directory_command(
  sid uuid,
  token text,
  op text,
  org uuid,
  input jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  actor uuid;
  target uuid := (input->>'unitId')::uuid;
  member uuid := (input->>'memberId')::uuid;
  segment_id uuid := NULLIF(input->>'segmentId', '')::uuid;
  data jsonb;
  page_number integer := COALESCE((input->>'page')::integer, 1);
  page_size integer := COALESCE((input->>'pageSize')::integer, 25);
  term text := trim(COALESCE(input->>'search', ''));
  role_term text := trim(COALESCE(input->>'role', ''));
  state text := COALESCE(input->>'status', 'active');
  ver_filter text := COALESCE(input->>'verification', 'all');
  match_mode text := COALESCE(NULLIF(input->>'matchMode', ''), 'all');
  sod_filter text := COALESCE(NULLIF(input->>'sodCsca', ''), 'all');
  device_filter text := COALESCE(NULLIF(input->>'hasDevice', ''), 'all');
  google_filter text := COALESCE(NULLIF(input->>'hasGoogle', ''), 'all');
  web_filter text := COALESCE(NULLIF(input->>'hasWebAccount', ''), 'all');
  phone_filter text := COALESCE(NULLIF(input->>'hasPhone', ''), 'all');
  region_filter text := trim(COALESCE(input->>'regionCode', ''));
  min_points numeric := NULL;
  max_points numeric := NULL;
  min_tasks integer := NULL;
  min_votes integer := NULL;
  joined_after date := NULL;
  joined_before date := NULL;
  sort_by text := COALESCE(NULLIF(input->>'sortBy', ''), 'name');
  sort_dir text := COALESCE(NULLIF(input->>'sortDir', ''), 'asc');
  seg_name text := btrim(COALESCE(input->>'name', ''));
  seg_def jsonb := COALESCE(input->'definition', '{}'::jsonb);
  seg_row ertad.member_audience_segments%ROWTYPE;
  seg_count integer;
  export_limit integer := 1000;
  work_data jsonb;
BEGIN
  actor := ertad.review_identity(sid, token, false);

  IF op NOT IN ('contexts', 'units', 'list', 'export', 'detail', 'segments_list', 'segment_save', 'segment_delete')
    OR page_number NOT BETWEEN 1 AND 1000
    OR page_size NOT BETWEEN 1 AND 100
    OR length(term) > 120
    OR length(role_term) > 120
    OR state NOT IN ('all', 'active', 'suspended', 'ended', 'expired', 'scheduled', 'inactive')
    OR ver_filter NOT IN ('all', 'verified', 'unverified')
    OR match_mode NOT IN ('all', 'any')
    OR sod_filter NOT IN ('all', 'yes', 'no')
    OR device_filter NOT IN ('all', 'yes', 'no')
    OR google_filter NOT IN ('all', 'yes', 'no')
    OR web_filter NOT IN ('all', 'yes', 'no')
    OR phone_filter NOT IN ('all', 'yes', 'no')
    OR (region_filter <> '' AND region_filter !~ '^GE-[A-Z0-9-]{2,30}$')
    OR sort_by NOT IN ('name', 'points', 'verification', 'devices', 'joined', 'tasks', 'votes')
    OR sort_dir NOT IN ('asc', 'desc')
  THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid directory query';
  END IF;

  IF input ? 'minPoints' AND NULLIF(trim(COALESCE(input->>'minPoints', '')), '') IS NOT NULL THEN
    min_points := (input->>'minPoints')::numeric;
  END IF;
  IF input ? 'maxPoints' AND NULLIF(trim(COALESCE(input->>'maxPoints', '')), '') IS NOT NULL THEN
    max_points := (input->>'maxPoints')::numeric;
  END IF;
  IF input ? 'minVerifiedTasks' AND NULLIF(trim(COALESCE(input->>'minVerifiedTasks', '')), '') IS NOT NULL THEN
    min_tasks := (input->>'minVerifiedTasks')::integer;
    IF min_tasks < 0 OR min_tasks > 1000000 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid minVerifiedTasks';
    END IF;
  END IF;
  IF input ? 'minVotes' AND NULLIF(trim(COALESCE(input->>'minVotes', '')), '') IS NOT NULL THEN
    min_votes := (input->>'minVotes')::integer;
    IF min_votes < 0 OR min_votes > 1000000 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid minVotes';
    END IF;
  END IF;
  IF input ? 'joinedAfter' AND NULLIF(trim(COALESCE(input->>'joinedAfter', '')), '') IS NOT NULL THEN
    joined_after := (input->>'joinedAfter')::date;
  END IF;
  IF input ? 'joinedBefore' AND NULLIF(trim(COALESCE(input->>'joinedBefore', '')), '') IS NOT NULL THEN
    joined_before := (input->>'joinedBefore')::date;
  END IF;

  IF op = 'contexts' THEN
    PERFORM 1 FROM ertad.organizations ORDER BY id FOR SHARE;
  ELSE
    PERFORM 1 FROM ertad.organizations WHERE id = org AND status = 'active' FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Access denied';
    END IF;
  END IF;

  PERFORM ertad.review_identity(sid, token, false);

  IF op = 'contexts' THEN
    SELECT COALESCE(
      jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name) ORDER BY o.name, o.id),
      '[]'::jsonb
    )
    INTO data
    FROM ertad.organizations o
    WHERE o.status = 'active'
      AND EXISTS (
        SELECT 1 FROM ertad.units u
        WHERE u.organization_id = o.id
          AND ertad.member_unit_visible(actor, o.id, u.id)
      );
  ELSE
    IF NOT EXISTS (
      SELECT 1 FROM ertad.units u
      WHERE u.organization_id = org AND ertad.member_unit_visible(actor, org, u.id)
    ) OR (target IS NOT NULL AND NOT ertad.member_unit_visible(actor, org, target)) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Access denied';
    END IF;

    IF op = 'units' THEN
      WITH visible AS (
        SELECT u.id, u.name
        FROM ertad.units u
        WHERE u.organization_id = org
          AND ertad.member_unit_visible(actor, org, u.id)
          AND position(lower(term) IN lower(u.name)) > 0
      ),
      paged AS (
        SELECT * FROM visible ORDER BY name, id LIMIT 25 OFFSET (page_number - 1) * 25
      )
      SELECT jsonb_build_object(
        'items', COALESCE((SELECT jsonb_agg(to_jsonb(paged) ORDER BY name, id) FROM paged), '[]'::jsonb),
        'total', (SELECT count(*) FROM visible),
        'page', page_number,
        'pageSize', 25
      ) INTO data;

    ELSIF op IN ('list', 'export') THEN
      WITH visible_memberships AS MATERIALIZED (
        SELECT m.user_id, m.unit_id, m.valid_from, u.geographic_area_id
        FROM ertad.member_memberships(actor, org, NULL, target) m
        JOIN ertad.positions p ON p.organization_id = org AND p.id = m.position_id
        JOIN ertad.units u ON u.organization_id = org AND u.id = m.unit_id
        LEFT JOIN ertad.organization_member_labels l
          ON l.organization_id = org AND l.member_id = m.user_id
        WHERE (state = 'all' OR ertad.member_membership_state(m) = state)
          AND position(lower(role_term) IN lower(p.name)) > 0
          AND (
            term = ''
            OR lower(m.user_id::text) = lower(term)
            OR position(lower(term) IN lower(COALESCE(l.display_name, ''))) > 0
          )
      ),
      base_visible AS MATERIALIZED (
        SELECT vm.user_id,
          min(vm.valid_from) AS earliest_joined,
          COALESCE(bool_or(
            region_filter <> '' AND (
              COALESCE(vm.geographic_area_id, '') = region_filter
              OR EXISTS (
                SELECT 1 FROM ertad.geographic_areas ga
                WHERE ga.id = vm.geographic_area_id AND ga.parent_id = region_filter
              )
            )
          ), false) AS unit_matches_region
        FROM visible_memberships vm
        GROUP BY vm.user_id
      ),
      member_points AS MATERIALIZED (
        SELECT bv.user_id,
          CASE
            WHEN EXISTS (SELECT 1 FROM ertad.member_points_scopes(actor, org, bv.user_id, target)) THEN (
              SELECT COALESCE(sum(e.points), 0)::numeric
              FROM ertad.contribution_entries e
              WHERE e.organization_id = org
                AND e.user_id = bv.user_id
                AND ertad.review_has_scope(actor, org, e.unit_id, 'contribution.read')
                AND EXISTS (
                  SELECT 1
                  FROM ertad.member_points_scopes(actor, org, bv.user_id, target) s
                  WHERE s.id = ANY(ertad.unit_path(org, e.unit_id))
                )
            )
            ELSE NULL::numeric
          END AS points_num
        FROM base_visible bv
        WHERE min_points IS NOT NULL OR max_points IS NOT NULL OR sort_by = 'points'
      ),
      member_tasks AS MATERIALIZED (
        SELECT a.user_id, count(*)::integer AS verified_tasks_count
        FROM ertad.work_assignments a
        JOIN ertad.work_items w
          ON w.organization_id = a.organization_id AND w.id = a.work_id
        WHERE a.organization_id = org
          AND a.status = 'verified'
          AND ertad.member_unit_visible(actor, org, w.unit_id)
          AND (target IS NULL OR target = ANY(ertad.unit_path(org, w.unit_id)))
          AND (min_tasks IS NOT NULL OR sort_by = 'tasks')
        GROUP BY a.user_id
      ),
      member_votes AS MATERIALIZED (
        SELECT vp.user_id, count(DISTINCT vp.decision_id)::integer AS votes_count
        FROM (
          SELECT v.user_id, v.decision_id FROM ertad.decision_named_votes v
          WHERE v.organization_id = org
          UNION
          SELECT sr.user_id, sr.decision_id FROM ertad.decision_survey_responses sr
          WHERE sr.organization_id = org
          UNION
          SELECT ap.user_id, ap.decision_id FROM ertad.decision_anonymous_participation ap
          WHERE ap.organization_id = org
        ) vp
        JOIN ertad.decisions d
          ON d.organization_id = org AND d.id = vp.decision_id
        WHERE ertad.member_unit_visible(actor, org, d.unit_id)
          AND (target IS NULL OR target = ANY(ertad.unit_path(org, d.unit_id)))
          AND (min_votes IS NOT NULL OR sort_by = 'votes')
        GROUP BY vp.user_id
      ),
      metrics AS MATERIALIZED (
        SELECT
          bv.user_id,
          l.display_name,
          COALESCE(ip.assurance_level = 'biometric_verified', false) AS is_verified,
          COALESCE(ip.sod_csca_verified, false) AS sod_csca_verified,
          COALESCE(dev.active_device_count, 0) AS active_device_count,
          (COALESCE(dev.active_device_count, 0) > 0) AS has_device,
          COALESCE(ga.has_google, false) AS has_google,
          (mu.web_account_id IS NOT NULL) AS has_web_account,
          (cp.phone_cipher IS NOT NULL) AS has_phone,
          (region_filter <> '' AND (COALESCE(cp.region_code, '') = region_filter OR COALESCE(bv.unit_matches_region, false))) AS matches_region,
          mp.points_num,
          COALESCE(mt.verified_tasks_count, 0) AS verified_tasks_count,
          COALESCE(mv.votes_count, 0) AS votes_count,
          bv.earliest_joined
        FROM base_visible bv
        JOIN ertad.member_users mu ON mu.id = bv.user_id
        LEFT JOIN ertad.organization_member_labels l
          ON l.organization_id = org AND l.member_id = bv.user_id
        LEFT JOIN ertad.member_identity_proofs ip
          ON ip.member_id = bv.user_id
        LEFT JOIN ertad.member_contact_profiles cp
          ON cp.member_id = bv.user_id
        LEFT JOIN (
          SELECT b.member_id, count(*)::integer AS active_device_count
          FROM ertad.mobile_device_bindings b
          WHERE b.status = 'active'
          GROUP BY b.member_id
        ) dev ON dev.member_id = bv.user_id
        LEFT JOIN (
          SELECT g.member_id, true AS has_google
          FROM ertad.member_google_accounts g
          GROUP BY g.member_id
        ) ga ON ga.member_id = bv.user_id
        LEFT JOIN member_points mp ON mp.user_id = bv.user_id
        LEFT JOIN member_tasks mt ON mt.user_id = bv.user_id
        LEFT JOIN member_votes mv ON mv.user_id = bv.user_id
      ),
      evaluated AS (
        SELECT m.*,
          array_remove(ARRAY[
            CASE WHEN ver_filter = 'verified' THEN COALESCE(m.is_verified, false)
                 WHEN ver_filter = 'unverified' THEN NOT COALESCE(m.is_verified, false)
                 ELSE NULL END,
            CASE WHEN sod_filter = 'yes' THEN COALESCE(m.sod_csca_verified, false)
                 WHEN sod_filter = 'no' THEN NOT COALESCE(m.sod_csca_verified, false)
                 ELSE NULL END,
            CASE WHEN device_filter = 'yes' THEN COALESCE(m.has_device, false)
                 WHEN device_filter = 'no' THEN NOT COALESCE(m.has_device, false)
                 ELSE NULL END,
            CASE WHEN google_filter = 'yes' THEN COALESCE(m.has_google, false)
                 WHEN google_filter = 'no' THEN NOT COALESCE(m.has_google, false)
                 ELSE NULL END,
            CASE WHEN web_filter = 'yes' THEN COALESCE(m.has_web_account, false)
                 WHEN web_filter = 'no' THEN NOT COALESCE(m.has_web_account, false)
                 ELSE NULL END,
            CASE WHEN phone_filter = 'yes' THEN COALESCE(m.has_phone, false)
                 WHEN phone_filter = 'no' THEN NOT COALESCE(m.has_phone, false)
                 ELSE NULL END,
            CASE WHEN region_filter <> '' THEN COALESCE(m.matches_region, false)
                 ELSE NULL END,
            CASE WHEN min_points IS NOT NULL THEN COALESCE(m.points_num >= min_points, false)
                 ELSE NULL END,
            CASE WHEN max_points IS NOT NULL THEN COALESCE(m.points_num <= max_points, false)
                 ELSE NULL END,
            CASE WHEN min_tasks IS NOT NULL THEN COALESCE(m.verified_tasks_count >= min_tasks, false)
                 ELSE NULL END,
            CASE WHEN min_votes IS NOT NULL THEN COALESCE(m.votes_count >= min_votes, false)
                 ELSE NULL END,
            CASE WHEN joined_after IS NOT NULL THEN COALESCE(m.earliest_joined::date >= joined_after, false)
                 ELSE NULL END,
            CASE WHEN joined_before IS NOT NULL THEN COALESCE(m.earliest_joined::date <= joined_before, false)
                 ELSE NULL END
          ], NULL::boolean) AS checks
        FROM metrics m
      ),
      matched AS MATERIALIZED (
        SELECT e.*
        FROM evaluated e
        WHERE COALESCE(cardinality(e.checks), 0) = 0
           OR (match_mode = 'all' AND NOT (false = ANY(e.checks)))
           OR (match_mode = 'any' AND (true = ANY(e.checks)))
      ),
      ordered AS MATERIALIZED (
        SELECT
          mt.user_id,
          row_number() OVER (
            ORDER BY
              CASE WHEN sort_by = 'points' AND sort_dir = 'asc' THEN mt.points_num END ASC NULLS LAST,
              CASE WHEN sort_by = 'points' AND sort_dir = 'desc' THEN mt.points_num END DESC NULLS LAST,
              CASE WHEN sort_by = 'verification' AND sort_dir = 'asc' THEN CASE WHEN mt.is_verified THEN 1 ELSE 0 END END ASC,
              CASE WHEN sort_by = 'verification' AND sort_dir = 'desc' THEN CASE WHEN mt.is_verified THEN 1 ELSE 0 END END DESC,
              CASE WHEN sort_by = 'devices' AND sort_dir = 'asc' THEN mt.active_device_count END ASC,
              CASE WHEN sort_by = 'devices' AND sort_dir = 'desc' THEN mt.active_device_count END DESC,
              CASE WHEN sort_by = 'joined' AND sort_dir = 'asc' THEN mt.earliest_joined END ASC NULLS LAST,
              CASE WHEN sort_by = 'joined' AND sort_dir = 'desc' THEN mt.earliest_joined END DESC NULLS LAST,
              CASE WHEN sort_by = 'tasks' AND sort_dir = 'asc' THEN mt.verified_tasks_count END ASC,
              CASE WHEN sort_by = 'tasks' AND sort_dir = 'desc' THEN mt.verified_tasks_count END DESC,
              CASE WHEN sort_by = 'votes' AND sort_dir = 'asc' THEN mt.votes_count END ASC,
              CASE WHEN sort_by = 'votes' AND sort_dir = 'desc' THEN mt.votes_count END DESC,
              CASE WHEN sort_by = 'name' AND sort_dir = 'desc' THEN lower(mt.display_name) END DESC NULLS LAST,
              lower(mt.display_name) ASC NULLS LAST,
              mt.user_id ASC
          ) AS ord
        FROM matched mt
      ),
      paged AS (
        SELECT o.user_id, o.ord
        FROM ordered o
        ORDER BY o.ord
        LIMIT CASE WHEN op = 'export' THEN export_limit ELSE page_size END
        OFFSET CASE WHEN op = 'export' THEN 0 ELSE (page_number - 1) * page_size END
      )
      SELECT CASE
        WHEN op = 'export' THEN jsonb_build_object(
          'items', COALESCE((
            SELECT jsonb_agg(ertad.member_summary(actor, org, p.user_id, target) ORDER BY p.ord)
            FROM paged p
          ), '[]'::jsonb),
          'total', (SELECT count(*) FROM matched),
          'truncated', (SELECT count(*) > export_limit FROM matched)
        )
        ELSE jsonb_build_object(
          'items', COALESCE((
            SELECT jsonb_agg(ertad.member_summary(actor, org, p.user_id, target) ORDER BY p.ord)
            FROM paged p
          ), '[]'::jsonb),
          'total', (SELECT count(*) FROM matched),
          'baseTotal', (SELECT count(*) FROM metrics),
          'verifiedTotal', (SELECT count(*) FROM metrics WHERE is_verified),
          'unverifiedTotal', (SELECT count(*) FROM metrics WHERE NOT is_verified),
          'filteredVerifiedTotal', (SELECT count(*) FROM matched WHERE is_verified),
          'matchedIdsPreview', COALESCE((
            SELECT jsonb_agg(o.user_id ORDER BY o.ord)
            FROM (SELECT user_id, ord FROM ordered ORDER BY ord LIMIT 200) o
          ), '[]'::jsonb),
          'serverSegmented', true,
          'page', page_number,
          'pageSize', page_size
        )
      END INTO data;

    ELSIF op = 'segments_list' THEN
      SELECT jsonb_build_object(
        'items', COALESCE((
          SELECT jsonb_agg(
            jsonb_build_object(
              'id', s.id,
              'name', s.name,
              'definition', s.definition,
              'createdAt', s.created_at,
              'updatedAt', s.updated_at
            )
            ORDER BY s.updated_at DESC, s.id
          )
          FROM ertad.member_audience_segments s
          WHERE s.organization_id = org AND s.created_by = actor
        ), '[]'::jsonb)
      ) INTO data;

    ELSIF op = 'segment_save' THEN
      IF length(seg_name) < 1 OR length(seg_name) > 80
        OR jsonb_typeof(seg_def) <> 'object'
        OR pg_catalog.octet_length(seg_def::text) > 8192
      THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid segment payload';
      END IF;
      PERFORM ertad.org_scoped_lock(org, 'member_segments');
      IF segment_id IS NULL THEN
        SELECT count(*)::integer INTO seg_count
        FROM ertad.member_audience_segments
        WHERE organization_id = org AND created_by = actor;
        IF seg_count >= 50 THEN
          RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Maximum saved segments reached';
        END IF;
        INSERT INTO ertad.member_audience_segments (organization_id, created_by, name, definition)
        VALUES (org, actor, seg_name, seg_def)
        RETURNING * INTO seg_row;
      ELSE
        UPDATE ertad.member_audience_segments
        SET name = seg_name,
            definition = seg_def,
            updated_at = pg_catalog.clock_timestamp()
        WHERE organization_id = org AND id = segment_id AND created_by = actor
        RETURNING * INTO seg_row;
        IF NOT FOUND THEN
          RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Segment unavailable';
        END IF;
      END IF;
      data := jsonb_build_object(
        'id', seg_row.id,
        'name', seg_row.name,
        'definition', seg_row.definition,
        'createdAt', seg_row.created_at,
        'updatedAt', seg_row.updated_at
      );

    ELSIF op = 'segment_delete' THEN
      IF segment_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid segmentId';
      END IF;
      PERFORM ertad.org_scoped_lock(org, 'member_segments');
      DELETE FROM ertad.member_audience_segments
      WHERE organization_id = org AND id = segment_id AND created_by = actor;
      IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Segment unavailable';
      END IF;
      data := jsonb_build_object('deleted', true, 'id', segment_id);

    ELSE
      -- op = 'detail'
      IF member IS NULL OR NOT EXISTS (
        SELECT 1 FROM ertad.member_memberships(actor, org, member, target)
      ) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Member unavailable';
      END IF;
      data := ertad.member_summary(actor, org, member, target);
      WITH visible AS (
        SELECT w.id, w.title, w.unit_id, a.status, a.progress
        FROM ertad.work_assignments a
        JOIN ertad.work_items w ON w.organization_id = a.organization_id AND w.id = a.work_id
        WHERE a.organization_id = org
          AND a.user_id = member
          AND ertad.member_unit_visible(actor, org, w.unit_id)
          AND (target IS NULL OR target = ANY(ertad.unit_path(org, w.unit_id)))
          AND ertad.work_visible(actor, w)
          AND (
            member = actor
            OR ertad.review_has_scope(actor, org, w.unit_id, 'workitem.create')
            OR ertad.review_has_scope(actor, org, w.unit_id, 'workitem.verify')
          )
      ),
      paged AS (
        SELECT * FROM visible ORDER BY title, id LIMIT 25 OFFSET (page_number - 1) * 25
      )
      SELECT jsonb_build_object(
        'items', COALESCE((
          SELECT jsonb_agg(
            jsonb_build_object('id', id, 'title', title, 'status', status, 'progress', progress)
            ORDER BY title, id
          )
          FROM paged
        ), '[]'::jsonb),
        'total', (SELECT count(*) FROM visible),
        'page', page_number,
        'pageSize', 25,
        'verified', (SELECT count(*) FROM visible WHERE status = 'verified')
      ) INTO work_data;

      data := data || jsonb_build_object(
        'work', work_data,
        'pointsScopes', COALESCE((
          SELECT jsonb_agg(to_jsonb(s) ORDER BY s.name, s.id)
          FROM ertad.member_points_scopes(actor, org, member, target) s
        ), '[]'::jsonb),
        'canPropose', (
          member <> actor AND EXISTS (
            SELECT 1 FROM ertad.member_memberships(actor, org, member, target) m
            WHERE ertad.review_has_scope(actor, org, m.unit_id, 'membership.propose')
          )
        )
      );
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'data', data,
    'audit', jsonb_build_object('actorId', actor, 'organizationId', org, 'operation', op)
  );
END $$;

REVOKE ALL ON FUNCTION ertad.member_directory_command(uuid, text, text, uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.member_directory_command(uuid, text, text, uuid, jsonb) TO ertad_app;
