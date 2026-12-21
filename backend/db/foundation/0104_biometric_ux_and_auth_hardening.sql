-- 0104_biometric_ux_and_auth_hardening.sql
-- Aligns mobile biometric step-up UX with Zero Trust requirements:
-- 1) Extends mobile biometric step-up window (complete_biometric / verify_reauth)
--    from 15 minutes to 60 minutes (capped by absolute_expires_at). Web Admin
--    step-up windows (5/15 min) and untrusted-device needsSelfieReauth remain unchanged.
-- 2) Allows routine member participation ops on already biometric-verified mobile
--    sessions without forcing a repeated 428 selfie prompt on every tap, while keeping:
--      - 403 BIOMETRIC_VERIFICATION_REQUIRED for unverified mobile users
--      - P0428 step-up for Web Admin sessions
--      - P0428 step-up for manager/governance work mutations (create/delegate/verify/etc.)
--      - P0428 step-up for all Decisions/Polls/Elections mutations (vote/create/publish/etc.)

CREATE OR REPLACE FUNCTION ertad.mobile_m4_command(sid uuid, token text, op text, input jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  actor uuid;
  pol ertad.verification_infrastructure_policies%ROWTYPE;
  proof ertad.member_identity_proofs%ROWTYPE;
  chal ertad.mobile_attestation_challenges%ROWTYPE;
  binding ertad.mobile_device_bindings%ROWTYPE;
  ref_row ertad.member_referrals%ROWTYPE;
  l2_member uuid;
  nonce_val text;
  dev_id text;
  plat text;
  verdict_val text;
  counter_val bigint;
  app_id_val text;
  key_hash_val text;
  live_score numeric(4,3);
  match_score numeric(4,3);
  sod_ok boolean;
  country_val text;
  uniq_hash text;
  doc_kind text;
  doc_fp text;
  tmpl_cipher text;
  tmpl_digest text;
  port_cipher text;
  emb_cipher text;
  bsess_id uuid;
  active_device_count integer := 0;
  device_trusted boolean := true;
  needs_selfie_reauth boolean := false;
  sub_hash text;
  e_hint text;
  make_prim boolean;
  acc_id uuid;
  g_count integer := 0;
  has_web_login boolean := false;
  primary_hash text;
  kind_val text;
  docs_count integer := 0;
  accounts_arr jsonb;
BEGIN
  IF op IS NULL OR op NOT IN (
    'status',
    'issue_challenge',
    'verify_attestation',
    'bind_google',
    'remove_google',
    'set_primary_google',
    'get_reauth_reference',
    'list_peer_embeddings',
    'record_failed_attempt',
    'complete_biometric',
    'verify_reauth'
  ) THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid M4 mobile command';
  END IF;

  actor := ertad.review_identity(sid, token, false);
  SELECT * INTO pol FROM ertad.verification_infrastructure_policies WHERE id = 1;

  IF op = 'status' THEN
    PERFORM ertad.purge_expired_biometric_sessions();
    SELECT * INTO proof FROM ertad.member_identity_proofs WHERE member_id = actor;
    dev_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'deviceId', '')), '');
    SELECT count(*)::integer INTO active_device_count
    FROM ertad.mobile_device_bindings
    WHERE member_id = actor AND status = 'active';

    IF dev_id IS NULL THEN
      device_trusted := true;
    ELSIF EXISTS (
      SELECT 1
      FROM ertad.mobile_device_bindings
      WHERE member_id = actor AND device_id = dev_id AND status = 'active'
    ) THEN
      device_trusted := true;
    ELSIF active_device_count = 0 AND proof.assurance_level = 'biometric_verified' THEN
      device_trusted := true;
    ELSE
      device_trusted := false;
    END IF;

    needs_selfie_reauth := (
      proof.assurance_level = 'biometric_verified'
      AND proof.biometric_template_cipher IS NOT NULL
      AND NOT device_trusted
    );

    RETURN jsonb_build_object(
      'authProfile', pol.auth_profile,
      'requireDeviceAttestation', pol.require_device_attestation,
      'requireNfc', pol.require_nfc,
      'requireGeorgianCitizen', pol.require_georgian_citizen,
      'assuranceLevel', COALESCE(proof.assurance_level, 'google_scoped'),
      'sodCscaVerified', COALESCE(proof.sod_csca_verified, false),
      'hasStoredTemplate', (proof.biometric_template_cipher IS NOT NULL),
      'hasPortrait', (proof.portrait_cipher IS NOT NULL),
      'verifiedAt', proof.verified_at,
      'biometricTtlSeconds', pol.biometric_ttl_seconds,
      'deviceTrusted', device_trusted,
      'needsSelfieReauth', needs_selfie_reauth,
      'activeDeviceCount', active_device_count,
      'permanentVerification', (proof.assurance_level = 'biometric_verified')
    );
  END IF;

  IF op = 'issue_challenge' THEN
    nonce_val := input->>'nonce';
    plat := input->>'platform';
    INSERT INTO ertad.mobile_attestation_challenges (nonce, member_id, platform, expires_at)
    VALUES (nonce_val, actor, plat, pg_catalog.clock_timestamp() + interval '5 minutes');
    RETURN jsonb_build_object('nonce', nonce_val, 'expiresInSeconds', 300);
  END IF;

  IF op = 'verify_attestation' THEN
    nonce_val := input->>'nonce';
    dev_id := input->>'deviceId';
    plat := input->>'platform';
    verdict_val := input->>'verdict';
    counter_val := COALESCE((input->>'counter')::bigint, 0);

    SELECT * INTO chal
    FROM ertad.mobile_attestation_challenges
    WHERE nonce = nonce_val AND member_id = actor AND platform = plat
    FOR UPDATE;

    IF NOT FOUND OR chal.consumed_at IS NOT NULL OR chal.expires_at <= pg_catalog.clock_timestamp() THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Attestation challenge invalid or expired';
    END IF;

    UPDATE ertad.mobile_attestation_challenges
    SET consumed_at = pg_catalog.clock_timestamp()
    WHERE nonce = nonce_val;

    SELECT * INTO binding
    FROM ertad.mobile_device_bindings
    WHERE member_id = actor AND device_id = dev_id
    FOR UPDATE;

    IF FOUND AND binding.status <> 'active' THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Device binding is held or revoked';
    END IF;

    IF FOUND AND counter_val < binding.attestation_counter THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Stale attestation counter';
    END IF;

    INSERT INTO ertad.mobile_device_bindings (
      member_id, device_id, platform, app_id, key_id_hash, attestation_verdict, attestation_counter, last_attested_at
    ) VALUES (
      actor, dev_id, plat, input->>'appId', input->>'keyIdHash', verdict_val, counter_val, pg_catalog.clock_timestamp()
    )
    ON CONFLICT (member_id, device_id) DO UPDATE
      SET app_id = EXCLUDED.app_id,
          key_id_hash = EXCLUDED.key_id_hash,
          attestation_verdict = EXCLUDED.attestation_verdict,
          attestation_counter = EXCLUDED.attestation_counter,
          last_attested_at = pg_catalog.clock_timestamp()
    RETURNING * INTO binding;

    RETURN jsonb_build_object('bindingId', binding.id, 'status', binding.status, 'verdict', binding.attestation_verdict);
  END IF;

  IF op = 'bind_google' THEN
    sub_hash := NULLIF(pg_catalog.btrim(COALESCE(input->>'googleSubHash', '')), '');
    e_hint := pg_catalog.left(pg_catalog.btrim(COALESCE(input->>'emailHint', '')), 120);
    make_prim := COALESCE((input->>'makePrimary')::boolean, false);

    IF sub_hash IS NULL OR sub_hash !~ '^[a-f0-9]{64}$' THEN
      RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Valid googleSubHash required';
    END IF;

    IF EXISTS (
      SELECT 1 FROM ertad.member_google_accounts
      WHERE google_sub_hash = sub_hash AND member_id <> actor
    ) OR EXISTS (
      SELECT 1 FROM ertad.member_identity_proofs
      WHERE google_sub_hash = sub_hash AND member_id <> actor
    ) THEN
      RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Google account already linked to another member';
    END IF;

    IF EXISTS (
      SELECT 1 FROM ertad.member_google_accounts
      WHERE member_id = actor AND google_sub_hash = sub_hash
    ) THEN
      IF e_hint <> '' THEN
        UPDATE ertad.member_google_accounts
        SET email_hint = e_hint
        WHERE member_id = actor AND google_sub_hash = sub_hash;
      END IF;
      IF make_prim THEN
        UPDATE ertad.member_google_accounts
        SET is_primary = (google_sub_hash = sub_hash)
        WHERE member_id = actor;
      END IF;
    ELSE
      SELECT count(*)::integer INTO g_count
      FROM ertad.member_google_accounts
      WHERE member_id = actor;

      IF g_count >= 3 THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Maximum linked Google accounts reached';
      END IF;

      IF g_count = 0 OR make_prim THEN
        UPDATE ertad.member_google_accounts
        SET is_primary = false
        WHERE member_id = actor AND is_primary = true;
      END IF;

      INSERT INTO ertad.member_google_accounts (member_id, google_sub_hash, email_hint, is_primary)
      VALUES (actor, sub_hash, e_hint, (g_count = 0 OR make_prim));
    END IF;

    SELECT google_sub_hash INTO primary_hash
    FROM ertad.member_google_accounts
    WHERE member_id = actor
    ORDER BY is_primary DESC, linked_at ASC
    LIMIT 1;

    INSERT INTO ertad.member_identity_proofs (member_id, google_sub_hash, assurance_level, updated_at)
    VALUES (actor, primary_hash, 'google_scoped', pg_catalog.clock_timestamp())
    ON CONFLICT (member_id) DO UPDATE
      SET google_sub_hash = EXCLUDED.google_sub_hash,
          updated_at = pg_catalog.clock_timestamp()
    RETURNING * INTO proof;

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

    RETURN jsonb_build_object(
      'assuranceLevel', proof.assurance_level,
      'linkedGoogleAccounts', accounts_arr
    );
  END IF;

  IF op = 'remove_google' THEN
    acc_id := (input->>'accountId')::uuid;
    IF NOT EXISTS (
      SELECT 1 FROM ertad.member_google_accounts
      WHERE id = acc_id AND member_id = actor
    ) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Google account unavailable';
    END IF;

    SELECT count(*)::integer INTO g_count
    FROM ertad.member_google_accounts
    WHERE member_id = actor;

    SELECT (web_account_id IS NOT NULL) INTO has_web_login
    FROM ertad.member_users
    WHERE id = actor;

    IF g_count <= 1 AND NOT COALESCE(has_web_login, false) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Cannot remove last login method';
    END IF;

    DELETE FROM ertad.member_google_accounts
    WHERE id = acc_id AND member_id = actor;

    SELECT google_sub_hash INTO primary_hash
    FROM ertad.member_google_accounts
    WHERE member_id = actor
    ORDER BY is_primary DESC, linked_at ASC
    LIMIT 1;

    IF primary_hash IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM ertad.member_google_accounts WHERE member_id = actor AND is_primary = true
    ) THEN
      UPDATE ertad.member_google_accounts
      SET is_primary = true
      WHERE member_id = actor AND google_sub_hash = primary_hash;
    END IF;

    UPDATE ertad.member_identity_proofs
    SET google_sub_hash = primary_hash,
        updated_at = pg_catalog.clock_timestamp()
    WHERE member_id = actor
    RETURNING * INTO proof;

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

    RETURN jsonb_build_object(
      'assuranceLevel', COALESCE(proof.assurance_level, 'google_scoped'),
      'linkedGoogleAccounts', accounts_arr
    );
  END IF;

  IF op = 'set_primary_google' THEN
    acc_id := (input->>'accountId')::uuid;
    SELECT google_sub_hash INTO primary_hash
    FROM ertad.member_google_accounts
    WHERE id = acc_id AND member_id = actor;

    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Google account unavailable';
    END IF;

    UPDATE ertad.member_google_accounts
    SET is_primary = (id = acc_id)
    WHERE member_id = actor;

    UPDATE ertad.member_identity_proofs
    SET google_sub_hash = primary_hash,
        updated_at = pg_catalog.clock_timestamp()
    WHERE member_id = actor
    RETURNING * INTO proof;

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

    RETURN jsonb_build_object(
      'assuranceLevel', COALESCE(proof.assurance_level, 'google_scoped'),
      'linkedGoogleAccounts', accounts_arr
    );
  END IF;

  IF op = 'get_reauth_reference' THEN
    SELECT * INTO proof FROM ertad.member_identity_proofs WHERE member_id = actor;
    RETURN jsonb_build_object(
      'portraitCipher', proof.portrait_cipher,
      'faceEmbeddingCipher', proof.face_embedding_cipher,
      'hasPortrait', (proof.portrait_cipher IS NOT NULL),
      'hasFaceEmbedding', (proof.face_embedding_cipher IS NOT NULL)
    );
  END IF;

  IF op = 'list_peer_embeddings' THEN
    RETURN COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'memberId', p.member_id,
            'faceEmbeddingCipher', p.face_embedding_cipher
          )
        )
        FROM ertad.member_identity_proofs p
        WHERE p.member_id <> actor
          AND p.assurance_level = 'biometric_verified'
          AND p.face_embedding_cipher IS NOT NULL
      ),
      '[]'::jsonb
    );
  END IF;

  IF op = 'record_failed_attempt' THEN
    kind_val := CASE WHEN COALESCE(input->>'sessionKind', '') = 'reauth' THEN 'reauth' ELSE 'enrollment' END;
    live_score := (input->>'livenessScore')::numeric(4,3);
    match_score := (input->>'faceMatchScore')::numeric(4,3);
    dev_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'deviceId', '')), '');
    IF dev_id IS NOT NULL THEN
      SELECT * INTO binding
      FROM ertad.mobile_device_bindings
      WHERE member_id = actor AND device_id = dev_id;
    END IF;

    INSERT INTO ertad.biometric_verification_sessions (
      member_id, device_binding_id, status, session_kind, sod_csca_verified,
      liveness_score, face_match_score, expires_at
    ) VALUES (
      actor, binding.id, 'failed', kind_val, false,
      live_score, match_score,
      pg_catalog.clock_timestamp() + interval '30 days'
    )
    RETURNING id INTO bsess_id;

    RETURN jsonb_build_object('recorded', true, 'sessionId', bsess_id);
  END IF;

  IF op = 'verify_reauth' THEN
    SELECT * INTO proof FROM ertad.member_identity_proofs WHERE member_id = actor;
    IF NOT FOUND OR proof.assurance_level <> 'biometric_verified' OR proof.biometric_template_cipher IS NULL THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Stored biometric template required';
    END IF;

    live_score := (input->>'livenessScore')::numeric(4,3);
    match_score := (input->>'faceMatchScore')::numeric(4,3);
    IF live_score < pol.liveness_min_score OR match_score < pol.face_match_min_score THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Biometric re-authentication threshold not met';
    END IF;

    dev_id := NULLIF(pg_catalog.btrim(COALESCE(input->>'deviceId', '')), '');
    IF dev_id IS NOT NULL THEN
      plat := CASE WHEN COALESCE(input->>'platform', '') IN ('android', 'ios') THEN input->>'platform' ELSE 'android' END;
      app_id_val := COALESCE(NULLIF(pg_catalog.btrim(COALESCE(input->>'appId', '')), ''), 'ge.ertad.mobile');
      key_hash_val := NULLIF(pg_catalog.btrim(COALESCE(input->>'keyIdHash', '')), '');
      IF key_hash_val IS NULL OR key_hash_val !~ '^[a-f0-9]{64}$' THEN
        key_hash_val := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(dev_id, 'UTF8')), 'hex');
      END IF;
      verdict_val := CASE WHEN COALESCE(input->>'verdict', '') IN ('strong', 'basic', 'unverified') THEN input->>'verdict' ELSE 'strong' END;
      counter_val := GREATEST(0, COALESCE((input->>'counter')::bigint, 0));

      SELECT * INTO binding
      FROM ertad.mobile_device_bindings
      WHERE member_id = actor AND device_id = dev_id
      FOR UPDATE;

      IF FOUND AND binding.status <> 'active' THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Device binding is held or revoked';
      END IF;

      INSERT INTO ertad.mobile_device_bindings (
        member_id, device_id, platform, app_id, key_id_hash, attestation_verdict, attestation_counter, last_attested_at
      ) VALUES (
        actor, dev_id, plat, app_id_val, key_hash_val, verdict_val, counter_val, pg_catalog.clock_timestamp()
      )
      ON CONFLICT (member_id, device_id) DO UPDATE
        SET platform = EXCLUDED.platform,
            app_id = EXCLUDED.app_id,
            key_id_hash = EXCLUDED.key_id_hash,
            attestation_verdict = EXCLUDED.attestation_verdict,
            attestation_counter = GREATEST(ertad.mobile_device_bindings.attestation_counter, EXCLUDED.attestation_counter),
            last_attested_at = pg_catalog.clock_timestamp()
      RETURNING * INTO binding;
    END IF;

    INSERT INTO ertad.biometric_verification_sessions (
      member_id, device_binding_id, status, session_kind, sod_csca_verified,
      liveness_score, face_match_score, expires_at
    ) VALUES (
      actor, binding.id, 'passed', 'reauth', proof.sod_csca_verified,
      live_score, match_score,
      pg_catalog.clock_timestamp() + interval '3650 days'
    )
    RETURNING id INTO bsess_id;

    UPDATE ertad.member_identity_proofs
    SET updated_at = pg_catalog.clock_timestamp(),
        expires_at = NULL
    WHERE member_id = actor;

    UPDATE ertad.admin_sessions
    SET step_up_expires_at = LEAST(absolute_expires_at, pg_catalog.clock_timestamp() + interval '60 minutes')
    WHERE id = sid AND revoked_at IS NULL;

    RETURN jsonb_build_object(
      'reauthenticated', true,
      'sessionId', bsess_id,
      'assuranceLevel', proof.assurance_level,
      'templateVersion', proof.biometric_template_version,
      'verifiedAt', proof.verified_at,
      'deviceTrusted', true
    );
  END IF;

  IF op = 'complete_biometric' THEN
    PERFORM ertad.purge_expired_biometric_sessions();

    IF pol.require_device_attestation THEN
      dev_id := NULLIF(input->>'deviceId', '');
      IF dev_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Active device attestation required';
      END IF;
      SELECT * INTO binding
      FROM ertad.mobile_device_bindings
      WHERE member_id = actor AND device_id = dev_id AND status = 'active' AND attestation_verdict IN ('strong', 'basic');
      IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Active device attestation required';
      END IF;
    END IF;

    sod_ok := COALESCE((input->>'sodCscaVerified')::boolean, false);
    country_val := pg_catalog.upper(pg_catalog.btrim(COALESCE(input->>'citizenshipCountry', '')));
    live_score := (input->>'livenessScore')::numeric(4,3);
    match_score := (input->>'faceMatchScore')::numeric(4,3);
    uniq_hash := input->>'personUniquenessHash';
    doc_kind := CASE WHEN COALESCE(input->>'documentKind', '') IN ('eid_card', 'passport', 'other') THEN input->>'documentKind' ELSE 'eid_card' END;
    doc_fp := NULLIF(pg_catalog.btrim(COALESCE(input->>'documentFingerprint', '')), '');
    IF doc_fp IS NULL OR doc_fp !~ '^[a-f0-9]{64}$' THEN
      doc_fp := uniq_hash;
    END IF;
    tmpl_cipher := NULLIF(pg_catalog.btrim(COALESCE(input->>'biometricTemplateCipher', '')), '');
    tmpl_digest := NULLIF(pg_catalog.btrim(COALESCE(input->>'biometricTemplateDigest', '')), '');
    port_cipher := NULLIF(pg_catalog.btrim(COALESCE(input->>'portraitCipher', '')), '');
    emb_cipher := NULLIF(pg_catalog.btrim(COALESCE(input->>'faceEmbeddingCipher', '')), '');

    IF pol.require_nfc AND NOT sod_ok THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Valid eID NFC SOD/CSCA signature required';
    END IF;
    IF pol.require_georgian_citizen AND country_val NOT IN ('GE', 'GEO') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Georgian citizenship required by verification policy';
    END IF;
    IF live_score < pol.liveness_min_score OR match_score < pol.face_match_min_score THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Biometric threshold not met';
    END IF;

    IF EXISTS (
      SELECT 1 FROM ertad.member_identity_proofs
      WHERE person_uniqueness_hash = uniq_hash AND member_id <> actor
    ) THEN
      RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'Duplicate person uniqueness proof';
    END IF;

    INSERT INTO ertad.biometric_verification_sessions (
      member_id, device_binding_id, status, session_kind, sod_csca_verified,
      liveness_score, face_match_score, expires_at
    ) VALUES (
      actor, binding.id, 'passed', 'enrollment', sod_ok, live_score, match_score,
      pg_catalog.clock_timestamp() + interval '3650 days'
    )
    RETURNING id INTO bsess_id;

    INSERT INTO ertad.member_verification_documents (
      member_id, session_id, document_kind, document_fingerprint,
      issuing_country, sod_csca_verified, liveness_score, face_match_score, portrait_cipher
    ) VALUES (
      actor, bsess_id, doc_kind, doc_fp,
      country_val, sod_ok, live_score, match_score, port_cipher
    );

    INSERT INTO ertad.member_identity_proofs (
      member_id, person_uniqueness_hash, assurance_level, citizenship_country,
      sod_csca_verified, liveness_score, face_match_score,
      biometric_template_cipher, biometric_template_digest, portrait_cipher, face_embedding_cipher,
      verified_at, expires_at, updated_at
    ) VALUES (
      actor, uniq_hash, 'biometric_verified', country_val,
      sod_ok, live_score, match_score,
      tmpl_cipher, tmpl_digest, port_cipher, emb_cipher,
      pg_catalog.clock_timestamp(), NULL, pg_catalog.clock_timestamp()
    )
    ON CONFLICT (member_id) DO UPDATE
      SET person_uniqueness_hash = EXCLUDED.person_uniqueness_hash,
          assurance_level = 'biometric_verified',
          citizenship_country = EXCLUDED.citizenship_country,
          sod_csca_verified = EXCLUDED.sod_csca_verified,
          liveness_score = EXCLUDED.liveness_score,
          face_match_score = EXCLUDED.face_match_score,
          biometric_template_cipher = COALESCE(EXCLUDED.biometric_template_cipher, ertad.member_identity_proofs.biometric_template_cipher),
          biometric_template_digest = COALESCE(EXCLUDED.biometric_template_digest, ertad.member_identity_proofs.biometric_template_digest),
          biometric_template_version = ertad.member_identity_proofs.biometric_template_version + CASE WHEN EXCLUDED.biometric_template_cipher IS NOT NULL THEN 1 ELSE 0 END,
          portrait_cipher = COALESCE(EXCLUDED.portrait_cipher, ertad.member_identity_proofs.portrait_cipher),
          face_embedding_cipher = COALESCE(EXCLUDED.face_embedding_cipher, ertad.member_identity_proofs.face_embedding_cipher),
          verified_at = pg_catalog.clock_timestamp(),
          expires_at = NULL,
          updated_at = pg_catalog.clock_timestamp()
    RETURNING * INTO proof;

    UPDATE ertad.admin_sessions
    SET step_up_expires_at = LEAST(absolute_expires_at, pg_catalog.clock_timestamp() + interval '60 minutes')
    WHERE id = sid AND revoked_at IS NULL;

    UPDATE ertad.member_referrals
    SET verified_at = pg_catalog.clock_timestamp()
    WHERE invitee_id = actor AND verified_at IS NULL
    RETURNING * INTO ref_row;

    IF FOUND THEN
      PERFORM ertad.referral_issue_reward(ref_row.organization_id, ref_row.unit_id, ref_row.referrer_id, 'referral_verified', actor);
      SELECT referrer_id INTO l2_member
      FROM ertad.member_referrals
      WHERE invitee_id = ref_row.referrer_id;
      IF FOUND THEN
        PERFORM ertad.referral_issue_reward(ref_row.organization_id, ref_row.unit_id, l2_member, 'referral_l2_verified', actor);
      END IF;
    END IF;

    SELECT count(*)::integer INTO docs_count
    FROM ertad.member_verification_documents
    WHERE member_id = actor;

    RETURN jsonb_build_object(
      'sessionId', bsess_id,
      'assuranceLevel', proof.assurance_level,
      'hasStoredTemplate', (proof.biometric_template_cipher IS NOT NULL),
      'hasPortrait', (proof.portrait_cipher IS NOT NULL),
      'documentsCount', docs_count,
      'verifiedAt', proof.verified_at
    );
  END IF;

  RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Unhandled M4 command';
