-- 0095: Phase 2 Security & Trust Boundaries
-- 1) Mobile rotating refresh token support on ertad.admin_sessions
-- 2) Transparent HKDF re-keying of existing google_sub_hash lookup records

ALTER TABLE ertad.admin_sessions
  ADD COLUMN IF NOT EXISTS refresh_token_hash text,
  ADD COLUMN IF NOT EXISTS previous_refresh_token_hash text,
  ADD COLUMN IF NOT EXISTS refresh_expires_at timestamptz;

CREATE UNIQUE INDEX IF NOT EXISTS idx_admin_sessions_refresh_token_hash_active
  ON ertad.admin_sessions (refresh_token_hash)
  WHERE refresh_token_hash IS NOT NULL AND revoked_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_admin_sessions_prev_refresh_token_hash
  ON ertad.admin_sessions (previous_refresh_token_hash)
  WHERE previous_refresh_token_hash IS NOT NULL;

-- Replace the 3-arg signature cleanly with a backward-compatible 4-arg function
-- (p_legacy_sub_hash DEFAULT NULL) that finds accounts stored under legacy raw-key
-- HMAC hashes and transparently re-keys them to the HKDF-derived p_google_sub_hash.
DROP FUNCTION IF EXISTS ertad.mobile_google_oidc_login(text, text, text);

CREATE OR REPLACE FUNCTION ertad.mobile_google_oidc_login(
  p_google_sub_hash text,
  p_email_hint text,
  p_password_hash text,
  p_legacy_sub_hash text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  v_user_id uuid;
  v_member_id uuid;
  v_email text;
  v_password_hash text;
  v_is_active boolean;
  v_locked_until timestamptz;
  v_member_status text;
  v_matched_hash text;
  v_hint text;
BEGIN
  IF p_google_sub_hash IS NULL OR p_google_sub_hash !~ '^[a-f0-9]{64}$' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid Google subject hash';
  END IF;
  IF p_legacy_sub_hash IS NOT NULL AND p_legacy_sub_hash !~ '^[a-f0-9]{64}$' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid legacy Google subject hash';
  END IF;
  IF p_password_hash IS NULL OR length(btrim(p_password_hash)) < 20 THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid credential hash';
  END IF;

  v_hint := left(btrim(coalesce(p_email_hint, '')), 120);

  SELECT
    au.id,
    mu.id,
    au.email::text,
    au.password_hash::text,
    au.is_active,
    au.locked_until,
    mu.status,
    mga.google_sub_hash
  INTO
    v_user_id,
    v_member_id,
    v_email,
    v_password_hash,
    v_is_active,
    v_locked_until,
    v_member_status,
    v_matched_hash
  FROM ertad.member_google_accounts mga
  JOIN ertad.member_users mu ON mu.id = mga.member_id
  JOIN ertad.admin_users au ON au.id = mu.web_account_id
  WHERE mga.google_sub_hash = p_google_sub_hash
     OR (p_legacy_sub_hash IS NOT NULL AND mga.google_sub_hash = p_legacy_sub_hash)
  ORDER BY (mga.google_sub_hash = p_google_sub_hash) DESC
  LIMIT 1
  FOR UPDATE OF au;

  IF FOUND THEN
    IF NOT COALESCE(v_is_active, false)
       OR COALESCE(v_member_status, '') <> 'active'
       OR (v_locked_until IS NOT NULL AND v_locked_until > pg_catalog.clock_timestamp())
       OR ertad.web_account_held(v_user_id)
       OR ertad.is_platform_account(v_user_id) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Access denied';
    END IF;

    -- Transparently re-key legacy raw-key HMAC records to HKDF lookup hash.
    IF v_matched_hash IS DISTINCT FROM p_google_sub_hash THEN
      UPDATE ertad.member_google_accounts
         SET google_sub_hash = p_google_sub_hash
       WHERE member_id = v_member_id
         AND google_sub_hash = v_matched_hash;

      UPDATE ertad.member_identity_proofs
         SET google_sub_hash = p_google_sub_hash,
             updated_at = pg_catalog.clock_timestamp()
       WHERE member_id = v_member_id
         AND google_sub_hash = v_matched_hash;
    END IF;

    UPDATE ertad.admin_users
       SET last_login_at = pg_catalog.clock_timestamp(),
           updated_at = pg_catalog.clock_timestamp()
     WHERE id = v_user_id;

    IF v_hint <> '' THEN
      UPDATE ertad.member_google_accounts
         SET email_hint = v_hint
       WHERE member_id = v_member_id
         AND google_sub_hash = p_google_sub_hash
         AND email_hint = '';
    END IF;

    RETURN jsonb_build_object(
      'userId', v_user_id,
      'memberId', v_member_id,
      'email', v_email,
      'passwordHash', v_password_hash,
      'isNew', false
    );
  END IF;

  v_email := 'google-' || left(p_google_sub_hash, 16) || '@google.ertad.local';

  INSERT INTO ertad.admin_users (email, password_hash, role, full_name, is_active, last_login_at)
  VALUES (
    v_email,
    p_password_hash,
    'observer',
    NULLIF(left(v_hint, 100), ''),
    true,
    pg_catalog.clock_timestamp()
  )
  RETURNING id INTO v_user_id;

  INSERT INTO ertad.member_users (web_account_id, status)
  VALUES (v_user_id, 'active')
  RETURNING id INTO v_member_id;

  INSERT INTO ertad.member_google_accounts (member_id, google_sub_hash, email_hint, is_primary)
  VALUES (v_member_id, p_google_sub_hash, v_hint, true);

  INSERT INTO ertad.member_identity_proofs (member_id, google_sub_hash, assurance_level, updated_at)
  VALUES (v_member_id, p_google_sub_hash, 'google_scoped', pg_catalog.clock_timestamp())
  ON CONFLICT (member_id) DO NOTHING;

  RETURN jsonb_build_object(
    'userId', v_user_id,
    'memberId', v_member_id,
    'email', v_email,
    'passwordHash', p_password_hash,
    'isNew', true
  );
END $$;

REVOKE ALL ON FUNCTION ertad.mobile_google_oidc_login(text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.mobile_google_oidc_login(text, text, text, text) TO ertad_app;
