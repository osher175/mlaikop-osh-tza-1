-- READONLY. S9 fulfillment verification. No writes.

SELECT to_regclass('public.club_allocation_settlements') IS NOT NULL AS settlements_present,
       to_regprocedure('public.club_mark_allocation_ready(uuid,uuid,uuid,uuid,integer,integer,integer,uuid,timestamptz,text,text,text)') IS NOT NULL AS ready_rpc,
       to_regprocedure('public.club_allocation_fulfillment_status(uuid,uuid)') IS NOT NULL AS status_rpc,
       to_regprocedure('public.list_ready_club_allocations(uuid)') IS NOT NULL AS list_rpc,
       to_regprocedure('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)') IS NOT NULL AS fulfill_rpc,
       to_regprocedure('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,text)') IS NULL AS old_fulfill_removed;

SELECT has_table_privilege('authenticated', 'public.club_inventory_allocations', 'SELECT') AS employee_can_select_allocations,
       has_table_privilege('authenticated', 'public.club_allocation_settlements', 'SELECT') AS employee_can_select_settlements,
       has_function_privilege('authenticated', 'public.club_mark_allocation_ready(uuid,uuid,uuid,uuid,integer,integer,integer,uuid,timestamptz,text,text,text)', 'EXECUTE') AS employee_can_mark_ready,
       has_function_privilege('service_role', 'public.club_mark_allocation_ready(uuid,uuid,uuid,uuid,integer,integer,integer,uuid,timestamptz,text,text,text)', 'EXECUTE') AS service_can_mark_ready,
       has_function_privilege('authenticated', 'public.list_ready_club_allocations(uuid)', 'EXECUTE') AS employee_can_list_ready,
       has_function_privilege('authenticated', 'public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)', 'EXECUTE') AS employee_can_fulfill,
       has_column_privilege('authenticated', 'public.products', 'cost', 'SELECT') AS authenticated_cost_select,
       has_column_privilege('authenticated', 'public.products', 'quantity_reserved', 'SELECT') AS authenticated_reserved_select,
       pg_get_functiondef('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)'::regprocedure) LIKE '%fulfillment_ready%' AS fulfill_requires_ready,
       pg_get_functiondef('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)'::regprocedure) LIKE '%agreed_package_total_ils%' AS fulfill_uses_agreed_total,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%mlaiko.club_fulfillment_sale%' AS sale_allows_missing_catalog_on_fulfill,
       pg_get_functiondef('public.reverse_quick_sale(uuid,uuid,boolean)'::regprocedure) LIKE '%club allocation sale cannot be reversed%' AS reverse_blocks_club_sale;
