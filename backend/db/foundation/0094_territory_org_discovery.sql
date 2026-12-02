-- 0094: Public organization discovery for 0-org territorial admission
-- + non-secret external provider activation projection in platform_integration_command.

CREATE OR REPLACE FUNCTION ertad.territory_discover_organizations(
  sid uuid,
  token text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $$
DECLARE
  actor uuid;
BEGIN
  actor := ertad.review_identity(sid, token, false);

  RETURN jsonb_build_object(
    'items', COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', o.id,
          'name', o.name,
          'openGroupCount', grp.open_count
        )
        ORDER BY o.name, o.id
      )
      FROM ertad.organizations o
      JOIN LATERAL (
        SELECT count(*)::integer AS open_count
        FROM ertad.units u
        WHERE u.organization_id = o.id
          AND u.status = 'active'
          AND u.kind = 'authority'
          AND u.operational_type = 'group'
          AND u.admission_open
          AND u.admission_position_id IS NOT NULL
          AND ertad.position_is_admission_eligible(o.id, u.id, u.admission_position_id)
      ) grp ON grp.open_count > 0
      WHERE o.status = 'active'
    ), '[]'::jsonb)
  );
END $$;

REVOKE ALL ON FUNCTION ertad.territory_discover_organizations(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.territory_discover_organizations(uuid, text) TO ertad_app;

CREATE OR REPLACE FUNCTION ertad.platform_integration_command(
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
  account uuid;
  capabilities text[];
  result text := input->>'status';
  target text := input->>'target';
BEGIN
  IF op IS NULL OR op NOT IN ('integrations', 'integrationCheck') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid integration command';
  END IF;
  PERFORM ertad.platform_console_command(sid, token, 'overview', '{}');
  SELECT admin_user_id INTO account FROM ertad.admin_sessions WHERE id = sid;
  SELECT permissions INTO capabilities FROM ertad.platform_accounts WHERE admin_user_id = account;
  IF NOT ('platform.integrations.read' = ANY(capabilities))
     OR (op = 'integrationCheck' AND NOT ('platform.integrations.test' = ANY(capabilities))) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Access denied';
  END IF;
  IF op = 'integrationCheck'
     AND (target IS NULL OR target NOT IN ('postgres', 'redis', 'storage')
          OR result IS NULL OR result NOT IN ('requested', 'ready', 'unavailable', 'not_configured')) THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Invalid diagnostic';
  END IF;
  RETURN jsonb_build_object(
    'data', jsonb_build_object(
      'checkedAt', clock_timestamp(),
      'externalProviders', COALESCE((
        SELECT jsonb_agg(
          jsonb_build_object(
            'provider', i.provider,
            'enabled', i.enabled,
            'hasSecret', (i.secret_cipher IS NOT NULL)
          )
          ORDER BY i.provider
        )
        FROM ertad.platform_integrations i
      ), '[]'::jsonb)
    ),
    'audit', jsonb_strip_nulls(jsonb_build_object('adminUserId', account, 'operation', op, 'target', target, 'status', result))
  );
END;
$$;

REVOKE ALL ON FUNCTION ertad.platform_integration_command(uuid, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.platform_integration_command(uuid, text, text, jsonb) TO ertad_app;
