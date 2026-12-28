-- READONLY. Do not apply. Do not copy into supabase/migrations.
-- S8 verification after isolated apply.

SELECT pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%price override rejected%' AS quick_sale_rejects_employee_override,
       pg_get_functiondef('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)'::regprocedure) LIKE '%price override rejected%' AS legacy_sale_rejects_employee_override,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%Catalog retail is the default charged price%' AS quick_sale_defaults_catalog_price,
       pg_get_functiondef('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)'::regprocedure) LIKE '%Catalog retail is the default charged total%' AS legacy_sale_defaults_catalog_total,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%catalog price required%' AS quick_sale_requires_catalog_price,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%v_vat numeric(6, 4) := 0.1800%' AS quick_sale_keeps_vat,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%cost_snapshot_ils%' AS quick_sale_keeps_cost_snapshot,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%salesperson_employee_id%' AS quick_sale_keeps_seller,
       pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure) LIKE '%SET quantity = v_stock - v_qty%' AS quick_sale_updates_quantity_only;

SELECT pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer,text[])'::regprocedure) LIKE '%manager_session_is_valid%' AS inventory_page_gates_manager_cost,
       pg_get_functiondef('public.operational_inventory_row(jsonb)'::regprocedure) LIKE '%''cost''%' AS operational_row_includes_cost,
       pg_get_functiondef('public.employee_sales_report(uuid,timestamptz,timestamptz)'::regprocedure) LIKE '%line_revenue_gross_ils%' AS seller_report_uses_actual_revenue;

SELECT has_column_privilege('authenticated', 'public.products', 'cost', 'SELECT') AS authenticated_cost_select,
       has_column_privilege('anon', 'public.products', 'cost', 'SELECT') AS anon_cost_select,
       has_column_privilege('authenticated', 'public.products', 'price', 'UPDATE') AS authenticated_price_update,
       has_function_privilege('authenticated', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', 'EXECUTE') AS employee_quick_sale_execute,
       has_function_privilege('authenticated', 'public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)', 'EXECUTE') AS employee_legacy_sale_execute,
       has_function_privilege('authenticated', 'public.manager_product_costs(uuid,uuid[])', 'EXECUTE') AS authenticated_manager_costs_execute;
