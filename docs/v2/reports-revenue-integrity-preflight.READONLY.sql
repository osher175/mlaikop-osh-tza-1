-- Read-only preflight for the reporting revenue fix. Does not change data or privileges.
-- One row. result is PASS only when the installed functions are still the known definitions.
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
    EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'sale_lines' AND column_name = 'line_revenue_gross_ils'
    ) AND EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'sale_lines' AND column_name = 'line_revenue_net_ils'
    ) AND EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'sale_lines' AND column_name = 'unit_cost_ils'
    ) AND EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'sale_transactions' AND column_name = 'sold_at'
    ) AND EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'inventory_actions' AND column_name = 'sale_total_ils'
    ) AND EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'inventory_actions' AND column_name = 'reference_type'
    ) AS revenue_columns,
    reports_proc IS NOT NULL AS reports_present,
    dimension_proc IS NOT NULL AS dimension_present,
    access_proc IS NOT NULL AS access_present,
    md5(replace(COALESCE(reports_body, ''), E'\r\n', E'\n')) = '563bbcc31a57cc74902e8c46c69afbc2' AS reports_fingerprint,
    md5(replace(COALESCE(dimension_body, ''), E'\r\n', E'\n')) = '71a45104f7ce4599b418f00cad042749' AS dimension_fingerprint,
    to_regprocedure('public.sale_cost_known(numeric,text)') IS NOT NULL AS sale_cost_known_present,
    md5(replace(COALESCE(access_body, ''), E'\r\n', E'\n')) = '5ba1130c8313cc676d9c2dd061d4e851' AS access_fingerprint,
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
      ('revenue_columns', revenue_columns),
      ('reports_present', reports_present),
      ('dimension_present', dimension_present),
      ('access_present', access_present),
      ('reports_fingerprint', reports_fingerprint),
      ('dimension_fingerprint', dimension_fingerprint),
      ('sale_cost_known_present', sale_cost_known_present),
      ('access_fingerprint', access_fingerprint),
      ('owners_present', owners_present),
      ('authenticated_execute', authenticated_execute),
      ('service_role_execute', service_role_execute),
      ('anon_denied', anon_denied),
      ('public_denied', public_denied),
      ('security_definer_search_path', security_definer_search_path)
  ) AS item(name, ok)
)
SELECT jsonb_build_object(
  'check', 'reports_revenue_integrity_preflight',
  'result', CASE
    WHEN NOT EXISTS (SELECT 1 FROM items WHERE ok IS DISTINCT FROM true) THEN 'PASS'
    ELSE 'FAIL'
  END,
  'reasons', COALESCE((
    SELECT jsonb_agg(name ORDER BY name) FROM items WHERE ok IS DISTINCT FROM true
  ), '[]'::jsonb),
  'reports_fingerprint', (SELECT md5(replace(reports_body, E'\r\n', E'\n')) FROM bodies),
  'reports_fingerprint_raw', (SELECT md5(reports_body) FROM bodies),
  'reports_fingerprint_expected', '563bbcc31a57cc74902e8c46c69afbc2',
  'dimension_fingerprint', (SELECT md5(replace(dimension_body, E'\r\n', E'\n')) FROM bodies),
  'dimension_fingerprint_raw', (SELECT md5(dimension_body) FROM bodies),
  'dimension_fingerprint_expected', '71a45104f7ce4599b418f00cad042749',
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