END;
$function$;

CREATE OR REPLACE FUNCTION ertad.work_before_templates_command(sid uuid, token text, op text, org uuid, input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
#variable_conflict use_column
DECLARE actor uuid; w ertad.work_items; child ertad.work_items; a ertad.work_assignments; receipt ertad.work_commands;
 result jsonb; mutation boolean; changed boolean:=false; target uuid; subject uuid; note text; n integer; next_status text; event_details jsonb:='{}';
 routine_mobile_verified boolean:=false;
BEGIN
 IF op NOT IN ('contexts','units','list','detail','create','delegate','accept','decline','cancel','complete','apply','reserve','assign','reject','withdraw','start','progress','submit','return','verify','no_show','ack','overview','coordinator','criteria','criterion_submit','criterion_verify','criterion_return','block','block_update','resolve_block','qualification_define','qualification_claim','qualification_verify','qualification_reject','qualification_revoke','need_create','need_cancel','provision_offer','provision_confirm','provision_withdraw','provision_return','provision_reject') THEN
  RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid operation'; END IF;
 mutation:=op NOT IN ('contexts','units','list','detail','overview');
 routine_mobile_verified := (
  op IN ('apply','withdraw','start','progress','submit','criterion_submit','provision_offer','provision_withdraw')
  AND EXISTS (
    SELECT 1 FROM ertad.admin_sessions s
    WHERE s.id = sid AND s.session_kind = 'mobile' AND s.revoked_at IS NULL
  )
  AND COALESCE((ertad.mobile_biometric_gate_check(sid, token)->>'allowed')::boolean, false)
 );
 actor:=ertad.review_identity(sid,token,mutation AND op<>'ack' AND NOT routine_mobile_verified);
 IF op='contexts' THEN
  PERFORM 1 FROM ertad.organizations o WHERE EXISTS(SELECT 1 FROM ertad.memberships m WHERE m.organization_id=o.id AND m.user_id=actor) ORDER BY o.id FOR SHARE;
 ELSIF mutation THEN
  PERFORM 1 FROM ertad.organizations WHERE id=org AND status='active' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Access denied'; END IF;
 ELSE
  PERFORM 1 FROM ertad.organizations WHERE id=org AND status='active' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Access denied'; END IF;
 END IF;
 /* phase3: global advisory lock removed */
 PERFORM ertad.review_identity(sid,token,mutation AND op<>'ack' AND NOT routine_mobile_verified);
 IF op='contexts' THEN
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',o.id,'name',o.name)),'[]') INTO result FROM ertad.organizations o
  WHERE o.status='active' AND EXISTS(SELECT 1 FROM ertad.units u WHERE u.organization_id=o.id AND ertad.review_has_scope(actor,o.id,u.id,'workitem.read'));
 ELSIF op='units' THEN
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',u.id,'name',u.name,'parentId',u.parent_id,
   'canCreate',ertad.review_has_scope(actor,org,u.id,'workitem.create')) ORDER BY u.name,u.id),'[]') INTO result
  FROM ertad.units u WHERE u.organization_id=org AND u.kind='authority' AND ertad.review_has_scope(actor,org,u.id,'workitem.read');
 ELSIF op='overview' THEN
  target:=(input->>'unitId')::uuid;
  IF target IS NOT NULL AND NOT ertad.review_has_scope(actor,org,target,'workitem.read') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Access denied'; END IF;
  result:=ertad.work_overview(actor,org,NULL,target);
 ELSIF op='list' THEN
  n:=COALESCE((input->>'page')::integer,1);
  IF n NOT BETWEEN 1 AND 1000 OR COALESCE(input->>'view','open') NOT IN ('open','offered','completed','cancelled','mine','inbox','blocked','overdue','needs_review') OR length(COALESCE(input->>'search',''))>80 THEN
   RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid filter'; END IF;
  target:=(input->>'unitId')::uuid;
  IF target IS NOT NULL AND NOT ertad.review_has_scope(actor,org,target,'workitem.read') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Access denied'; END IF;
  WITH visible AS (SELECT w.* FROM ertad.work_items w WHERE w.organization_id=org AND ertad.work_visible(actor,w) AND (target IS NULL OR target=ANY(w.scope_path))
   AND position(lower(COALESCE(input->>'search','')) in lower(w.title))>0
   AND CASE WHEN input->>'view'='mine' THEN EXISTS(SELECT 1 FROM ertad.work_assignments a WHERE a.organization_id=org AND a.work_id=w.id AND a.user_id=actor)
    WHEN input->>'view'='inbox' THEN EXISTS(SELECT 1 FROM ertad.work_notifications nt WHERE nt.organization_id=org AND nt.work_id=w.id AND nt.recipient_id=actor AND nt.read_at IS NULL)
    WHEN input->>'view'='blocked' THEN w.status IN ('offered','open') AND EXISTS(SELECT 1 FROM ertad.work_blockers b WHERE b.organization_id=org AND b.work_id=w.id AND b.resolved_at IS NULL)
    WHEN input->>'view'='overdue' THEN w.status IN ('offered','open') AND w.deadline<=clock_timestamp()
    WHEN input->>'view'='needs_review' THEN w.status='open' AND (ertad.work_tracking(w)->>'pendingReview')::int>0
    ELSE w.status=COALESCE(input->>'view','open') END),
   paged AS (SELECT * FROM visible ORDER BY created_at DESC,id LIMIT 25 OFFSET (n-1)*25)
  SELECT jsonb_build_object('items',COALESCE((SELECT jsonb_agg(ertad.work_view(actor,paged::ertad.work_items) ORDER BY created_at DESC,id) FROM paged),'[]'),
   'total',(SELECT count(*) FROM visible),'page',n,'pageSize',25) INTO result;
 ELSE
  target:=ertad.work_authorize(actor,org,op,input);
  IF op<>'create' THEN SELECT * INTO w FROM ertad.work_items WHERE organization_id=org AND id=(input->>'id')::uuid; END IF;
  IF mutation AND op<>'ack' THEN
   SELECT * INTO receipt FROM ertad.work_commands WHERE organization_id=org AND actor_id=actor AND key=(input->>'key')::uuid;
   IF FOUND THEN
    IF receipt.operation<>op OR receipt.payload<>input-'key' THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Retry conflict'; END IF;
    RETURN jsonb_build_object('data',receipt.response,'audit',jsonb_build_object('actorId',actor,'organizationId',org,'operation',op,'workId',receipt.work_id,'changed',false));
   END IF;
   IF op<>'create' AND w.version IS DISTINCT FROM (input->>'version')::integer THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Stale version'; END IF;
  END IF;
  IF op='detail' THEN
   result:=ertad.work_view(actor,w)||ertad.work_tracking_detail(actor,w)||ertad.work_needs_detail(actor,w)||jsonb_build_object(
    'assignments',COALESCE((SELECT jsonb_agg(jsonb_build_object('memberId',a.user_id,'needId',a.need_id,'qualified',ertad.work_qualified(w,a.user_id,a.need_id),'status',a.status,'progress',a.progress) ORDER BY a.user_id)
     FROM ertad.work_assignments a WHERE a.organization_id=org AND a.work_id=w.id AND (a.user_id=actor OR ertad.review_has_scope(actor,org,target,'workitem.create') OR ertad.review_has_scope(actor,org,target,'workitem.verify'))),'[]'),
    'events',COALESCE((SELECT jsonb_agg(jsonb_build_object('version',e.version,'action',e.action,'at',e.created_at,'note',e.note,'progress',e.progress,'actorId',e.actor_id,'subjectId',e.subject_id,'details',e.details) ORDER BY e.version DESC)
     FROM (SELECT * FROM ertad.work_events e WHERE e.organization_id=org AND e.work_id=w.id
      AND (e.subject_id IS NULL OR e.subject_id=actor OR ertad.review_has_scope(actor,org,target,'workitem.create') OR ertad.review_has_scope(actor,org,target,'workitem.verify')) ORDER BY version DESC LIMIT 100) e),'[]'),
    'children',COALESCE((SELECT jsonb_agg(ertad.work_view(actor,c) ORDER BY c.created_at,c.id) FROM ertad.work_items c WHERE c.organization_id=org AND c.parent_id=w.id AND ertad.work_visible(actor,c)),'[]'));
  ELSIF op='ack' THEN
   UPDATE ertad.work_notifications SET read_at=clock_timestamp() WHERE organization_id=org AND work_id=w.id AND recipient_id=actor AND version<=(input->>'version')::integer AND read_at IS NULL;
   result:=jsonb_build_object('id',w.id);
  ELSE
   note:=trim(COALESCE(input->>'note',''));
   IF length(note)>1000 OR (op IN ('decline','cancel','reject','return','no_show') AND length(note)<3) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Reason required'; END IF;
   IF op IN ('create','delegate') THEN
    IF op='create' AND NOT EXISTS(SELECT 1 FROM ertad.units WHERE organization_id=org AND id=target AND kind='authority' AND status='active') THEN
     RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Active authority unit required'; END IF;
    IF length(trim(COALESCE(input->>'title',''))) NOT BETWEEN 3 AND 160 OR length(COALESCE(input->>'description',''))>3000
     OR length(trim(COALESCE(input->>'roleLabel',''))) NOT BETWEEN 1 AND 100 OR COALESCE((input->>'capacity')::integer,0) NOT BETWEEN 1 AND 100
     OR (input->>'deadline') IS NULL OR (input->>'deadline')::timestamptz<=clock_timestamp() OR (input->>'deadline')::timestamptz>clock_timestamp()+interval '365 days' THEN
     RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid definition'; END IF;
    IF op='delegate' THEN
     IF w.status<>'open' OR w.deadline<=clock_timestamp() OR ertad.work_used(w)+(input->>'capacity')::integer>w.capacity
      OR (input->>'deadline')::timestamptz>w.deadline THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Allocation unavailable'; END IF;
     target:=(input->>'unitId')::uuid;
     IF NOT EXISTS(SELECT 1 FROM ertad.units WHERE organization_id=org AND id=target AND parent_id=w.unit_id AND status='active' AND kind='authority')
      OR NOT ertad.review_has_scope(actor,org,target,'workitem.create') OR NOT ertad.review_has_scope(actor,org,target,'workitem.read') THEN
      RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Child scope required'; END IF;
    END IF;
    INSERT INTO ertad.work_items(organization_id,unit_id,parent_id,creator_id,title,description,role_label,priority,capacity,deadline,status,scope_path)
     VALUES(org,target,CASE WHEN op='delegate' THEN w.id END,actor,trim(input->>'title'),COALESCE(input->>'description',''),trim(input->>'roleLabel'),input->>'priority',
      (input->>'capacity')::integer,(input->>'deadline')::timestamptz,CASE WHEN op='delegate' THEN 'offered' ELSE 'open' END,ertad.unit_path(org,target)) RETURNING * INTO child;
    IF op='delegate' THEN
     PERFORM ertad.work_need_delegate(actor,w,child,(input->>'needId')::uuid);
     UPDATE ertad.work_items SET version=version+1 WHERE organization_id=org AND id=w.id RETURNING * INTO w;
     INSERT INTO ertad.work_events(organization_id,work_id,version,actor_id,subject_id,action,note,progress,created_at) VALUES(org,w.id,w.version,actor,NULL,'delegate',note,NULL,clock_timestamp());
    END IF;
    w:=child;
   ELSE
    IF w.status IN ('completed','cancelled') AND op NOT IN ('qualification_revoke','provision_return') THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Task finished'; END IF;
    IF op IN ('qualification_define','qualification_claim','qualification_verify','qualification_reject','qualification_revoke','need_create','need_cancel','provision_offer','provision_confirm','provision_withdraw','provision_return','provision_reject') THEN
     event_details:=ertad.work_needs_change(actor,w,op,input);
     IF op LIKE 'qualification_%' THEN note:=''; END IF;
    ELSIF op IN ('coordinator','criteria','criterion_submit','criterion_verify','criterion_return','block','block_update','resolve_block','qualification_define','qualification_claim','qualification_verify','qualification_reject','qualification_revoke','need_create','need_cancel','provision_offer','provision_confirm','provision_withdraw','provision_return','provision_reject') THEN
     event_details:=ertad.work_tracking_change(actor,w,op,input);
    ELSIF op IN ('accept','decline') THEN
     IF w.status<>'offered' OR (op='accept' AND (w.deadline<=clock_timestamp() OR COALESCE((input->>'capacity')::integer,0) NOT BETWEEN 1 AND w.capacity)) THEN
      RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Offer unavailable'; END IF;
     UPDATE ertad.work_items SET status=CASE WHEN op='accept' THEN 'open' ELSE 'cancelled' END,
      coordinator_id=CASE WHEN op='accept' THEN actor ELSE coordinator_id END,
      capacity=CASE WHEN op='accept' THEN (input->>'capacity')::integer ELSE capacity END WHERE organization_id=org AND id=w.id;
     IF op='accept' THEN UPDATE ertad.work_needs SET quantity=(input->>'capacity')::integer WHERE organization_id=org AND work_id=w.id AND source_need_id IS NOT NULL; END IF;
    ELSIF op IN ('cancel','complete') THEN
     IF op='complete' THEN PERFORM ertad.work_need_gate(w,'complete'); END IF;
     IF EXISTS(SELECT 1 FROM ertad.work_items WHERE organization_id=org AND parent_id=w.id AND status IN ('offered','open')) THEN
      RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Finish children first'; END IF;
     IF op='complete' AND (EXISTS(SELECT 1 FROM ertad.work_blockers WHERE organization_id=org AND work_id=w.id AND resolved_at IS NULL) OR EXISTS(SELECT 1 FROM ertad.work_criteria WHERE organization_id=org AND work_id=w.id AND status<>'verified')) THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Resolve blockers and verify criteria first'; END IF;
     IF op='complete' AND (w.status<>'open' OR EXISTS(SELECT 1 FROM ertad.work_assignments WHERE organization_id=org AND work_id=w.id AND status IN ('assigned','in_progress','submitted'))
      OR NOT (EXISTS(SELECT 1 FROM ertad.work_assignments WHERE organization_id=org AND work_id=w.id AND status='verified')
        OR EXISTS(SELECT 1 FROM ertad.work_items WHERE organization_id=org AND parent_id=w.id AND status='completed')
        OR EXISTS(SELECT 1 FROM ertad.work_criteria WHERE organization_id=org AND work_id=w.id AND status='verified'))) THEN
      RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Verified completion required'; END IF;
     -- Cancellation cannot release capacity already consumed by verified work.
     IF op='cancel' AND (EXISTS(SELECT 1 FROM ertad.work_criteria WHERE organization_id=org AND work_id=w.id AND status='verified') OR EXISTS(SELECT 1 FROM ertad.work_assignments WHERE organization_id=org AND work_id=w.id AND status='verified')
       OR EXISTS(SELECT 1 FROM ertad.work_items WHERE organization_id=org AND parent_id=w.id AND status='completed')) THEN
      RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Complete verified work instead'; END IF;
     UPDATE ertad.work_items SET status=CASE WHEN op='cancel' THEN 'cancelled' ELSE 'completed' END WHERE organization_id=org AND id=w.id;
     UPDATE ertad.work_assignments SET status='withdrawn' WHERE organization_id=org AND work_id=w.id AND status IN ('applied','reserved','assigned','in_progress','submitted');
    ELSE
     IF w.status<>'open' OR (op IN ('apply','reserve','assign') AND w.deadline<=clock_timestamp()) THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Task unavailable'; END IF;
     subject:=CASE WHEN op IN ('apply','withdraw','start','progress','submit') THEN actor ELSE (input->>'memberId')::uuid END;
     SELECT * INTO a FROM ertad.work_assignments WHERE organization_id=org AND work_id=w.id AND user_id=subject;
     IF op='apply' THEN
      IF EXISTS(SELECT 1 FROM ertad.work_needs n WHERE n.organization_id=org AND n.work_id=w.id AND n.kind='people' AND NOT n.cancelled) AND NOT EXISTS(SELECT 1 FROM ertad.work_needs n WHERE n.organization_id=org AND n.work_id=w.id AND n.kind='people' AND NOT n.cancelled AND n.id=(input->>'needId')::uuid) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Choose an available role'; END IF;
      IF input->>'needId' IS NOT NULL AND NOT EXISTS(SELECT 1 FROM ertad.work_needs n WHERE n.organization_id=org AND n.work_id=w.id AND n.kind='people' AND NOT n.cancelled AND n.id=(input->>'needId')::uuid) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Invalid role'; END IF;
      IF FOUND THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Already applied'; END IF;
      INSERT INTO ertad.work_assignments(organization_id,work_id,user_id,status,need_id) VALUES(org,w.id,actor,'applied',(input->>'needId')::uuid);
     ELSE
      IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Application required'; END IF;
      next_status:=CASE
       WHEN op='reserve' AND a.status='applied' THEN 'reserved'
       WHEN op='assign' AND a.status IN ('applied','reserved') THEN 'assigned'
       WHEN op='reject' AND a.status IN ('applied','reserved') THEN 'rejected'
       WHEN op='withdraw' AND a.status IN ('applied','reserved','assigned','in_progress','submitted') THEN 'withdrawn'
       WHEN op='start' AND a.status='assigned' THEN 'in_progress'
       WHEN op='progress' AND a.status='in_progress' THEN 'in_progress'
       WHEN op='submit' AND a.status='in_progress' THEN 'submitted'
       WHEN op='return' AND a.status='submitted' THEN 'in_progress'
       WHEN op='verify' AND a.status='submitted' AND actor<>subject THEN 'verified'
       WHEN op='no_show' AND a.status IN ('assigned','in_progress') THEN 'no_show' END;
      IF next_status IS NULL OR (op='assign' AND ertad.work_used(w)>=w.capacity) THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Transition unavailable'; END IF;
      IF op='start' THEN PERFORM ertad.work_need_gate(w,'start'); END IF;
      IF op='assign' AND a.need_id IS NOT NULL AND EXISTS(SELECT 1 FROM ertad.work_needs n WHERE n.organization_id=org AND n.id=a.need_id AND ertad.work_need_allocated(n)>=n.quantity) THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Role capacity reached'; END IF;
      IF op='progress' AND (COALESCE((input->>'progress')::integer,-1) NOT BETWEEN 0 AND 100 OR length(note)<3) THEN RAISE EXCEPTION USING ERRCODE='22023',MESSAGE='Progress and note required'; END IF;
      UPDATE ertad.work_assignments SET status=next_status,progress=CASE WHEN op IN ('submit','verify') THEN 100 WHEN op='progress' THEN (input->>'progress')::integer ELSE progress END
       WHERE organization_id=org AND work_id=w.id AND user_id=subject;
      IF op='verify' THEN
       INSERT INTO ertad.activity_entries(organization_id,user_id,unit_id,assignment_id,kind,verifier_id,value) VALUES(org,subject,w.unit_id,a.id,'task_completed',actor,1);
      END IF;
     END IF;
    END IF;
    UPDATE ertad.work_items SET version=version+1 WHERE organization_id=org AND id=w.id RETURNING * INTO w;
   END IF;
   INSERT INTO ertad.work_events(organization_id,work_id,version,actor_id,subject_id,action,note,progress,created_at,details) VALUES(org,w.id,w.version,actor,subject,op,note,CASE WHEN op='progress' THEN (input->>'progress')::integer END,clock_timestamp(),event_details);
   -- Persist IDs only. Every later projection rechecks the recipient's current scope.
   INSERT INTO ertad.work_notifications(organization_id,work_id,version,recipient_id)
    SELECT org,w.id,w.version,u.id FROM ertad.member_users u WHERE u.id<>actor AND u.status='active' AND ertad.work_visible(u.id,w)
    AND (u.id=w.creator_id OR u.id=subject OR ertad.review_has_scope(u.id,org,w.unit_id,'workitem.create') OR ertad.review_has_scope(u.id,org,w.unit_id,'workitem.verify')
     OR (subject IS NULL AND EXISTS(SELECT 1 FROM ertad.work_assignments a WHERE a.organization_id=org AND a.work_id=w.id AND a.user_id=u.id)));
   result:=jsonb_build_object('id',w.id,'version',w.version); changed:=true;
   INSERT INTO ertad.work_commands VALUES(org,actor,(input->>'key')::uuid,w.id,op,input-'key',result);
  END IF;
 END IF;
 RETURN jsonb_build_object('data',result,'audit',jsonb_build_object('actorId',actor,'organizationId',org,'operation',op,'workId',w.id,'changed',changed));
