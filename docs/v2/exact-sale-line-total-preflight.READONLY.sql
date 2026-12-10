-- Read-only preflight for exact sale line totals. Does not change data or privileges.
-- One row. result is PASS only when every check is true. reasons lists the failed checks.
WITH fn AS (
  SELECT to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') AS oid
),
flags AS (
  SELECT
    to_regclass('public.sale_lines') IS NOT NULL AS sale_lines,
    to_regclass('public.sale_transactions') IS NOT NULL AS sale_transactions,
    fn.oid IS NOT NULL AS complete_quick_sale,
    EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'sale_lines'
        AND column_name = 'line_revenue_gross_ils' AND numeric_scale = 2
    ) AS line_revenue_scale,
    EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'sale_lines'
        AND column_name = 'unit_price_gross_ils' AND numeric_scale = 2
    ) AS unit_price_scale,
    to_regclass('public.sale_lines') IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'sale_lines_money_check' AND conrelid = 'public.sale_lines'::regclass
      ) AS money_check,
    fn.oid IS NOT NULL
      AND has_function_privilege('authenticated', fn.oid, 'EXECUTE') AS authenticated_execute,
    fn.oid IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role')
      AND has_function_privilege('service_role', fn.oid, 'EXECUTE') AS service_role_execute,
    fn.oid IS NOT NULL
      AND NOT has_function_privilege('anon', fn.oid, 'EXECUTE') AS anon_denied,
    fn.oid IS NOT NULL
      AND EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = fn.oid AND p.proacl IS NOT NULL)
      AND NOT EXISTS (
        SELECT 1
        FROM pg_proc p
        CROSS JOIN LATERAL aclexplode(p.proacl) AS acl
        WHERE p.oid = fn.oid
          AND acl.grantee = 0
          AND acl.privilege_type = 'EXECUTE'
      ) AS public_denied
  FROM fn
),
items AS (
  SELECT item.name, item.ok
  FROM flags
  CROSS JOIN LATERAL (
    VALUES
      ('sale_lines', sale_lines),
      ('sale_transactions', sale_transactions),
      ('complete_quick_sale', complete_quick_sale),
      ('line_revenue_scale', line_revenue_scale),
      ('unit_price_scale', unit_price_scale),
      ('money_check', money_check),
      ('authenticated_execute', authenticated_execute),
      ('service_role_execute', service_role_execute),
      ('anon_denied', anon_denied),
      ('public_denied', public_denied)
  ) AS item(name, ok)
)
SELECT jsonb_build_object(
  'check', 'exact_sale_line_total_preflight',
  'result', CASE
    WHEN NOT EXISTS (SELECT 1 FROM items WHERE ok IS DISTINCT FROM true) THEN 'PASS'
    ELSE 'FAIL'
  END,
  'reasons', COALESCE((
    SELECT jsonb_agg(name ORDER BY name)
    FROM items
    WHERE ok IS DISTINCT FROM true
  ), '[]'::jsonb)
) AS result;
