-- READONLY. Do not apply. Do not copy into supabase/migrations.
-- S9 Club reservation fulfillment preflight.

SELECT to_regclass('public.club_inventory_allocations') IS NOT NULL AS club_allocations_present,
       to_regprocedure('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,text)') IS NOT NULL AS current_fulfill_rpc,
       to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NOT NULL AS complete_quick_sale,
       to_regprocedure('public.reverse_quick_sale(uuid,uuid,boolean)') IS NOT NULL AS reverse_quick_sale,
       to_regprocedure('public.club_allocate_inventory(uuid,uuid,uuid,integer,text,uuid,jsonb,numeric)') IS NOT NULL AS allocate_rpc,
       to_regprocedure('public.club_release_inventory(uuid,uuid,uuid)') IS NOT NULL AS release_rpc;

SELECT EXISTS (
         SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'quantity_reserved'
       ) AS quantity_reserved_present,
       to_regclass('public.club_allocation_settlements') IS NOT NULL AS settlements_already_present,
       to_regprocedure('public.club_mark_allocation_ready(uuid,uuid,uuid,uuid,integer,integer,integer,uuid,timestamptz,text,text,text)') IS NOT NULL AS ready_rpc_already_present;

SELECT has_table_privilege('authenticated', 'public.club_inventory_allocations', 'SELECT') AS employee_can_select_allocations,
       has_column_privilege('authenticated', 'public.products', 'cost', 'SELECT') AS authenticated_cost_select,
       has_function_privilege('authenticated', 'public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,text)', 'EXECUTE') AS employee_can_fulfill_current;

SELECT COUNT(*) AS club_allocation_rows FROM public.club_inventory_allocations;
