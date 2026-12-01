-- 0092: Restore canChange membership capability flag in ertad.member_summary.
-- Preserves 0085 verificationStatus visibility while restoring 0057 lifecycle action readiness.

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
      WHERE mu.id = member
    )
  )
$$;
