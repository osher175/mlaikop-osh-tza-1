-- READONLY. Run after foundation and again after activation.
-- Does not write.

SELECT to_regclass('public.manager_pin_settings') IS NOT NULL AS pin_settings,
       to_regclass('public.manager_pin_sessions') IS NOT NULL AS pin_sessions,
       to_regprocedure('public.manager_pin_verify(uuid,text)') IS NOT NULL AS pin_verify,
       to_regprocedure('public.manager_pin_set_verified(uuid,uuid,text)') IS NOT NULL AS pin_set_verified,
       to_regprocedure('public.operational_inventory_products_page(uuid,text,text,integer,integer,text[])') IS NOT NULL AS operational_search;

SELECT has_function_privilege('authenticated', 'public.manager_pin_set_verified(uuid,uuid,text)', 'EXECUTE') AS authenticated_can_set_pin,
       has_function_privilege('anon', 'public.get_user_business_context(uuid)', 'EXECUTE') AS anon_can_read_context,
       has_table_privilege('authenticated', 'public.manager_pin_settings', 'SELECT') AS authenticated_can_read_pin_hash;

SELECT p.proname, pg_get_functiondef(p.oid) LIKE '%manager_session_is_valid%' AS mentions_manager_session,
       pg_get_functiondef(p.oid) LIKE '%operational_inventory_row%' AS strips_operational_cost
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('inventory_products_page', 'complete_quick_sale', 'record_legacy_sale', 'search_products')
ORDER BY p.proname;

SELECT grantee, table_name, column_name, privilege_type
FROM information_schema.column_privileges
WHERE table_schema = 'public'
  AND table_name = 'products'
  AND column_name = 'cost'
  AND grantee IN ('anon', 'authenticated')
ORDER BY grantee, privilege_type;

SELECT tgname, tgrelid::regclass
FROM pg_trigger
WHERE tgname IN ('manager_products_browser_write', 'manager_inventory_actions_browser_write');

SELECT tablename, policyname, permissive, cmd
FROM pg_policies
WHERE schemaname = 'public'
  AND policyname = 'manager_mode_restrict'
ORDER BY tablename;

SELECT has_function_privilege('anon', 'public.import_order_delete(uuid,text)', 'EXECUTE') AS anon_can_delete_import,
       has_function_privilege('authenticated', 'public.import_order_delete(uuid,text)', 'EXECUTE') AS authenticated_can_delete_import;
