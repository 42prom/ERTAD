-- 0101: Security, Privacy & Integrity Hardening
-- 1) Remove FORCE ROW LEVEL SECURITY on zero-policy biometric/google tables (keeps REVOKE ALL from ertad_app).
-- 2) Provision public.app_attest_keys in applied foundation schema.
-- 3) Include indefinite memberships (valid_until IS NULL) in decision eligibility.
-- 4) Suppress anonymous decision results when actual participation < floor_min.
-- 5) Clear mfa_secret_encrypted on own_totp_command('disable').
-- 6) Harden channel attachment lifecycle (purge on removal, restrict unattached downloads, idempotent reserve retry).
-- 7) Enforce visibility scopes in feed_command('promote').
-- 8) Enforce Invariant I3 via explicit expiring member_identity_disclosure_grants on PII/biometric fields and scope activityLog.

-- 1) Fix FORCE ROW LEVEL SECURITY with zero policies (0084)
ALTER TABLE ertad.member_verification_documents NO FORCE ROW LEVEL SECURITY;
ALTER TABLE ertad.member_google_accounts NO FORCE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE ertad.member_verification_documents FROM PUBLIC, ertad_app;
REVOKE ALL ON TABLE ertad.member_google_accounts FROM PUBLIC, ertad_app;

-- 2) Provision Apple App Attest persistence table in applied foundation schema
CREATE TABLE IF NOT EXISTS public.app_attest_keys (
  key_id character varying(128) PRIMARY KEY,
  subject_hash character(64) NOT NULL,
  public_key_pem text NOT NULL,
  receipt_base64 text NOT NULL,
  environment character varying(16) NOT NULL,
  assertion_counter bigint NOT NULL DEFAULT 0,
  validation_category integer,
  bundle_version character varying(64),
  created_at timestamp with time zone NOT NULL DEFAULT now(),
  last_asserted_at timestamp with time zone,
  CONSTRAINT app_attest_subject_hash_format CHECK (subject_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT app_attest_environment_check CHECK (environment IN ('development', 'production')),
  CONSTRAINT app_attest_counter_check CHECK (assertion_counter >= 0),
  CONSTRAINT app_attest_validation_category_check
    CHECK (validation_category IS NULL OR validation_category BETWEEN 1 AND 10)
);

CREATE INDEX IF NOT EXISTS idx_app_attest_keys_subject
  ON public.app_attest_keys(subject_hash);

REVOKE ALL ON TABLE public.app_attest_keys FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.app_attest_keys TO ertad_app;

-- 3) Allow indefinite memberships (valid_until IS NULL) in decision audience eligibility
CREATE OR REPLACE FUNCTION ertad.decision_eligible_audience(
  actor uuid,
  org uuid,
  primary_unit uuid,
  included uuid[],
  excluded uuid[],
  mid uuid
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
  SELECT EXISTS(
    SELECT 1 FROM ertad.memberships m
    JOIN ertad.positions p ON (p.organization_id,p.id,p.unit_id)=(m.organization_id,m.position_id,m.unit_id)
    JOIN ertad.permission_bundles b ON (b.organization_id,b.id,b.version)=(p.organization_id,p.bundle_id,p.bundle_version)
    JOIN ertad.permission_grants g ON (g.organization_id,g.bundle_id,g.bundle_version)=(b.organization_id,b.id,b.version)
    WHERE m.organization_id=org AND m.id=mid AND m.user_id=actor AND m.status='active'
      AND m.valid_from<=clock_timestamp()
      AND (m.valid_until IS NULL OR m.valid_until>clock_timestamp())
      AND p.status='active'
      AND b.status='approved' AND m.bundle_version=p.bundle_version AND g.permission='decision.vote'
      AND ertad.decision_unit_in_audience(org, m.unit_id, COALESCE(included, ARRAY[primary_unit]), excluded)
      AND ertad.review_has_scope(actor, org, m.unit_id, 'decision.vote')
  )
$$;

-- 4) Suppress anonymous decision results when actual participation < floor_min
CREATE OR REPLACE FUNCTION ertad.decision_view(actor uuid, d ertad.decisions) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE finished boolean; scheduled boolean; eligible boolean; voted boolean; total integer; counts jsonb; result jsonb;
  participation integer; yes_count integer; no_count integer; outcome text; quorum_required integer; floor_min integer;
