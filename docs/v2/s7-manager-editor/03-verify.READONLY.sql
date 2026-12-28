-- READONLY. Do not apply. Do not copy into supabase/migrations.
-- S7 manager editor verification after isolated apply.

SELECT to_regprocedure('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)') IS NOT NULL AS editor_rpc_present;

SELECT pg_get_functiondef('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)'::regprocedure) LIKE '%manager_require_session%' AS editor_requires_manager,
       pg_get_functiondef('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)'::regprocedure) LIKE '%set_product_purchase_cost%' AS editor_uses_purchase_cost,
       pg_get_functiondef('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)'::regprocedure) LIKE '%catalog_set_product_manufacturer_at%' AS editor_uses_manufacturer_guard,
       pg_get_functiondef('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)'::regprocedure) LIKE '%confirm_product_tire_specification_at%' AS editor_uses_technical_confirm,
       pg_get_functiondef('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)'::regprocedure) LIKE '%confirm_product_tire_performance_at%' AS editor_uses_performance_confirm,
       pg_get_functiondef('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)'::regprocedure) LIKE '%quantity stays on the inventory contract%' AS editor_rejects_quantity;

SELECT pg_get_functiondef('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'::regprocedure) LIKE '%manager_require_session%' AS manufacturer_requires_manager,
       pg_get_functiondef('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'::regprocedure) LIKE '%PT409%' AS manufacturer_keeps_pt409,
       pg_get_functiondef('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamp with time zone)'::regprocedure) LIKE '%manager_require_session%' AS technical_requires_manager,
       pg_get_functiondef('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamp with time zone)'::regprocedure) LIKE '%PT409%' AS technical_keeps_pt409,
       pg_get_functiondef('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamp with time zone)'::regprocedure) LIKE '%manager_require_session%' AS performance_requires_manager,
       pg_get_functiondef('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamp with time zone)'::regprocedure) LIKE '%PT409%' AS performance_keeps_pt409,
       pg_get_functiondef('public.register_catalog_manufacturer(uuid,text,text[])'::regprocedure) LIKE '%manager_require_session%' AS register_manufacturer_requires_manager,
       pg_get_functiondef('public.register_catalog_tire_model(uuid,uuid,text,text[])'::regprocedure) LIKE '%manager_require_session%' AS register_model_requires_manager;

SELECT has_function_privilege('authenticated', 'public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)', 'EXECUTE') AS authenticated_editor_execute,
       has_function_privilege('anon', 'public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)', 'EXECUTE') AS anon_editor_execute,
       has_function_privilege('authenticated', 'public.catalog_set_product_manufacturer(uuid,uuid,uuid)', 'EXECUTE') AS authenticated_inner_manufacturer_execute,
       has_function_privilege('authenticated', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', 'EXECUTE') AS employee_quick_sale_execute,
       has_function_privilege('authenticated', 'public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)', 'EXECUTE') AS inventory_rpc_execute,
       has_function_privilege('authenticated', 'public.set_product_purchase_cost(uuid,uuid,numeric)', 'EXECUTE') AS purchase_cost_execute;

SELECT has_table_privilege('authenticated', 'public.products', 'UPDATE') AS authenticated_products_table_update,
       has_column_privilege('authenticated', 'public.products', 'cost', 'UPDATE') AS authenticated_cost_update,
       has_column_privilege('authenticated', 'public.products', 'name', 'UPDATE') AS authenticated_name_update,
       has_column_privilege('authenticated', 'public.products', 'price', 'UPDATE') AS authenticated_price_update,
       has_column_privilege('authenticated', 'public.products', 'barcode', 'UPDATE') AS authenticated_barcode_update,
       has_column_privilege('authenticated', 'public.products', 'quantity', 'UPDATE') AS authenticated_quantity_update,
       has_table_privilege('authenticated', 'public.product_tire_specs', 'SELECT') AS authenticated_spec_select,
       has_table_privilege('authenticated', 'public.product_tire_specs', 'INSERT') AS authenticated_spec_insert,
       has_table_privilege('authenticated', 'public.product_tire_specs', 'UPDATE') AS authenticated_spec_update,
       has_table_privilege('authenticated', 'public.product_tire_specs', 'DELETE') AS authenticated_spec_delete,
       has_column_privilege('authenticated', 'public.product_tire_specs', 'width_mm', 'UPDATE') AS authenticated_spec_width_update,
       has_column_privilege('authenticated', 'public.product_tire_specs', 'width_mm', 'INSERT') AS authenticated_spec_width_insert,
       has_table_privilege('authenticated', 'public.product_thresholds', 'SELECT') AS authenticated_threshold_select,
       has_table_privilege('authenticated', 'public.product_thresholds', 'INSERT') AS authenticated_threshold_insert,
       has_table_privilege('authenticated', 'public.product_thresholds', 'UPDATE') AS authenticated_threshold_update,
       has_table_privilege('authenticated', 'public.product_thresholds', 'DELETE') AS authenticated_threshold_delete;

SELECT EXISTS (
  SELECT 1 FROM pg_trigger
  WHERE tgname = 'manager_products_browser_write'
    AND tgrelid = 'public.products'::regclass
) AS products_browser_guard,
EXISTS (
  SELECT 1 FROM pg_trigger
  WHERE tgname = 'product_tire_specs_before_write'
    AND tgrelid = 'public.product_tire_specs'::regclass
) AS spec_guard,
EXISTS (
  SELECT 1 FROM pg_trigger
  WHERE tgname = 'product_tire_specs_audit'
    AND tgrelid = 'public.product_tire_specs'::regclass
) AS spec_audit;
