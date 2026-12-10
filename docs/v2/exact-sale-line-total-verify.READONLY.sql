-- Read-only verification after exact sale line totals are installed.
-- One row. result is PASS only when every check is true. reasons lists the failed checks.
WITH fn AS (
  SELECT
    to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') AS oid,
    CASE
      WHEN to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NULL THEN NULL
      ELSE pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
    END AS body
),
constraint_def AS (
  SELECT pg_get_constraintdef(c.oid) AS def
  FROM pg_constraint c
  WHERE c.conname = 'sale_lines_money_check'
    AND to_regclass('public.sale_lines') IS NOT NULL
    AND c.conrelid = 'public.sale_lines'::regclass
),
-- pg_get_constraintdef inserts ::numeric and grouping parentheses.
-- Removing casts, whitespace, and parentheses keeps both monetary rules.
constraint_text AS (
  SELECT lower(
    regexp_replace(
      regexp_replace(
        regexp_replace(COALESCE(def, ''), '::[a-zA-Z_][a-zA-Z0-9_]*', '', 'g'),
        '\s+', '', 'g'
      ),
      '[()]', '', 'g'
    )
  ) AS def
  FROM constraint_def
),
reverse_fn AS (
  SELECT CASE
    WHEN to_regprocedure('public.reverse_quick_sale(uuid,uuid,boolean)') IS NULL THEN NULL
    ELSE pg_get_functiondef('public.reverse_quick_sale(uuid,uuid,boolean)'::regprocedure)
  END AS body
),
flags AS (
  SELECT
    fn.body LIKE '%line_total_gross%' AS accepts_line_total,
    fn.body LIKE '%v_line_gross := round(v_price * v_qty, 2)%' AS legacy_unit_path,
    fn.body LIKE '%is_business_member%' AS membership_check,
    fn.body LIKE '%can_business_write%' AS write_check,
    fn.body LIKE '%insufficient stock%' AS stock_check,
    fn.body LIKE '%salesperson must be an active employee%' AS salesperson_check,
    fn.body LIKE '%FOR UPDATE%' AS locks_stock,
    (SELECT def FROM constraint_text) LIKE '%quantity<>0%'
      AND (SELECT def FROM constraint_text) LIKE '%unit_price_gross_ils=roundline_revenue_gross_ils/nullifquantity,0,2%' AS average_unit_allowed,
    (SELECT def FROM constraint_text) LIKE '%line_revenue_gross_ils=roundunit_price_gross_ils*quantity,2%' AS previous_rows_allowed,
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
      ) AS public_denied,
    to_regclass('public.sale_lines') IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.sale_lines
        WHERE NOT (
          (
            line_revenue_gross_ils = round(unit_price_gross_ils * quantity, 2)
            OR (
              quantity <> 0
              AND unit_price_gross_ils = round(line_revenue_gross_ils / NULLIF(quantity, 0), 2)
            )
          )
          AND line_revenue_net_ils = round(line_revenue_gross_ils / (1 + vat_rate), 2)
          AND line_vat_ils = line_revenue_gross_ils - line_revenue_net_ils
        )
      ) AS stored_rows_match,
    reverse_fn.body IS NOT NULL
      AND reverse_fn.body NOT LIKE '%line_total_gross%'
      AND reverse_fn.body NOT LIKE '%UPDATE public.sale_lines%'
      AND reverse_fn.body LIKE '%status = ''reversed''%' AS reversal_preserves_line_totals
  FROM fn
  CROSS JOIN reverse_fn
),
items AS (
  SELECT item.name, item.ok
  FROM flags
  CROSS JOIN LATERAL (
    VALUES
      ('accepts_line_total', accepts_line_total),
      ('legacy_unit_path', legacy_unit_path),
      ('membership_check', membership_check),
      ('write_check', write_check),
      ('stock_check', stock_check),
      ('salesperson_check', salesperson_check),
      ('locks_stock', locks_stock),
      ('average_unit_allowed', average_unit_allowed),
      ('previous_rows_allowed', previous_rows_allowed),
      ('authenticated_execute', authenticated_execute),
      ('service_role_execute', service_role_execute),
      ('anon_denied', anon_denied),
      ('public_denied', public_denied),
      ('stored_rows_match', stored_rows_match),
      ('reversal_preserves_line_totals', reversal_preserves_line_totals)
  ) AS item(name, ok)
)
SELECT jsonb_build_object(
  'check', 'exact_sale_line_total_verify',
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