END $function$;

REVOKE ALL ON FUNCTION ertad.mobile_m4_command(uuid,text,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.mobile_m4_command(uuid,text,text,jsonb) TO ertad_app;
REVOKE ALL ON FUNCTION ertad.work_before_templates_command(uuid,text,text,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.work_before_templates_command(uuid,text,text,uuid,jsonb) TO ertad_app;

CREATE OR REPLACE FUNCTION ertad.work_before_events_finish(sid uuid, token text, op text, org uuid, input jsonb, changed boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE actor uuid; target uuid; w ertad.work_items; routine_mobile_verified boolean := false;
BEGIN
 routine_mobile_verified := (
  op IN ('apply','withdraw','start','progress','submit','criterion_submit','provision_offer','provision_withdraw')
  AND EXISTS (
    SELECT 1 FROM ertad.admin_sessions s
    WHERE s.id = sid AND s.session_kind = 'mobile' AND s.revoked_at IS NULL
  )
  AND COALESCE((ertad.mobile_biometric_gate_check(sid, token)->>'allowed')::boolean, false)
 );
 actor:=ertad.review_identity(sid,token,op<>'ack' AND NOT routine_mobile_verified);
 target:=ertad.work_authorize(actor,org,op,input);
 IF op='delegate' AND (NOT ertad.review_has_scope(actor,org,(input->>'unitId')::uuid,'workitem.create') OR
   NOT ertad.review_has_scope(actor,org,(input->>'unitId')::uuid,'workitem.read')) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Access denied'; END IF;
 IF changed AND op IN ('block','block_update') THEN
  SELECT * INTO w FROM ertad.work_items WHERE organization_id=org AND id=(input->>'id')::uuid;
  IF NOT ertad.work_manager(COALESCE((input->>'memberId')::uuid,w.coordinator_id),w) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Blocker owner no longer eligible'; END IF;
  IF (input->>'nextReviewAt')::timestamptz<=clock_timestamp() THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Review deadline passed'; END IF;
 END IF;
 IF changed AND op='qualification_verify' AND (input->>'validUntil')::timestamptz<=clock_timestamp() THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Qualification validity expired'; END IF;
 IF changed AND op IN ('create','delegate','accept','apply','assign','reserve') THEN
  IF op IN ('create','delegate') THEN
   IF (input->>'deadline')::timestamptz<=clock_timestamp() THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Deadline passed'; END IF;
  ELSE
   SELECT * INTO w FROM ertad.work_items WHERE organization_id=org AND id=(input->>'id')::uuid;
   IF w.deadline<=clock_timestamp() THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Deadline passed'; END IF;
  END IF;
 END IF;
 IF changed AND op='need_create' THEN
  SELECT * INTO w FROM ertad.work_items WHERE organization_id=org AND id=(input->>'id')::uuid;
  IF NOT ertad.work_manager((input->>'memberId')::uuid,w) OR (input->>'deadline')::timestamptz<=clock_timestamp() THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Need owner or deadline no longer eligible'; END IF;
 END IF;
 IF changed AND op='provision_offer' AND EXISTS(SELECT 1 FROM ertad.work_needs WHERE organization_id=org AND id=(input->>'needId')::uuid AND deadline<=clock_timestamp()) THEN RAISE EXCEPTION USING ERRCODE='P0409',MESSAGE='Provision deadline passed'; END IF;
END $function$;

REVOKE ALL ON FUNCTION ertad.work_before_events_finish(uuid,text,text,uuid,jsonb,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.work_before_events_finish(uuid,text,text,uuid,jsonb,boolean) TO ertad_app;
