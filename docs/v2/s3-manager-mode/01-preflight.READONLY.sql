-- READONLY. S3 Manager Mode preflight.
-- Does not write. Safe to run against a catalog copy.
-- Production application of later files is a separate approval.

SELECT current_database() AS database_name, now() AS inspected_at;

SELECT to_regclass('public.products') IS NOT NULL AS products_present,
       to_regclass('public.import_pin_settings') IS NOT NULL AS import_pin_present,
       to_regclass('public.manager_pin_settings') IS NULL AS manager_pin_absent,
       to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer)') IS NOT NULL AS inventory_page_5arg,
       to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer,text[])') IS NOT NULL AS inventory_page_6arg,
       to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NOT NULL AS complete_quick_sale_present,
       to_regprocedure('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)') IS NOT NULL AS record_legacy_sale_present,
       to_regprocedure('public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)') IS NOT NULL AS execute_inventory_present,
       to_regprocedure('public.get_user_business_context(uuid)') IS NOT NULL AS business_context_present;

SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args,
       p.prosecdef AS security_definer,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'inventory_products_page',
    'search_products',
    'complete_quick_sale',
    'record_legacy_sale',
    'execute_inventory_transaction',
    'reports_aggregate',
    'yoy_financials',
    'insights_aggregate',
    'get_user_business_context'
  )
ORDER BY p.proname, args;

SELECT grantee, table_name, column_name, privilege_type
FROM information_schema.column_privileges
WHERE table_schema = 'public'
  AND table_name IN ('products', 'inventory_actions', 'sale_lines', 'sale_transactions', 'product_cost_events')
  AND column_name IN ('cost', 'cost_snapshot_ils', 'purchase_unit_ils', 'unit_cost_ils', 'known_cost_ex_vat_ils', 'previous_cost', 'new_cost')
  AND grantee IN ('anon', 'authenticated')
ORDER BY table_name, column_name, grantee, privilege_type;

SELECT policyname, cmd, roles, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('business_users', 'products', 'product_cost_events', 'api_keys')
ORDER BY tablename, policyname;