BEGIN
  finished := d.status='closed' OR (d.status='open' AND d.closes_at<=clock_timestamp());
  scheduled := NOT finished AND d.status='open' AND d.opens_at IS NOT NULL AND d.opens_at>clock_timestamp();
  floor_min := COALESCE(d.anonymous_min_electorate, ertad.anonymous_min_electorate());
  eligible := EXISTS(SELECT 1 FROM ertad.decision_electorate e WHERE e.organization_id=d.organization_id AND e.decision_id=d.id AND e.user_id=actor
    AND ertad.decision_eligible_audience(actor,d.organization_id,d.unit_id,d.included_unit_ids,d.excluded_unit_ids,e.membership_id));
  IF d.privacy='anonymous' THEN
    voted := EXISTS(SELECT 1 FROM ertad.decision_anonymous_participation WHERE organization_id=d.organization_id AND decision_id=d.id AND user_id=actor);
  ELSIF d.kind='survey' THEN
    voted := EXISTS(SELECT 1 FROM ertad.decision_survey_responses WHERE organization_id=d.organization_id AND decision_id=d.id AND user_id=actor);
  ELSE
    voted := EXISTS(SELECT 1 FROM ertad.decision_named_votes v WHERE v.organization_id=d.organization_id AND v.decision_id=d.id AND v.user_id=actor);
  END IF;
  SELECT count(*) INTO total FROM ertad.decision_electorate WHERE organization_id=d.organization_id AND decision_id=d.id;
  quorum_required := CASE WHEN total=0 THEN 0 ELSE ceil(total * d.quorum / 100.0)::integer END;
  result := jsonb_build_object(
    'id',d.id,'unitId',d.unit_id,'unitName',(SELECT name FROM ertad.units WHERE organization_id=d.organization_id AND id=d.unit_id),
    'includedUnitIds',COALESCE(d.included_unit_ids,ARRAY[d.unit_id]),
    'excludedUnitIds',d.excluded_unit_ids,
    'kind',d.kind,'threshold',d.threshold,'questions',d.questions,'title',d.title,'description',d.description,'options',d.options,
    'privacy',d.privacy,'anonymousMinElectorate',floor_min,'governanceMode',d.governance_mode,'referendumLabels',d.referendum_labels,
    'version',d.version,'quorum',d.quorum,'quorumRequired',quorum_required,'opensAt',d.opens_at,'closesAt',d.closes_at,
    'status',CASE WHEN finished THEN 'closed' WHEN scheduled THEN 'scheduled' ELSE d.status END,
    'electorate',total,'voted',voted,
    'canManage',ertad.review_has_scope(actor,d.organization_id,d.unit_id,'decision.manage'),
    'canPublish',ertad.review_has_scope(actor,d.organization_id,d.unit_id,'decision.publish'),
    'canVote',eligible AND NOT voted AND d.status='open' AND NOT scheduled AND NOT finished AND d.scope_path=ertad.unit_path(d.organization_id,d.unit_id)
  );
  IF d.kind='election' THEN
    result := result||jsonb_build_object('nominations',COALESCE((
      SELECT jsonb_agg(jsonb_build_object('id',n.id,'label',n.candidate_label,'status',n.status,'reason',n.reason,'createdAt',n.created_at,'withdrawnAt',n.withdrawn_at) ORDER BY n.created_at, n.id)
      FROM ertad.decision_nominations n WHERE n.organization_id=d.organization_id AND n.decision_id=d.id
    ),'[]'::jsonb));
  END IF;
  result := result||jsonb_build_object('contributionOffer',(
    SELECT jsonb_build_object('amount',r.amount,'memberMonthCap',r.member_month_cap,'ruleVersion',r.version)
    FROM ertad.contribution_rules r WHERE r.organization_id=d.organization_id AND r.id=d.contribution_rule_id AND r.enabled
  ));
  IF finished THEN
    IF d.kind='survey' THEN
      IF d.privacy='anonymous' THEN
        SELECT count(*) INTO participation FROM ertad.decision_anonymous_participation WHERE organization_id=d.organization_id AND decision_id=d.id;
      ELSE
        SELECT count(*) INTO participation FROM ertad.decision_survey_responses WHERE organization_id=d.organization_id AND decision_id=d.id;
      END IF;
      IF d.privacy='anonymous' AND (total < floor_min OR participation < floor_min) THEN
        RETURN result||jsonb_build_object('resultsSuppressed',true);
      END IF;
      RETURN result||jsonb_build_object('surveyResults',ertad.decision_survey_results(actor,d),'participation',participation,'quorumMet',participation*100>=total*d.quorum);
    END IF;
    IF d.privacy='anonymous' THEN
      SELECT count(*) INTO participation FROM ertad.decision_anonymous_participation WHERE organization_id=d.organization_id AND decision_id=d.id;
      IF total < floor_min OR participation < floor_min THEN
        RETURN result||jsonb_build_object('resultsSuppressed',true);
      END IF;
      SELECT jsonb_agg(jsonb_build_object('label',o.label,'votes',(SELECT count(*) FROM ertad.decision_anonymous_ballots b
        WHERE b.organization_id=d.organization_id AND b.decision_id=d.id AND b.choice=o.n-1)) ORDER BY o.n)
      INTO counts FROM unnest(d.options) WITH ORDINALITY o(label,n);
    ELSE
      SELECT jsonb_agg(jsonb_build_object('label',o.label,'votes',(SELECT count(*) FROM ertad.decision_named_votes v
        WHERE v.organization_id=d.organization_id AND v.decision_id=d.id AND v.choice=o.n-1)) ORDER BY o.n)
      INTO counts FROM unnest(d.options) WITH ORDINALITY o(label,n);
      SELECT count(*) INTO participation FROM ertad.decision_named_votes WHERE organization_id=d.organization_id AND decision_id=d.id;
    END IF;
    result := result||jsonb_build_object('results',counts,'participation',participation,'quorumMet',participation*100>=total*d.quorum);
    IF d.kind='referendum' THEN
      yes_count := (counts->0->>'votes')::integer; no_count := (counts->1->>'votes')::integer;
      outcome := CASE WHEN participation*100<total*d.quorum THEN 'inquorate'
        WHEN yes_count+no_count=0 THEN 'no_decision' WHEN yes_count=no_count THEN 'tie'
        WHEN yes_count>no_count AND yes_count*100 >= (yes_count+no_count)*d.threshold THEN 'accepted' ELSE 'rejected' END;
      result := result||jsonb_build_object('outcome',outcome);
    END IF;
  END IF;
  RETURN result;
