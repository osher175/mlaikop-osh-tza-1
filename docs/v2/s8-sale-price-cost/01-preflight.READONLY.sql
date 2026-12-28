-- READONLY. Do not apply. Do not copy into supabase/migrations.
-- S8 sale price flexibility preflight. Confirms the live sale RPCs still
-- reject employee price overrides and that catalog cost stays unreadable.

SELECT to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NOT NULL AS complete_quick_sale,
       to_regprocedure('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)') IS NOT NULL AS record_legacy_sale,
       to_regprocedure('public.operational_inventory_products_page(uuid,text,text,integer,integer,text[])') IS NOT NULL AS operational_inventory_page,
       to_regprocedure('public.manager_product_costs(uuid,uuid[])') IS NOT NULL AS manager_product_costs,
       to_regprocedure('public.employee_sales_report(uuid,timestamptz,timestamptz)') IS NOT NULL AS employee_sales_report;

SELECT pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%price override rejected%' AS quick_sale_rejects_employee_override,
       pg_get_functiondef('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)'::regprocedure) LIKE '%price override rejected%' AS legacy_sale_rejects_employee_override,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%catalog price required%' AS quick_sale_requires_catalog_price,
       pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure) LIKE '%manager_session_is_valid%' AS inventory_page_gates_manager_cost;

SELECT has_column_privilege('authenticated', 'public.products', 'cost', 'SELECT') AS authenticated_cost_select,
       has_column_privilege('authenticated', 'public.products', 'price', 'UPDATE') AS authenticated_price_update,
       has_function_privilege('authenticated', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', 'EXECUTE') AS employee_quick_sale_execute,
       has_function_privilege('authenticated', 'public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)', 'EXECUTE') AS employee_legacy_sale_execute;
