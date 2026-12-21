-- Lower the default anonymous-decision electorate floor from 10 to 2 so small 2+ member
-- groups can run anonymous decisions out of the box while keeping the BETWEEN 2 AND 1000 guard.
ALTER TABLE ertad.security_limits_proposals
  ALTER COLUMN anonymous_min_electorate SET DEFAULT 2;

CREATE OR REPLACE FUNCTION ertad.current_security_limits() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT COALESCE(
    (
      SELECT jsonb_build_object(
        'version', version,
        'apiPerMinute', api_per_minute,
        'loginFailures', login_failures,
        'lockoutMinutes', lockout_minutes,
        'anonymousMinElectorate', anonymous_min_electorate
      )
      FROM ertad.security_limits_proposals
      WHERE status = 'approved'
      ORDER BY version DESC
      LIMIT 1
    ),
    '{"version":0,"apiPerMinute":120,"loginFailures":5,"lockoutMinutes":15,"anonymousMinElectorate":2}'::jsonb
  )
$$;

CREATE OR REPLACE FUNCTION ertad.anonymous_min_electorate() RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
  SELECT COALESCE((ertad.current_security_limits()->>'anonymousMinElectorate')::integer, 2)
$$;

REVOKE ALL ON FUNCTION ertad.current_security_limits(), ertad.anonymous_min_electorate() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ertad.current_security_limits(), ertad.anonymous_min_electorate() TO ertad_app;