END $$;

-- 5) Clear mfa_secret_encrypted on own_totp_command('disable')
CREATE OR REPLACE FUNCTION ertad.own_totp_command(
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
  hashes text[];
  secret_enc text;
  counter_val bigint;
BEGIN
  IF op IS NULL OR op NOT IN ('status', 'setup_begin', 'setup_confirm', 'disable', 'regenerate_recovery') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid TOTP operation';
  END IF;
  SELECT * INTO acc FROM ertad.lock_own_account_session(sid, token, op <> 'status');

  IF op = 'status' THEN
    RETURN jsonb_build_object(
      'adminUserId', acc.admin_user_id,
      'email', acc.email,
      'enabled', acc.mfa_user_verified,
      'pendingSetup', acc.pending_mfa_secret_encrypted IS NOT NULL,
      'enrolledAt', CASE WHEN acc.mfa_user_verified THEN acc.mfa_enrolled_at ELSE NULL END,
      'recoveryRemaining', COALESCE(cardinality(acc.mfa_recovery_hashes), 0)
    );
  ELSIF op = 'setup_begin' THEN
    secret_enc := payload->>'encryptedSecret';
    IF secret_enc IS NULL OR length(secret_enc) < 16 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid secret';
    END IF;
    UPDATE ertad.admin_users
       SET pending_mfa_secret_encrypted = secret_enc,
           updated_at = clock_timestamp()
     WHERE id = acc.admin_user_id;
    RETURN jsonb_build_object('adminUserId', acc.admin_user_id, 'pendingSetup', true);
  ELSIF op = 'setup_confirm' THEN
    counter_val := (payload->>'counter')::bigint;
    IF acc.pending_mfa_secret_encrypted IS NULL OR counter_val IS NULL OR counter_val < 0 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid TOTP state';
    END IF;
    SELECT array_agg(v) INTO hashes FROM jsonb_array_elements_text(payload->'recoveryHashes') v;
    IF COALESCE(cardinality(hashes), 0) <> 8 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Recovery hashes required';
    END IF;
    UPDATE ertad.admin_users
       SET mfa_secret_encrypted = acc.pending_mfa_secret_encrypted,
           pending_mfa_secret_encrypted = NULL,
           mfa_enabled = true,
           mfa_user_verified = true,
           mfa_enrolled_at = clock_timestamp(),
           mfa_last_counter = counter_val,
           mfa_recovery_hashes = hashes,
           updated_at = clock_timestamp()
     WHERE id = acc.admin_user_id;
    RETURN jsonb_build_object(
      'adminUserId', acc.admin_user_id,
      'enabled', true,
      'recoveryRemaining', cardinality(hashes)
    );
  ELSIF op = 'disable' THEN
    UPDATE ertad.admin_users
       SET mfa_secret_encrypted = NULL,
           pending_mfa_secret_encrypted = NULL,
           mfa_enabled = false,
           mfa_enrolled_at = NULL,
           mfa_last_counter = -1,
           mfa_user_verified = false,
           mfa_recovery_hashes = '{}',
           updated_at = clock_timestamp()
     WHERE id = acc.admin_user_id;
    RETURN jsonb_build_object('adminUserId', acc.admin_user_id, 'enabled', false);
  ELSE
    IF NOT acc.mfa_user_verified THEN
      RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'MFA not enrolled';
    END IF;
    SELECT array_agg(v) INTO hashes FROM jsonb_array_elements_text(payload->'recoveryHashes') v;
    IF COALESCE(cardinality(hashes), 0) <> 8 THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Recovery hashes required';
    END IF;
    UPDATE ertad.admin_users
       SET mfa_recovery_hashes = hashes,
           updated_at = clock_timestamp()
     WHERE id = acc.admin_user_id;
    RETURN jsonb_build_object('adminUserId', acc.admin_user_id, 'recoveryRemaining', cardinality(hashes));
  END IF;
END;
$$;

-- 6) Harden channel attachment lifecycle while preserving rich media (0100)
ALTER FUNCTION ertad.channel_command(uuid, text, text, uuid, jsonb, text)
  RENAME TO channel_before_hardening_command;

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
  v_actor uuid;
  v_c ertad.channels;
  v_a ertad.channel_attachments;
  v_msg_removed boolean;
  v_res jsonb;
