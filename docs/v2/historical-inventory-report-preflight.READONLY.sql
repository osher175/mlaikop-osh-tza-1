-- HI.3 read-only preflight. One statement, one result. It does not create functions
-- or change business data. Run this before installation. pass is true only when
-- every check below is true. A true evidence_function_absent means the function
-- is not installed.

WITH required_column AS (
  SELECT * FROM (VALUES
    ('products', 'id'), ('products', 'business_id'), ('products', 'name'), ('products', 'barcode'),
    ('products', 'quantity'), ('products', 'cost'), ('products', 'created_at'), ('products', 'archived_at'),
    ('inventory_actions', 'id'), ('inventory_actions', 'business_id'), ('inventory_actions', 'product_id'),
    ('inventory_actions', 'action_type'), ('inventory_actions', 'quantity_changed'),
    ('inventory_actions', 'quantity_before'), ('inventory_actions', 'quantity_after'),
    ('inventory_actions', 'timestamp'), ('inventory_actions', 'reverses_action_id'),
    ('inventory_actions', 'purchase_unit_ils'), ('inventory_actions', 'cost_snapshot_ils'),
    ('audit_logs', 'id'), ('audit_logs', 'business_id'), ('audit_logs', 'target_id'),
    ('audit_logs', 'target_type'), ('audit_logs', 'action_type'), ('audit_logs', 'timestamp'),
    ('audit_logs', 'created_at'), ('audit_logs', 'details'),
    ('product_cost_events', 'id'), ('product_cost_events', 'business_id'), ('product_cost_events', 'product_id'),
    ('product_cost_events', 'previous_cost'), ('product_cost_events', 'new_cost'),
    ('product_cost_events', 'recorded_at'), ('product_cost_events', 'evidence_kind'), ('product_cost_events', 'source'),
    ('businesses', 'id'), ('businesses', 'name'), ('businesses', 'owner_id'),
    ('business_users', 'business_id'), ('business_users', 'user_id'), ('business_users', 'status')
  ) AS required_column(table_name, column_name)
),
optional_column AS (
  SELECT * FROM (VALUES
    ('sale_lines', 'id'), ('sale_lines', 'business_id'), ('sale_lines', 'product_id'),
    ('sale_lines', 'inventory_action_id'), ('sale_lines', 'quantity'), ('sale_lines', 'unit_cost_ils'),
    ('purchase_receipt_lines', 'id'), ('purchase_receipt_lines', 'business_id'),
    ('purchase_receipt_lines', 'product_id'), ('purchase_receipt_lines', 'quantity'),
    ('import_receipt_items', 'id'), ('import_receipt_items', 'business_id'),
    ('import_receipt_items', 'product_id'), ('import_receipt_items', 'inventory_action_id'),
    ('import_receipt_items', 'received_quantity')
  ) AS optional_column(table_name, column_name)
),
relation AS (
  SELECT c.relname, c.relrowsecurity, c.oid,
    has_table_privilege('authenticated', c.oid, 'SELECT') AS authenticated_select
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind = 'r'
),
policy AS (
  SELECT r.relname, pol.polpermissive, pol.polcmd,
    replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '') AS qual
  FROM relation r
  JOIN pg_policy pol ON pol.polrelid = r.oid
  WHERE EXISTS (
    SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
    WHERE role_id.oid = 0
       OR EXISTS (
         SELECT 1 FROM pg_roles g
         WHERE g.oid = role_id.oid AND g.rolname = 'authenticated'
       )
  )
),
checks AS (
  SELECT jsonb_build_object(
    'evidence_function_absent', to_regprocedure('public.historical_inventory_evidence(uuid)') IS NULL,
    'audit_details_function_absent', to_regprocedure('public.historical_inventory_audit_details(jsonb)') IS NULL,
    'value_object_function_absent', to_regprocedure('public.historical_inventory_value_object(jsonb)') IS NULL,
    'anon_role', EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon'),
    'authenticated_role', EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated'),
    'service_role', EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role'),
    'auth_uid', to_regprocedure('auth.uid()') IS NOT NULL,
    'auth_schema_usage', has_schema_privilege('authenticated', 'auth', 'USAGE'),
    'auth_uid_executable', to_regprocedure('auth.uid()') IS NOT NULL
      AND has_function_privilege('authenticated', 'auth.uid()', 'EXECUTE'),
    'is_business_member', to_regprocedure('public.is_business_member(uuid,uuid)') IS NOT NULL,
    'is_business_member_executable', to_regprocedure('public.is_business_member(uuid,uuid)') IS NOT NULL
      AND has_function_privilege('authenticated', 'public.is_business_member(uuid,uuid)', 'EXECUTE'),
    'can_access_business_analytics', to_regprocedure('public.can_access_business_analytics(uuid,uuid)') IS NOT NULL,
    'can_access_business_analytics_executable', to_regprocedure('public.can_access_business_analytics(uuid,uuid)') IS NOT NULL
      AND has_function_privilege('authenticated', 'public.can_access_business_analytics(uuid,uuid)', 'EXECUTE'),
    'products_table', to_regclass('public.products') IS NOT NULL,
    'products_columns', to_regclass('public.products') IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM required_column rc
      WHERE rc.table_name = 'products' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'products_rls', EXISTS (SELECT 1 FROM relation WHERE relname = 'products' AND relrowsecurity),
    'products_select', EXISTS (SELECT 1 FROM relation WHERE relname = 'products' AND authenticated_select),
    'products_member_policy', EXISTS (
      SELECT 1 FROM policy
      WHERE relname = 'products' AND polpermissive AND polcmd IN ('r', '*')
        AND qual ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
    ),
    'products_no_restrictive_select', NOT EXISTS (
      SELECT 1 FROM policy WHERE relname = 'products' AND NOT polpermissive AND polcmd IN ('r', '*')
    ),
    'inventory_actions_table', to_regclass('public.inventory_actions') IS NOT NULL,
    'inventory_actions_columns', to_regclass('public.inventory_actions') IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM required_column rc
      WHERE rc.table_name = 'inventory_actions' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'inventory_actions_rls', EXISTS (SELECT 1 FROM relation WHERE relname = 'inventory_actions' AND relrowsecurity),
    'inventory_actions_select', EXISTS (SELECT 1 FROM relation WHERE relname = 'inventory_actions' AND authenticated_select),
    'inventory_actions_member_policy', EXISTS (
      SELECT 1 FROM policy
      WHERE relname = 'inventory_actions' AND polpermissive AND polcmd IN ('r', '*')
        AND qual ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
    ),
    'inventory_actions_no_restrictive_select', NOT EXISTS (
      SELECT 1 FROM policy WHERE relname = 'inventory_actions' AND NOT polpermissive AND polcmd IN ('r', '*')
    ),
    'product_cost_events_table', to_regclass('public.product_cost_events') IS NOT NULL,
    'product_cost_events_columns', to_regclass('public.product_cost_events') IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM required_column rc
      WHERE rc.table_name = 'product_cost_events' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'product_cost_events_rls', EXISTS (SELECT 1 FROM relation WHERE relname = 'product_cost_events' AND relrowsecurity),
    'product_cost_events_select', EXISTS (SELECT 1 FROM relation WHERE relname = 'product_cost_events' AND authenticated_select),
    'product_cost_events_member_policy', EXISTS (
      SELECT 1 FROM policy
      WHERE relname = 'product_cost_events' AND polpermissive AND polcmd IN ('r', '*')
        AND qual ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
    ),
    'product_cost_events_no_restrictive_select', NOT EXISTS (
      SELECT 1 FROM policy WHERE relname = 'product_cost_events' AND NOT polpermissive AND polcmd IN ('r', '*')
    )
  ) || jsonb_build_object(
    'audit_logs_table', to_regclass('public.audit_logs') IS NOT NULL,
    'audit_logs_columns', to_regclass('public.audit_logs') IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM required_column rc
      WHERE rc.table_name = 'audit_logs' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'audit_logs_rls', EXISTS (SELECT 1 FROM relation WHERE relname = 'audit_logs' AND relrowsecurity),
    'audit_logs_select', EXISTS (SELECT 1 FROM relation WHERE relname = 'audit_logs' AND authenticated_select),
    'audit_logs_owner_policy', EXISTS (
      SELECT 1 FROM policy
      WHERE relname = 'audit_logs' AND polpermissive AND polcmd IN ('r', '*')
        AND qual ~ '^\(business_id in \( select (businesses\.)?id from businesses where \((businesses\.)?owner_id = auth\.uid\(\)\)\)\)$'
    ),
    'audit_logs_no_restrictive_select', NOT EXISTS (
      SELECT 1 FROM policy WHERE relname = 'audit_logs' AND NOT polpermissive AND polcmd IN ('r', '*')
    ),
    'businesses_table', to_regclass('public.businesses') IS NOT NULL,
    'businesses_columns', to_regclass('public.businesses') IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM required_column rc
      WHERE rc.table_name = 'businesses' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'businesses_rls', EXISTS (SELECT 1 FROM relation WHERE relname = 'businesses' AND relrowsecurity),
    'businesses_select', EXISTS (SELECT 1 FROM relation WHERE relname = 'businesses' AND authenticated_select),
    'businesses_owner_policy', EXISTS (
      SELECT 1 FROM policy
      WHERE relname = 'businesses' AND polpermissive AND polcmd IN ('r', '*')
        AND qual ~ '^\(?owner_id = auth\.uid\(\)\)?$'
    ),
    'businesses_no_restrictive_select', NOT EXISTS (
      SELECT 1 FROM policy WHERE relname = 'businesses' AND NOT polpermissive AND polcmd IN ('r', '*')
    ),
    'business_users_table', to_regclass('public.business_users') IS NOT NULL,
    'business_users_columns', to_regclass('public.business_users') IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM required_column rc
      WHERE rc.table_name = 'business_users' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'business_users_rls', EXISTS (SELECT 1 FROM relation WHERE relname = 'business_users' AND relrowsecurity),
    'business_users_select', EXISTS (SELECT 1 FROM relation WHERE relname = 'business_users' AND authenticated_select),
    'business_users_self_policy', EXISTS (
      SELECT 1 FROM policy
      WHERE relname = 'business_users' AND polpermissive AND polcmd IN ('r', '*')
        AND position('user_id = auth.uid' IN regexp_replace(qual, '[()]', '', 'g')) > 0
        AND position('user_id = auth.uid and' IN regexp_replace(qual, '[()]', '', 'g')) = 0
        AND position('and user_id = auth.uid' IN regexp_replace(qual, '[()]', '', 'g')) = 0
        AND position(' not ' IN (' ' || regexp_replace(qual, '[()]', '', 'g') || ' ')) = 0
        AND position('status' IN regexp_replace(qual, '[()]', '', 'g')) = 0
    ),
    'business_users_no_restrictive_select', NOT EXISTS (
      SELECT 1 FROM policy WHERE relname = 'business_users' AND NOT polpermissive AND polcmd IN ('r', '*')
    ),
    'sale_lines_compatible', to_regclass('public.sale_lines') IS NULL OR NOT EXISTS (
      SELECT 1 FROM optional_column rc
      WHERE rc.table_name = 'sale_lines' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'purchase_receipt_lines_compatible', to_regclass('public.purchase_receipt_lines') IS NULL OR NOT EXISTS (
      SELECT 1 FROM optional_column rc
      WHERE rc.table_name = 'purchase_receipt_lines' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    ),
    'import_receipt_items_compatible', to_regclass('public.import_receipt_items') IS NULL OR NOT EXISTS (
      SELECT 1 FROM optional_column rc
      WHERE rc.table_name = 'import_receipt_items' AND NOT EXISTS (
        SELECT 1 FROM information_schema.columns c
        WHERE c.table_schema = 'public' AND c.table_name = rc.table_name AND c.column_name = rc.column_name
      )
    )
  ) AS checks
)
SELECT jsonb_build_object(
  'check', 'hi3_report_preflight',
  'pass', NOT EXISTS (
    SELECT 1 FROM jsonb_each(checks.checks) AS item
    WHERE item.value IS DISTINCT FROM 'true'::jsonb
  ),
  'evidence_function_absent', to_regprocedure('public.historical_inventory_evidence(uuid)') IS NULL,
  'checks', checks.checks,
  'reasons', (
    SELECT COALESCE(jsonb_agg(item.key ORDER BY item.key), '[]'::jsonb)
    FROM jsonb_each(checks.checks) AS item
    WHERE item.value IS DISTINCT FROM 'true'::jsonb
  ),
  'noted', jsonb_build_object(
    'sale_lines_present', to_regclass('public.sale_lines') IS NOT NULL,
    'purchase_receipt_lines_present', to_regclass('public.purchase_receipt_lines') IS NOT NULL,
    'purchase_receipt_lines_actual_unit_cost', EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'purchase_receipt_lines' AND column_name = 'actual_unit_cost'
    ),
    'import_receipt_items_present', to_regclass('public.import_receipt_items') IS NOT NULL
  )
) AS result
FROM checks;
