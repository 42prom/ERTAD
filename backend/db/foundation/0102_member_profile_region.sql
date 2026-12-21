-- Migration 0102: Persist member's chosen origin/profile region on ertad.member_contact_profiles
-- and extend ertad.mobile_profile_command with op = 'set_region' + 'regionCode' field.

ALTER TABLE ertad.member_contact_profiles
  ADD COLUMN IF NOT EXISTS region_code text NOT NULL DEFAULT '' CHECK (length(region_code) <= 32);

CREATE OR REPLACE FUNCTION ertad.mobile_profile_command(
  sid uuid,
  token text,
  op text,
  input jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  actor uuid;
  proof ertad.member_identity_proofs%ROWTYPE;
  contact ertad.member_contact_profiles%ROWTYPE;
  clear_phone boolean;
  clear_region boolean;
  p_cipher text;
  p_hint text;
  r_code text;
  devices_arr jsonb;
  history_arr jsonb;
  accounts_arr jsonb;
  stats_obj jsonb;
  docs_count integer := 0;
BEGIN
  IF op IS NULL OR op NOT IN ('get', 'set_phone', 'set_region') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid profile command';
  END IF;

  actor := ertad.review_identity(sid, token, false);

  IF op = 'set_phone' THEN
    clear_phone := COALESCE((input->>'clear')::boolean, false);
    IF clear_phone THEN
      INSERT INTO ertad.member_contact_profiles (member_id, phone_cipher, phone_hint, updated_at)
      VALUES (actor, NULL, '', pg_catalog.clock_timestamp())
      ON CONFLICT (member_id) DO UPDATE
        SET phone_cipher = NULL,
            phone_hint = '',
            updated_at = pg_catalog.clock_timestamp();
    ELSE
      p_cipher := NULLIF(pg_catalog.btrim(COALESCE(input->>'phoneCipher', '')), '');
      p_hint := pg_catalog.left(pg_catalog.btrim(COALESCE(input->>'phoneHint', '')), 40);
      IF p_cipher IS NULL OR p_hint = '' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Encrypted phone payload required';
      END IF;
      INSERT INTO ertad.member_contact_profiles (member_id, phone_cipher, phone_hint, updated_at)
      VALUES (actor, p_cipher, p_hint, pg_catalog.clock_timestamp())
      ON CONFLICT (member_id) DO UPDATE
        SET phone_cipher = EXCLUDED.phone_cipher,
            phone_hint = EXCLUDED.phone_hint,
            updated_at = pg_catalog.clock_timestamp();
    END IF;
  ELSIF op = 'set_region' THEN
    clear_region := COALESCE((input->>'clear')::boolean, false);
    r_code := pg_catalog.upper(pg_catalog.btrim(COALESCE(input->>'regionCode', '')));
    IF clear_region OR r_code = '' THEN
      INSERT INTO ertad.member_contact_profiles (member_id, region_code, updated_at)
      VALUES (actor, '', pg_catalog.clock_timestamp())
      ON CONFLICT (member_id) DO UPDATE
        SET region_code = '',
            updated_at = pg_catalog.clock_timestamp();
    ELSE
      IF r_code !~ '^[A-Z0-9_-]{2,32}$' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid region code';
      END IF;
      INSERT INTO ertad.member_contact_profiles (member_id, region_code, updated_at)
      VALUES (actor, r_code, pg_catalog.clock_timestamp())
      ON CONFLICT (member_id) DO UPDATE
        SET region_code = EXCLUDED.region_code,
            updated_at = pg_catalog.clock_timestamp();
    END IF;
  END IF;

  SELECT * INTO proof FROM ertad.member_identity_proofs WHERE member_id = actor;
  SELECT * INTO contact FROM ertad.member_contact_profiles WHERE member_id = actor;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', d.id,
        'deviceId', d.device_id,
        'deviceIdShort', pg_catalog.right(d.device_id, 8),
        'platform', d.platform,
        'status', d.status,
        'verdict', d.attestation_verdict,
        'createdAt', d.created_at,
        'lastAttestedAt', d.last_attested_at,
        'lastSeenAt', d.last_attested_at
      )
      ORDER BY d.last_attested_at DESC
    ),
    '[]'::jsonb
  )
  INTO devices_arr
  FROM (
    SELECT id, device_id, platform, status, attestation_verdict, created_at, last_attested_at
    FROM ertad.mobile_device_bindings
    WHERE member_id = actor
    ORDER BY last_attested_at DESC
    LIMIT 10
  ) d;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', s.id,
        'kind', s.session_kind,
        'sessionKind', s.session_kind,
        'status', s.status,
        'passed', (s.status = 'passed'),
        'sodCscaVerified', s.sod_csca_verified,
        'livenessScore', s.liveness_score,
        'faceMatchScore', s.face_match_score,
        'createdAt', s.created_at
      )
      ORDER BY s.created_at DESC
    ),
    '[]'::jsonb
  )
  INTO history_arr
  FROM (
    SELECT id, session_kind, status, sod_csca_verified, liveness_score, face_match_score, created_at
    FROM ertad.biometric_verification_sessions
    WHERE member_id = actor
      AND status <> 'purged'
    ORDER BY created_at DESC
    LIMIT 15
  ) s;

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
  INTO accounts_arr
  FROM ertad.member_google_accounts a
  WHERE a.member_id = actor;

  SELECT count(*)::integer INTO docs_count
  FROM ertad.member_verification_documents
  WHERE member_id = actor;

  stats_obj := jsonb_build_object(
    'pointsBalance', COALESCE((SELECT sum(points)::integer FROM ertad.contribution_entries WHERE user_id = actor), 0),
    'tasksCompleted', (SELECT count(*)::integer FROM ertad.work_assignments WHERE user_id = actor AND status = 'verified'),
    'votesCast', (
      (SELECT count(*)::integer FROM ertad.decision_named_votes WHERE user_id = actor)
      + (SELECT count(*)::integer FROM ertad.decision_anonymous_participation WHERE user_id = actor)
      + (SELECT count(*)::integer FROM ertad.decision_survey_responses WHERE user_id = actor)
    ),
    'referralsCount', (SELECT count(*)::integer FROM ertad.member_referrals WHERE referrer_id = actor)
  );

  RETURN jsonb_build_object(
    'assuranceLevel', COALESCE(proof.assurance_level, 'google_scoped'),
    'permanentVerification', (proof.assurance_level = 'biometric_verified'),
    'sodCscaVerified', COALESCE(proof.sod_csca_verified, false),
    'citizenshipCountry', COALESCE(proof.citizenship_country, ''),
    'hasStoredTemplate', (proof.biometric_template_cipher IS NOT NULL),
    'hasPortrait', (proof.portrait_cipher IS NOT NULL),
    'documentsCount', docs_count,
    'googleLinked', (proof.google_sub_hash IS NOT NULL OR jsonb_array_length(accounts_arr) > 0),
    'linkedGoogleAccounts', accounts_arr,
    'verifiedAt', proof.verified_at,
    'hasPhone', (contact.phone_cipher IS NOT NULL),
    'phoneHint', COALESCE(contact.phone_hint, ''),
    'phoneUpdatedAt', contact.updated_at,
    'regionCode', COALESCE(contact.region_code, ''),
    'devices', devices_arr,
    'verificationHistory', history_arr,
    'identityStats', stats_obj
  );
END;
$$;

REVOKE ALL ON FUNCTION ertad.mobile_profile_command(uuid, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.mobile_profile_command(uuid, text, text, jsonb) TO ertad_app;