BEGIN
  IF op = 'attachment_download' THEN
    v_actor := ertad.review_identity(sid, token, false);
    SELECT * INTO v_c
    FROM ertad.channels
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR NOT ertad.channel_allowed(v_actor, v_c, 'channel.read') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Channel unavailable';
    END IF;
    SELECT * INTO v_a
    FROM ertad.channel_attachments
    WHERE organization_id = org
      AND channel_id = v_c.id
      AND id = (input->>'attachmentId')::uuid
      AND state = 'ready'
      AND expires_at > clock_timestamp();
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attachment unavailable';
    END IF;
    IF v_a.message_id IS NULL THEN
      IF v_a.uploader_id <> v_actor THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attachment unavailable';
      END IF;
    ELSE
      SELECT m.removed INTO v_msg_removed
      FROM ertad.channel_messages m
      WHERE m.organization_id = org AND m.channel_id = v_c.id AND m.id = v_a.message_id;
      IF COALESCE(v_msg_removed, false) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attachment unavailable';
      END IF;
    END IF;
    RETURN ertad.channel_before_hardening_command(sid, token, op, org, input, fingerprint);
  END IF;

  IF op = 'attachment_reserve' AND input ? 'key' THEN
    v_actor := ertad.review_identity(sid, token, false);
    SELECT * INTO v_c
    FROM ertad.channels
    WHERE organization_id = org AND id = (input->>'id')::uuid;
    IF NOT FOUND OR v_c.archived OR NOT ertad.channel_allowed(v_actor, v_c, 'channel.post') OR ertad.channel_restricted(v_actor, v_c) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Upload unavailable';
    END IF;
    SELECT * INTO v_a
    FROM ertad.channel_attachments
    WHERE organization_id = org
      AND channel_id = v_c.id
      AND uploader_id = v_actor
      AND request_key = (input->>'key')::uuid;
    IF FOUND THEN
      IF v_a.source_digest IS DISTINCT FROM input->>'sourceDigest'
         OR v_a.media_type IS DISTINCT FROM input->>'mediaType'
         OR v_a.state = 'purged' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0409', MESSAGE = 'Attachment retry conflict';
      END IF;
      IF v_a.state = 'ready' THEN
        RETURN jsonb_build_object(
          'data', jsonb_build_object('id', v_a.id, 'state', 'ready', 'mediaType', v_a.media_type),
          'audit', jsonb_build_object('actorId', v_actor, 'organizationId', org, 'channelId', v_c.id, 'attachmentId', v_a.id, 'operation', op, 'changed', false)
        );
      END IF;
    END IF;
  END IF;

  v_res := ertad.channel_before_hardening_command(sid, token, op, org, input, fingerprint);

  IF op IN ('remove', 'resolve') AND COALESCE((v_res->'audit'->>'changed')::boolean, false) THEN
    UPDATE ertad.channel_attachments a
    SET state = 'purged'
    FROM ertad.channel_messages m
    WHERE a.organization_id = org
      AND a.channel_id = (input->>'id')::uuid
      AND m.organization_id = a.organization_id
      AND m.channel_id = a.channel_id
      AND m.id = a.message_id
      AND m.removed
      AND a.state <> 'purged';
  END IF;

  RETURN v_res;
