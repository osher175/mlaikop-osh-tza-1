-- READONLY. Do not apply. Do not copy into supabase/migrations.
-- S7 manager editor preflight. Confirms Manager Mode activation is present
-- and the editor RPC is not installed yet.

SELECT to_regprocedure('public.manager_require_session(uuid)') IS NOT NULL AS manager_require_session,
       to_regprocedure('public.set_product_purchase_cost(uuid,uuid,numeric)') IS NOT NULL AS purchase_cost_rpc,
       to_regprocedure('public.catalog_set_product_manufacturer(uuid,uuid,uuid)') IS NOT NULL AS manufacturer_inner,
       to_regprocedure('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)') IS NOT NULL AS manufacturer_at,
       to_regprocedure('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamp with time zone)') IS NOT NULL AS confirm_technical_at,
       to_regprocedure('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamp with time zone)') IS NOT NULL AS confirm_performance_at,
       to_regprocedure('public.register_catalog_manufacturer(uuid,text,text[])') IS NOT NULL AS register_manufacturer,
       to_regprocedure('public.register_catalog_tire_model(uuid,uuid,text,text[])') IS NOT NULL AS register_model,
       to_regclass('public.product_tire_specs') IS NOT NULL AS specs_table,
       to_regclass('public.product_thresholds') IS NOT NULL AS thresholds_table;

SELECT to_regprocedure('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)') IS NULL AS editor_rpc_absent;

SELECT EXISTS (
  SELECT 1 FROM pg_trigger
  WHERE tgname = 'manager_products_browser_write'
    AND tgrelid = 'public.products'::regclass
) AS products_browser_guard;

SELECT has_table_privilege('authenticated', 'public.products', 'UPDATE') AS authenticated_products_table_update,
       has_column_privilege('authenticated', 'public.products', 'cost', 'UPDATE') AS authenticated_cost_update,
       has_column_privilege('authenticated', 'public.products', 'name', 'UPDATE') AS authenticated_name_update,
       has_column_privilege('authenticated', 'public.products', 'price', 'UPDATE') AS authenticated_price_update,
       has_column_privilege('authenticated', 'public.products', 'barcode', 'UPDATE') AS authenticated_barcode_update,
       has_column_privilege('authenticated', 'public.products', 'quantity', 'UPDATE') AS authenticated_quantity_update,
       has_column_privilege('authenticated', 'public.product_tire_specs', 'width_mm', 'UPDATE') AS authenticated_spec_width_update,
       has_table_privilege('authenticated', 'public.product_tire_specs', 'DELETE') AS authenticated_spec_delete,
       has_table_privilege('authenticated', 'public.product_thresholds', 'UPDATE') AS authenticated_threshold_update;

SELECT has_function_privilege('authenticated', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', 'EXECUTE') AS employee_quick_sale_execute;
