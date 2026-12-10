-- Read-only verification for the reporting revenue fix. Does not change data or privileges.
-- One row. result is PASS only when the reviewed replacement is installed.
WITH procs AS (
  SELECT
    to_regprocedure('public.reports_aggregate(uuid,timestamptz,timestamptz)') AS reports_proc,
    to_regprocedure('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)') AS dimension_proc,
    to_regprocedure('public.can_access_business_analytics(uuid,uuid)') AS access_proc
),
bodies AS (
  SELECT
    reports_proc,
    dimension_proc,
    access_proc,
    CASE WHEN reports_proc IS NULL THEN NULL ELSE pg_get_functiondef(reports_proc) END AS reports_body,
    CASE WHEN dimension_proc IS NULL THEN NULL ELSE pg_get_functiondef(dimension_proc) END AS dimension_body,
    CASE WHEN access_proc IS NULL THEN NULL ELSE pg_get_functiondef(access_proc) END AS access_body
  FROM procs
),
flags AS (
  SELECT
    md5(replace(COALESCE(reports_body, ''), E'\r\n', E'\n')) = '7d964a213ef5773d21a31e8540ba8dcb' AS reports_fingerprint,
    md5(replace(COALESCE(dimension_body, ''), E'\r\n', E'\n')) = '64e743dc997f1f4b1ad73719a239e77d' AS dimension_fingerprint,
    position('line_revenue_gross_ils' in COALESCE(reports_body, '')) > 0
      AND position('line_revenue_gross_ils' in COALESCE(dimension_body, '')) > 0 AS quick_line_revenue,
    position('reference_type IS DISTINCT FROM ''sale_transaction''' in COALESCE(reports_body, '')) > 0
      AND position('reference_type IS DISTINCT FROM ''sale_transaction''' in COALESCE(dimension_body, '')) > 0 AS quick_movements_excluded,
    position('to_char(ia.timestamp, ''YYYY-MM-DD'')' in COALESCE(reports_body, '')) > 0
      AND position('Asia/Jerusalem' in COALESCE(reports_body, '')) = 0 AS session_day_labels,
    position('sale_cost_known' in COALESCE(reports_body, '')) > 0 AS sale_cost_known_used,
    position('reversed_at IS NULL' in COALESCE(reports_body, '')) > 0 AS reversed_sales_excluded,
    position('COUNT(*) FILTER (WHERE NOT cost_known)' in COALESCE(reports_body, '')) > 0 AS unknown_cost_withheld,
    position('line_revenue_net_ils' in COALESCE(reports_body, '')) > 0 AS persisted_net,
    position('unit_price_gross_ils' in COALESCE(reports_body, '')) = 0
      AND position('unit_price_gross_ils' in COALESCE(dimension_body, '')) = 0 AS unit_price_not_used,
    position('COALESCE(ia.cost_snapshot_ils, 0)' in COALESCE(reports_body, '')) = 0 AS missing_cost_not_zeroed,
    md5(replace(COALESCE(access_body, ''), E'\r\n', E'\n')) = '5ba1130c8313cc676d9c2dd061d4e851' AS access_fingerprint,
    position('IS DISTINCT FROM true' in COALESCE(reports_body, '')) > 0
      AND position('IS DISTINCT FROM true' in COALESCE(dimension_body, '')) > 0 AS null_authorization_denied,
    EXISTS (
      SELECT 1 FROM pg_proc p
      JOIN pg_roles owner_role ON owner_role.oid = p.proowner
      WHERE p.oid = reports_proc AND owner_role.rolname <> ''
    ) AND EXISTS (
      SELECT 1 FROM pg_proc p
      JOIN pg_roles owner_role ON owner_role.oid = p.proowner
      WHERE p.oid = dimension_proc AND owner_role.rolname <> ''
    ) AS owners_present,
    reports_proc IS NOT NULL AND has_function_privilege('authenticated', reports_proc, 'EXECUTE')
      AND dimension_proc IS NOT NULL AND has_function_privilege('authenticated', dimension_proc, 'EXECUTE') AS authenticated_execute,
    reports_proc IS NOT NULL AND has_function_privilege('service_role', reports_proc, 'EXECUTE')
      AND dimension_proc IS NOT NULL AND has_function_privilege('service_role', dimension_proc, 'EXECUTE') AS service_role_execute,
    reports_proc IS NOT NULL AND NOT has_function_privilege('anon', reports_proc, 'EXECUTE')
      AND dimension_proc IS NOT NULL AND NOT has_function_privilege('anon', dimension_proc, 'EXECUTE') AS anon_denied,
    reports_proc IS NOT NULL AND dimension_proc IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM pg_proc p
        CROSS JOIN LATERAL aclexplode(p.proacl) AS acl
        WHERE p.oid IN (reports_proc, dimension_proc)
          AND acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
      )
      AND NOT EXISTS (
        SELECT 1 FROM pg_proc p
        WHERE p.oid IN (reports_proc, dimension_proc) AND p.proacl IS NULL
      ) AS public_denied,
    EXISTS (
      SELECT 1 FROM pg_proc p
      WHERE p.oid = reports_proc AND p.prosecdef
        AND EXISTS (SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg = 'search_path=public')
    ) AND EXISTS (
      SELECT 1 FROM pg_proc p
      WHERE p.oid = dimension_proc AND p.prosecdef
        AND EXISTS (SELECT 1 FROM unnest(p.proconfig) cfg WHERE cfg = 'search_path=public')
    ) AS security_definer_search_path
  FROM bodies
),
items AS (
  SELECT item.name, item.ok
  FROM flags
  CROSS JOIN LATERAL (
    VALUES
      ('reports_fingerprint', reports_fingerprint),
      ('dimension_fingerprint', dimension_fingerprint),
      ('quick_line_revenue', quick_line_revenue),
      ('quick_movements_excluded', quick_movements_excluded),
      ('session_day_labels', session_day_labels),
      ('sale_cost_known_used', sale_cost_known_used),
      ('reversed_sales_excluded', reversed_sales_excluded),
      ('unknown_cost_withheld', unknown_cost_withheld),
      ('persisted_net', persisted_net),
      ('unit_price_not_used', unit_price_not_used),
      ('missing_cost_not_zeroed', missing_cost_not_zeroed),
      ('access_fingerprint', access_fingerprint),
      ('null_authorization_denied', null_authorization_denied),
      ('owners_present', owners_present),
      ('authenticated_execute', authenticated_execute),
      ('service_role_execute', service_role_execute),
      ('anon_denied', anon_denied),
      ('public_denied', public_denied),
      ('security_definer_search_path', security_definer_search_path)
  ) AS item(name, ok)
)
SELECT jsonb_build_object(
  'check', 'reports_revenue_integrity_verify',
  'result', CASE
    WHEN NOT EXISTS (SELECT 1 FROM items WHERE ok IS DISTINCT FROM true) THEN 'PASS'
    ELSE 'FAIL'
  END,
  'reasons', COALESCE((
    SELECT jsonb_agg(name ORDER BY name) FROM items WHERE ok IS DISTINCT FROM true
  ), '[]'::jsonb),
  'reports_fingerprint', (SELECT md5(replace(reports_body, E'\r\n', E'\n')) FROM bodies),
  'reports_fingerprint_raw', (SELECT md5(reports_body) FROM bodies),
  'reports_fingerprint_expected', '7d964a213ef5773d21a31e8540ba8dcb',
  'dimension_fingerprint', (SELECT md5(replace(dimension_body, E'\r\n', E'\n')) FROM bodies),
  'dimension_fingerprint_raw', (SELECT md5(dimension_body) FROM bodies),
  'dimension_fingerprint_expected', '64e743dc997f1f4b1ad73719a239e77d',
  'access_fingerprint', (SELECT md5(replace(access_body, E'\r\n', E'\n')) FROM bodies),
  'access_fingerprint_raw', (SELECT md5(access_body) FROM bodies),
  'access_fingerprint_expected', '5ba1130c8313cc676d9c2dd061d4e851',
  'reports_owner', (SELECT owner_role.rolname FROM pg_proc p JOIN pg_roles owner_role ON owner_role.oid = p.proowner WHERE p.oid = (SELECT reports_proc FROM procs)),
  'dimension_owner', (SELECT owner_role.rolname FROM pg_proc p JOIN pg_roles owner_role ON owner_role.oid = p.proowner WHERE p.oid = (SELECT dimension_proc FROM procs)),
  'authenticated_execute', (SELECT authenticated_execute FROM flags),
  'service_role_execute', (SELECT service_role_execute FROM flags),
  'anon_denied', (SELECT anon_denied FROM flags),
  'public_denied', (SELECT public_denied FROM flags)
) AS result;
