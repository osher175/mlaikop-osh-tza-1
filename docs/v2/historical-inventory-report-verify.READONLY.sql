-- HI.3 read-only verification. One statement, one result. It does not change
-- functions or business data. pass is true only when the gate text, invoker
-- execution, and the effective privileges below are all true. A missing function
-- returns pass false and does not raise.
--
-- Effective privileges required for pass:
-- authenticated can execute all three functions;
-- anon, PUBLIC, and service_role cannot execute any of the three.

WITH fn AS (
  SELECT
    to_regprocedure('public.historical_inventory_evidence(uuid)') AS evidence,
    to_regprocedure('public.historical_inventory_audit_details(jsonb)') AS projector,
    to_regprocedure('public.historical_inventory_value_object(jsonb)') AS value_object
),
acl_clear AS (
  SELECT
    fn.evidence IS NOT NULL
    AND NOT has_function_privilege('public', fn.evidence, 'EXECUTE')
    AND EXISTS (
      SELECT 1 FROM pg_proc p
      WHERE p.oid = fn.evidence
        AND p.proacl IS NOT NULL
        AND NOT EXISTS (
          SELECT 1 FROM aclexplode(p.proacl) AS acl
          WHERE acl.privilege_type = 'EXECUTE' AND acl.grantee = 0
        )
    ) AS evidence,
    fn.projector IS NOT NULL
    AND NOT has_function_privilege('public', fn.projector, 'EXECUTE')
    AND EXISTS (
      SELECT 1 FROM pg_proc p
      WHERE p.oid = fn.projector
        AND p.proacl IS NOT NULL
        AND NOT EXISTS (
          SELECT 1 FROM aclexplode(p.proacl) AS acl
          WHERE acl.privilege_type = 'EXECUTE' AND acl.grantee = 0
        )
    ) AS projector,
    fn.value_object IS NOT NULL
    AND NOT has_function_privilege('public', fn.value_object, 'EXECUTE')
    AND EXISTS (
      SELECT 1 FROM pg_proc p
      WHERE p.oid = fn.value_object
        AND p.proacl IS NOT NULL
        AND NOT EXISTS (
          SELECT 1 FROM aclexplode(p.proacl) AS acl
          WHERE acl.privilege_type = 'EXECUTE' AND acl.grantee = 0
        )
    ) AS value_object
  FROM fn
),
checks AS (
  SELECT jsonb_build_object(
    'evidence_function', fn.evidence IS NOT NULL,
    'audit_projector', fn.projector IS NOT NULL,
    'value_object', fn.value_object IS NOT NULL,
    'member_gate', fn.evidence IS NOT NULL AND position('is_business_member' IN pg_get_functiondef(fn.evidence)) > 0,
    'analytics_gate', fn.evidence IS NOT NULL AND position('can_access_business_analytics' IN pg_get_functiondef(fn.evidence)) > 0,
    'revoked_gate', fn.evidence IS NOT NULL AND position('revoked_membership' IN pg_get_functiondef(fn.evidence)) > 0,
    'rls_fail_closed', fn.evidence IS NOT NULL AND position('evidence_rls_incomplete' IN pg_get_functiondef(fn.evidence)) > 0,
    'security_invoker', fn.evidence IS NOT NULL AND NOT COALESCE((SELECT p.prosecdef FROM pg_proc p WHERE p.oid = fn.evidence), true),
    'no_row_security_bypass', fn.evidence IS NOT NULL AND position('row_security' IN lower(pg_get_functiondef(fn.evidence))) = 0,
    'audit_projector_has_no_secret_note', fn.projector IS NOT NULL AND position('secret_note' IN pg_get_functiondef(fn.projector)) = 0,
    'authenticated_execute_evidence', fn.evidence IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated')
      AND has_function_privilege('authenticated', fn.evidence, 'EXECUTE'),
    'authenticated_execute_audit_details', fn.projector IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated')
      AND has_function_privilege('authenticated', fn.projector, 'EXECUTE'),
    'authenticated_execute_value_object', fn.value_object IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated')
      AND has_function_privilege('authenticated', fn.value_object, 'EXECUTE'),
    'anon_cannot_execute_evidence', fn.evidence IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon')
      AND NOT has_function_privilege('anon', fn.evidence, 'EXECUTE'),
    'anon_cannot_execute_audit_details', fn.projector IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon')
      AND NOT has_function_privilege('anon', fn.projector, 'EXECUTE'),
    'anon_cannot_execute_value_object', fn.value_object IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon')
      AND NOT has_function_privilege('anon', fn.value_object, 'EXECUTE'),
    'public_cannot_execute_evidence', acl_clear.evidence,
    'public_cannot_execute_audit_details', acl_clear.projector,
    'public_cannot_execute_value_object', acl_clear.value_object,
    'service_role_cannot_execute_evidence', fn.evidence IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role')
      AND NOT has_function_privilege('service_role', fn.evidence, 'EXECUTE'),
    'service_role_cannot_execute_audit_details', fn.projector IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role')
      AND NOT has_function_privilege('service_role', fn.projector, 'EXECUTE'),
    'service_role_cannot_execute_value_object', fn.value_object IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role')
      AND NOT has_function_privilege('service_role', fn.value_object, 'EXECUTE')
  ) AS checks
  FROM fn
  CROSS JOIN acl_clear
)
SELECT jsonb_build_object(
  'check', 'hi3_report_verify',
  'pass', NOT EXISTS (
    SELECT 1 FROM jsonb_each(checks.checks) AS item
    WHERE item.value IS DISTINCT FROM 'true'::jsonb
  ),
  'authenticated_execute',
    (checks.checks->>'authenticated_execute_evidence')::boolean
    AND (checks.checks->>'authenticated_execute_audit_details')::boolean
    AND (checks.checks->>'authenticated_execute_value_object')::boolean,
  'anon_execute',
    COALESCE((checks.checks->>'anon_cannot_execute_evidence')::boolean, false) IS NOT TRUE
    OR COALESCE((checks.checks->>'anon_cannot_execute_audit_details')::boolean, false) IS NOT TRUE
    OR COALESCE((checks.checks->>'anon_cannot_execute_value_object')::boolean, false) IS NOT TRUE,
  'public_execute',
    COALESCE((checks.checks->>'public_cannot_execute_evidence')::boolean, false) IS NOT TRUE
    OR COALESCE((checks.checks->>'public_cannot_execute_audit_details')::boolean, false) IS NOT TRUE
    OR COALESCE((checks.checks->>'public_cannot_execute_value_object')::boolean, false) IS NOT TRUE,
  'service_role_execute',
    COALESCE((checks.checks->>'service_role_cannot_execute_evidence')::boolean, false) IS NOT TRUE
    OR COALESCE((checks.checks->>'service_role_cannot_execute_audit_details')::boolean, false) IS NOT TRUE
    OR COALESCE((checks.checks->>'service_role_cannot_execute_value_object')::boolean, false) IS NOT TRUE,
  'checks', checks.checks,
  'reasons', (
    SELECT COALESCE(jsonb_agg(item.key ORDER BY item.key), '[]'::jsonb)
    FROM jsonb_each(checks.checks) AS item
    WHERE item.value IS DISTINCT FROM 'true'::jsonb
  )
) AS result
FROM checks;