END;
$$;

REVOKE ALL ON FUNCTION ertad.channel_before_hardening_command(uuid, text, text, uuid, jsonb, text) FROM PUBLIC, ertad_app;
REVOKE ALL ON FUNCTION ertad.channel_command(uuid, text, text, uuid, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.channel_command(uuid, text, text, uuid, jsonb, text) TO ertad_app;

-- 7) Enforce decision_visible / work_visible on feed_command('promote') while preserving 0100 attachment metadata
ALTER FUNCTION ertad.feed_command(uuid, text, text, uuid, jsonb, text)
  RENAME TO feed_before_hardening_command;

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
  v_dec_id uuid;
  v_work_id uuid;
BEGIN
  IF op = 'promote' THEN
    v_actor := ertad.review_identity(sid, token, false);
    v_dec_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'decisionId', '')), '')::uuid;
    v_work_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'workId', '')), '')::uuid;
    IF v_dec_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM ertad.decisions d
      WHERE d.organization_id = org AND d.id = v_dec_id AND ertad.decision_visible(v_actor, d)
    ) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Decision unavailable';
    END IF;
    IF v_work_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM ertad.work_items w
      WHERE w.organization_id = org AND w.id = v_work_id AND ertad.work_visible(v_actor, w)
    ) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Work item unavailable';
    END IF;
  END IF;

  RETURN ertad.feed_before_hardening_command(sid, token, op, org, input, fingerprint);
END;
$$;

REVOKE ALL ON FUNCTION ertad.feed_before_hardening_command(uuid, text, text, uuid, jsonb, text) FROM PUBLIC, ertad_app;
REVOKE ALL ON FUNCTION ertad.feed_command(uuid, text, text, uuid, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.feed_command(uuid, text, text, uuid, jsonb, text) TO ertad_app;

-- 8) Invariant I3: Expiring identity disclosure grants + scoped member_directory_profile_360
CREATE TABLE IF NOT EXISTS ertad.member_identity_disclosure_grants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  target_member_id uuid NOT NULL,
  grantee_id uuid NOT NULL,
  proposer_id uuid NOT NULL,
  approver_id uuid,
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 500),
  status text NOT NULL CHECK (status IN ('pending', 'approved', 'rejected', 'revoked')),
  expires_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  decided_at timestamptz,
  CHECK (approver_id IS NULL OR (approver_id <> proposer_id AND approver_id <> grantee_id))
);

