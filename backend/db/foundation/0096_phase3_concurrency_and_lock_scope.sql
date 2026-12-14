-- 0096: Phase 3 Database Scalability & Concurrency
-- 1) Provide org-scoped advisory locking helper (`ertad.org_scoped_lock`)
-- 2) Remove the single global `pg_advisory_xact_lock(752991884322001)` bottleneck
--    from stored procedures in schema `ertad` while preserving row/org locks
--    and SecurityService hash-chain serialization on audit_log inserts.

CREATE OR REPLACE FUNCTION ertad.org_scoped_lock(
  p_org uuid,
  p_domain text DEFAULT 'cmd'
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
BEGIN
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      COALESCE(p_domain, 'cmd') || ':' || COALESCE(p_org::text, 'global'),
      0
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION ertad.org_scoped_lock(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.org_scoped_lock(uuid, text) TO ertad_app;

DO $$
DECLARE
  rec record;
  v_def text;
  v_updated text;
  v_remaining integer;
BEGIN
  FOR rec IN
    SELECT p.oid, p.proname, pg_catalog.pg_get_functiondef(p.oid) AS def
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'ertad'
       AND p.prokind = 'f'
       AND p.prosrc LIKE '%752991884322001%'
     ORDER BY p.oid
  LOOP
    v_def := rec.def;
    v_updated := pg_catalog.regexp_replace(
      v_def,
      'PERFORM[[:space:]]+(pg_catalog\.)?pg_advisory_xact_lock\([[:space:]]*752991884322001(::bigint)?[[:space:]]*\)[[:space:]]*;',
      '/* phase3: global advisory lock removed */',
      'gi'
    );

    IF v_updated = v_def THEN
      RAISE EXCEPTION 'Failed to rewrite global advisory lock in function % (oid=%)', rec.proname, rec.oid;
    END IF;

    EXECUTE v_updated;
  END LOOP;

  SELECT count(*)
    INTO v_remaining
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'ertad'
     AND p.prosrc LIKE '%752991884322001%';

  IF v_remaining <> 0 THEN
    RAISE EXCEPTION 'Expected 0 functions retaining global advisory lock 752991884322001, found %', v_remaining;
  END IF;
END;
$$;

-- 3) Allow HKDF-derived `v3:` encrypted payloads alongside legacy `v2:` in CHECK constraints
DO $$
DECLARE
  rec record;
  v_def text;
  v_new_def text;
BEGIN
  FOR rec IN
    SELECT oid, conrelid, conname, pg_catalog.pg_get_constraintdef(oid) AS def
      FROM pg_catalog.pg_constraint
     WHERE connamespace = 'ertad'::regnamespace
       AND contype = 'c'
       AND pg_catalog.pg_get_constraintdef(oid) LIKE '%v2:%'
       AND pg_catalog.pg_get_constraintdef(oid) NOT LIKE '%v3:%'
     ORDER BY oid
  LOOP
    v_def := rec.def;
    v_new_def := pg_catalog.regexp_replace(
      v_def,
      '([a-zA-Z_][a-zA-Z0-9_]*)[[:space:]]+~~[[:space:]]+''v2:%''::text',
      '(\1 LIKE ''v2:%'' OR \1 LIKE ''v3:%'')',
      'g'
    );
    IF v_new_def = v_def THEN
      RAISE EXCEPTION 'Failed to update v2/v3 check constraint % on %: %', rec.conname, rec.conrelid::regclass, v_def;
    END IF;
    EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', rec.conrelid::regclass, rec.conname);
    EXECUTE format('ALTER TABLE %s ADD CONSTRAINT %I %s', rec.conrelid::regclass, rec.conname, v_new_def);
  END LOOP;
END;
$$;

-- 4) Allow HKDF-derived `v3:` encrypted payloads alongside legacy `v2:` in PL/pgSQL mail/secret functions
DO $$
DECLARE
  rec record;
  v_def text;
  v_new_def text;
BEGIN
  FOR rec IN
    SELECT p.oid, p.proname, pg_catalog.pg_get_functiondef(p.oid) AS def
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'ertad'
       AND p.prokind = 'f'
       AND p.prosrc LIKE '%v2:%'
       AND p.prosrc NOT LIKE '%v3:%'
     ORDER BY p.oid
  LOOP
    v_def := rec.def;
    v_new_def := pg_catalog.regexp_replace(
      v_def,
      '([a-zA-Z_][a-zA-Z0-9_]*)[[:space:]]+NOT[[:space:]]+LIKE[[:space:]]+''v2:%''',
      '(\1 NOT LIKE ''v2:%'' AND \1 NOT LIKE ''v3:%'')',
      'gi'
    );
    IF v_new_def = v_def THEN
      RAISE EXCEPTION 'Failed to update v2/v3 function check in % (oid=%)', rec.proname, rec.oid;
    END IF;
    EXECUTE v_new_def;
  END LOOP;
END;
$$;
