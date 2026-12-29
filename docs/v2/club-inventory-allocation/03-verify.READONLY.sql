-- READONLY. Do not apply. Do not copy into supabase/migrations.
-- Club inventory allocation verification after the unapplied migration.

SELECT EXISTS (
         SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'quantity_reserved'
       ) AS quantity_reserved_present,
       to_regclass('public.club_inventory_allocations') IS NOT NULL AS club_allocations_present,
       to_regprocedure('public.club_allocate_inventory(uuid,uuid,uuid,integer,text,uuid,jsonb,numeric)') IS NOT NULL AS allocate_rpc,
       to_regprocedure('public.club_release_inventory(uuid,uuid,uuid)') IS NOT NULL AS release_rpc,
       to_regprocedure('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,text)') IS NOT NULL AS fulfill_rpc,
       EXISTS (
         SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = 'club_inventory_allocations' AND column_name = 'agreed_package_total_ils'
       ) AS agreed_package_total_present;

SELECT has_function_privilege('authenticated', 'public.club_allocate_inventory(uuid,uuid,uuid,integer,text,uuid,jsonb,numeric)', 'EXECUTE') AS employee_can_allocate,
       has_function_privilege('anon', 'public.club_allocate_inventory(uuid,uuid,uuid,integer,text,uuid,jsonb,numeric)', 'EXECUTE') AS anon_can_allocate,
       has_function_privilege('service_role', 'public.club_allocate_inventory(uuid,uuid,uuid,integer,text,uuid,jsonb,numeric)', 'EXECUTE') AS service_can_allocate,
       has_function_privilege('authenticated', 'public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,text)', 'EXECUTE') AS employee_can_fulfill,
       has_column_privilege('authenticated', 'public.products', 'cost', 'SELECT') AS authenticated_cost_select,
       pg_get_functiondef('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,text)'::regprocedure) LIKE '%agreed_package_total_ils%' AS fulfill_uses_agreed_package_total,
       pg_get_functiondef('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,text)'::regprocedure) LIKE '%line_total_gross%' AS fulfill_records_package_total;

SELECT COUNT(*) FILTER (WHERE quantity_reserved < 0 OR quantity_reserved > GREATEST(quantity, 0)) AS reserved_integrity_breaks
FROM public.products;