CREATE INDEX IF NOT EXISTS member_identity_disclosure_grants_lookup_idx
  ON ertad.member_identity_disclosure_grants (organization_id, target_member_id, grantee_id, status, expires_at);

REVOKE ALL ON TABLE ertad.member_identity_disclosure_grants FROM PUBLIC, ertad_app;

CREATE OR REPLACE FUNCTION ertad.member_has_identity_grant(
  actor uuid,
  org_id uuid,
  target_member_id uuid
) RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
  SELECT actor = target_member_id
    OR EXISTS (
      SELECT 1
      FROM ertad.member_identity_disclosure_grants g
      WHERE g.organization_id = org_id
        AND g.target_member_id = target_member_id
        AND g.grantee_id = actor
        AND g.status = 'approved'
        AND g.expires_at > clock_timestamp()
    );
$$;

REVOKE ALL ON FUNCTION ertad.member_has_identity_grant(uuid, uuid, uuid) FROM PUBLIC, ertad_app;

CREATE OR REPLACE FUNCTION ertad.member_directory_verification_summary(
  sid uuid,
  token text,
  org_id uuid,
  target_member_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  actor uuid;
  has_grant boolean := false;
  proof ertad.member_identity_proofs%ROWTYPE;
  docs_arr jsonb;
  log_arr jsonb;
  doc_count integer := 0;
  dev_count integer := 0;
  google_count integer := 0;
BEGIN
  actor := ertad.review_identity(sid, token, false);
  IF target_member_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM ertad.member_memberships(actor, org_id, target_member_id, NULL)
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Access denied';
  END IF;

  has_grant := ertad.member_has_identity_grant(actor, org_id, target_member_id);

  SELECT * INTO proof FROM ertad.member_identity_proofs WHERE member_id = target_member_id;
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  SELECT count(*)::integer INTO doc_count
  FROM ertad.member_verification_documents
  WHERE member_id = target_member_id;

  SELECT count(*)::integer INTO dev_count
  FROM ertad.mobile_device_bindings
  WHERE member_id = target_member_id AND status = 'active';

  SELECT count(*)::integer INTO google_count
  FROM ertad.member_google_accounts
  WHERE member_id = target_member_id;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', d.id,
        'documentKind', d.document_kind,
        'documentFingerprint', d.document_fingerprint,
        'issuingCountry', COALESCE(d.issuing_country, ''),
        'sodCscaVerified', d.sod_csca_verified,
        'livenessScore', d.liveness_score,
        'faceMatchScore', d.face_match_score,
        'portraitCipher', CASE WHEN has_grant THEN d.portrait_cipher ELSE NULL END,
        'selfieCipher', CASE WHEN has_grant THEN d.selfie_cipher ELSE NULL END,
        'documentNumberCipher', CASE WHEN has_grant THEN d.document_number_cipher ELSE NULL END,
        'personalNumberCipher', CASE WHEN has_grant THEN d.personal_number_cipher ELSE NULL END,
        'legalNameCipher', CASE WHEN has_grant THEN d.legal_name_cipher ELSE NULL END,
        'dateOfBirthCipher', CASE WHEN has_grant THEN d.date_of_birth_cipher ELSE NULL END,
        'createdAt', d.created_at
      )
      ORDER BY d.created_at DESC
    ),
    '[]'::jsonb
  )
  INTO docs_arr
  FROM (
    SELECT
      id, document_kind, document_fingerprint, issuing_country,
      sod_csca_verified, liveness_score, face_match_score,
      portrait_cipher, selfie_cipher, document_number_cipher,
      personal_number_cipher, legal_name_cipher, date_of_birth_cipher,
      created_at
    FROM ertad.member_verification_documents
    WHERE member_id = target_member_id
    ORDER BY created_at DESC
    LIMIT 10
  ) d;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', s.id,
        'sessionKind', s.session_kind,
        'status', s.status,
        'sodCscaVerified', s.sod_csca_verified,
        'livenessScore', s.liveness_score,
        'faceMatchScore', s.face_match_score,
        'createdAt', s.created_at
      )
      ORDER BY s.created_at DESC
    ),
    '[]'::jsonb
  )
  INTO log_arr
  FROM (
    SELECT id, session_kind, status, sod_csca_verified, liveness_score, face_match_score, created_at
    FROM ertad.biometric_verification_sessions
    WHERE member_id = target_member_id
      AND status <> 'purged'
    ORDER BY created_at DESC
    LIMIT 15
  ) s;

  RETURN jsonb_build_object(
    'identityDisclosureGranted', has_grant,
    'assuranceLevel', COALESCE(proof.assurance_level, 'google_scoped'),
    'citizenshipCountry', COALESCE(proof.citizenship_country, ''),
    'sodCscaVerified', COALESCE(proof.sod_csca_verified, false),
    'livenessScore', proof.liveness_score,
    'faceMatchScore', proof.face_match_score,
    'verifiedAt', proof.verified_at,
    'portraitCipher', CASE WHEN has_grant THEN proof.portrait_cipher ELSE NULL END,
    'documentCount', doc_count,
    'activeDeviceCount', dev_count,
    'linkedGoogleCount', CASE WHEN google_count > 0 THEN google_count WHEN proof.google_sub_hash IS NOT NULL THEN 1 ELSE 0 END,
    'documents', docs_arr,
    'verificationLog', log_arr
  );
