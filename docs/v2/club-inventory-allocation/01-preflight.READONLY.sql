-- READONLY. Do not apply. Do not copy into supabase/migrations.
-- Club inventory allocation preflight. Confirms the live sale RPCs, club key
-- scope, and that purchase cost stays hidden from ordinary reads.

SELECT to_regclass('public.products') IS NOT NULL AS products,
       to_regclass('public.product_tire_specs') IS NOT NULL AS product_tire_specs,
       to_regclass('public.api_keys') IS NOT NULL AS api_keys,
       to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NOT NULL AS complete_quick_sale,
       to_regprocedure('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)') IS NOT NULL AS record_legacy_sale,
       to_regprocedure('public.is_business_member(uuid,uuid)') IS NOT NULL AS is_business_member,
       to_regprocedure('public.can_business_write(uuid)') IS NOT NULL AS can_business_write;

SELECT EXISTS (
         SELECT 1 FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'quantity_reserved'
       ) AS quantity_reserved_present,
       to_regclass('public.club_inventory_allocations') IS NOT NULL AS club_allocations_present,
       to_regclass('public.supplier_return_reservations') IS NOT NULL AS supplier_return_reservations_present;

SELECT has_table_privilege('authenticated', 'public.products', 'UPDATE') AS authenticated_products_update,
       has_table_privilege('anon', 'public.products', 'UPDATE') AS anon_products_update,
       has_column_privilege('authenticated', 'public.products', 'cost', 'SELECT') AS authenticated_cost_select;

SELECT pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%SET quantity = v_stock - v_qty%' AS quick_sale_updates_physical_quantity,
       pg_get_functiondef('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)'::regprocedure) LIKE '%insufficient stock%' AS legacy_sale_checks_stock;