END;
$$;

REVOKE ALL ON FUNCTION ertad.member_directory_verification_summary(uuid, text, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.member_directory_verification_summary(uuid, text, uuid, uuid) TO ertad_app;

CREATE OR REPLACE FUNCTION ertad.member_directory_profile_360(
  sid uuid,
  token text,
  org_id uuid,
  target_member_id uuid
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  actor uuid;
  has_grant boolean := false;
  anon_code text := '';
  contact ertad.member_contact_profiles%ROWTYPE;
  web_email text := '';
  has_web boolean := false;
  google_arr jsonb := '[]'::jsonb;
  devices_arr jsonb := '[]'::jsonb;
  activity_arr jsonb := '[]'::jsonb;
BEGIN
  actor := ertad.review_identity(sid, token, false);
  IF target_member_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM ertad.member_memberships(actor, org_id, target_member_id, NULL)
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Access denied';
  END IF;

  has_grant := ertad.member_has_identity_grant(actor, org_id, target_member_id);
  anon_code := ertad.member_anon_code(org_id, target_member_id);

  SELECT
    (mu.web_account_id IS NOT NULL),
    CASE WHEN has_grant THEN COALESCE(au.email, '') ELSE '' END
  INTO has_web, web_email
  FROM ertad.member_users mu
  LEFT JOIN ertad.admin_users au ON au.id = mu.web_account_id
  WHERE mu.id = target_member_id;

  SELECT * INTO contact
  FROM ertad.member_contact_profiles
  WHERE member_id = target_member_id;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'emailHint', a.email_hint,
        'isPrimary', a.is_primary,
        'linkedAt', a.linked_at
      )
      ORDER BY a.is_primary DESC, a.linked_at ASC
    ),
    '[]'::jsonb
  )
  INTO google_arr
  FROM ertad.member_google_accounts a
  WHERE a.member_id = target_member_id;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', d.id,
        'deviceId', CASE WHEN has_grant THEN d.device_id ELSE left(d.device_id, 6) || '...' END,
        'platform', d.platform,
        'appId', d.app_id,
        'verdict', d.attestation_verdict,
        'status', d.status,
        'lastAttestedAt', d.last_attested_at,
        'createdAt', d.created_at
      )
      ORDER BY d.created_at DESC
    ),
    '[]'::jsonb
  )
  INTO devices_arr
  FROM (
    SELECT id, device_id, platform, app_id, attestation_verdict, status, last_attested_at, created_at
    FROM ertad.mobile_device_bindings
    WHERE member_id = target_member_id
    ORDER BY created_at DESC
    LIMIT 10
  ) d;

  WITH combined AS (
    SELECT
      'ver:' || s.id::text AS id,
      'verification'::text AS category,
      CASE
        WHEN s.session_kind = 'reauth' THEN 'selfie_reauth'
        ELSE 'eid_verification'
      END AS action,
      s.status::text AS status,
      CASE
        WHEN s.face_match_score IS NOT NULL THEN
          'face=' || round((s.face_match_score * 100)::numeric)::text || '%' ||
          CASE WHEN s.liveness_score IS NOT NULL THEN ' · liveness=' || round((s.liveness_score * 100)::numeric)::text || '%' ELSE '' END
        ELSE ''
      END AS summary,
      s.created_at AS occurred_at
    FROM ertad.biometric_verification_sessions s
    WHERE s.member_id = target_member_id
      AND s.status <> 'purged'

    UNION ALL

    SELECT
      'work:' || we.work_id::text || ':' || we.version::text AS id,
      'work'::text AS category,
      we.action::text AS action,
      'recorded'::text AS status,
      COALESCE(wi.title, '') || CASE WHEN we.note <> '' THEN ' — ' || left(we.note, 120) ELSE '' END AS summary,
      we.created_at AS occurred_at
    FROM ertad.work_events we
    JOIN ertad.work_items wi
      ON wi.organization_id = we.organization_id AND wi.id = we.work_id
    WHERE we.organization_id = org_id
      AND (we.actor_id = target_member_id OR we.subject_id = target_member_id)
      AND ertad.work_visible(actor, wi)

    UNION ALL

    SELECT
      'pts:' || ce.id::text AS id,
      'points'::text AS category,
      ce.kind || ':' || ce.category AS action,
      CASE WHEN ce.points >= 0 THEN '+' || ce.points::text ELSE ce.points::text END AS status,
      COALESCE(NULLIF(left(ce.reason, 120), ''), ce.category) AS summary,
      ce.earned_on::timestamptz AS occurred_at
    FROM ertad.contribution_entries ce
    WHERE ce.organization_id = org_id
      AND ce.user_id = target_member_id
      AND ertad.review_has_scope(actor, org_id, ce.unit_id, 'contribution.read')

    UNION ALL

    SELECT
      'aud:' || al.id::text AS id,
      'audit'::text AS category,
      al.event_type::text AS action,
      'logged'::text AS status,
      COALESCE(al.payload::jsonb->>'reason', al.payload::jsonb->>'operation', al.event_type) AS summary,
      al.created_at::timestamptz AS occurred_at
    FROM ertad.audit_log al
    WHERE (al.payload::jsonb->>'targetMemberId' = target_member_id::text
           OR al.payload::jsonb->>'memberId' = target_member_id::text)
      AND (al.payload::jsonb->>'organizationId' IS NULL OR al.payload::jsonb->>'organizationId' = org_id::text)
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', c.id,
        'category', c.category,
        'action', c.action,
        'status', c.status,
        'summary', c.summary,
        'occurredAt', c.occurred_at
      )
      ORDER BY c.occurred_at DESC
    ),
    '[]'::jsonb
  )
  INTO activity_arr
  FROM (
    SELECT * FROM combined
    ORDER BY occurred_at DESC
    LIMIT 40
  ) c;

  RETURN jsonb_build_object(
    'identityDisclosureGranted', has_grant,
    'anonCode', COALESCE(anon_code, ''),
    'hasWebAccount', COALESCE(has_web, false),
    'webEmail', COALESCE(web_email, ''),
    'hasPhone', (contact.phone_cipher IS NOT NULL),
    'phoneCipher', CASE WHEN has_grant THEN contact.phone_cipher ELSE NULL END,
    'phoneHint', COALESCE(contact.phone_hint, ''),
    'phoneUpdatedAt', contact.updated_at,
    'linkedGoogleAccounts', google_arr,
    'devices', devices_arr,
    'activityLog', activity_arr
  );
END;
$$;

REVOKE ALL ON FUNCTION ertad.member_directory_profile_360(uuid, text, uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.member_directory_profile_360(uuid, text, uuid, uuid) TO ertad_app;
