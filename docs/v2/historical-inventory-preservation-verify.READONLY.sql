-- HI.1 read-only post-application verification.
-- Compare products and inventory_actions counts with the preflight output.
-- This script does not change data.

BEGIN;
SET TRANSACTION READ ONLY;

SELECT c.conname AS inventory_product_fk,
       c.confdeltype AS delete_action
FROM pg_constraint c
JOIN pg_class t ON t.oid = c.conrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = ANY (c.conkey)
WHERE n.nspname = 'public'
  AND t.relname = 'inventory_actions'
  AND c.contype = 'f'
  AND a.attname = 'product_id';

SELECT
  (SELECT COUNT(*) FROM public.products) AS products,
  (SELECT COUNT(*) FROM public.products WHERE quantity > 0) AS positive_quantity_products,
  (SELECT COUNT(*) FROM public.inventory_actions) AS inventory_actions,
  (SELECT COUNT(*) FROM public.product_cost_events) AS cost_events,
  (SELECT COUNT(*) FROM public.product_cost_events WHERE evidence_kind = 'migration_baseline') AS baseline_events,
  (SELECT COUNT(*) FROM public.product_cost_events WHERE evidence_kind = 'observed_change') AS observed_cost_events,
  (SELECT COUNT(*) FROM public.products WHERE archived_at IS NOT NULL) AS archived_products,
  (SELECT COUNT(*) FROM public.inventory_actions WHERE quantity_before IS NOT NULL) AS spanned_movements;

SELECT position('לא ניתן להעביר לארכיון מוצר עם מלאי רשום' in pg_get_functiondef('public.archive_product(uuid, text)'::regprocedure)) > 0
  AS archive_rejects_positive_stock;

SELECT has_function_privilege('anon', 'public.archive_product(uuid, text)', 'EXECUTE') AS anon_can_archive,
       has_function_privilege('authenticated', 'public.archive_product(uuid, text)', 'EXECUTE') AS member_can_archive,
       has_function_privilege('anon', 'public.reactivate_product(uuid, text)', 'EXECUTE') AS anon_can_reactivate,
       has_function_privilege('authenticated', 'public.reactivate_product(uuid, text)', 'EXECUTE') AS member_can_reactivate,
       has_table_privilege('authenticated', 'public.product_cost_events', 'UPDATE') AS member_can_update_cost_events,
       has_table_privilege('authenticated', 'public.product_cost_events', 'DELETE') AS member_can_delete_cost_events;

SELECT position('archived_at IS NULL' in pg_get_functiondef('public.inventory_products_page(uuid, text, text, integer, integer)'::regprocedure)) > 0
  AS active_page_excludes_archived;

SELECT position('product_reactivated' in pg_get_functiondef('public.audit_products_changes()'::regprocedure)) > 0
  AS reactivation_is_audited,
       position('ARCHIVED_PRODUCT' in pg_get_functiondef('public.record_customer_return(uuid, uuid, integer, uuid, text, text, boolean)'::regprocedure)) > 0
  AS customer_return_requires_reactivation_approval,
       position('ARCHIVED_PRODUCT' in pg_get_functiondef('public.reverse_inventory_action(uuid, boolean)'::regprocedure)) > 0
  AS reversal_requires_reactivation_approval,
       position('ARCHIVED_PRODUCT' in pg_get_functiondef('public.reverse_quick_sale(uuid, uuid, boolean)'::regprocedure)) > 0
  AS quick_sale_reversal_requires_reactivation_approval;

SELECT position('ON DELETE RESTRICT' in pg_get_constraintdef(c.oid)) > 0 AS ledger_restricts_product_delete
FROM pg_constraint c
JOIN pg_class t ON t.oid = c.conrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
WHERE n.nspname = 'public'
  AND t.relname = 'inventory_actions'
  AND c.conname = 'inventory_actions_product_id_fkey';

SELECT to_regclass('public.products_automation_view') AS automation_view,
       to_regclass('public.stale_products') AS stale_products_view,
       (SELECT COUNT(*) FROM public.product_cost_events WHERE evidence_kind = 'migration_baseline' AND source = 'migration_baseline') AS baseline_observations,
       (SELECT COUNT(*) FROM public.product_cost_events WHERE evidence_kind = 'migration_baseline' AND previous_cost IS NOT NULL) AS baseline_rows_with_previous_cost;

SELECT position('archived_at' in pg_get_functiondef('public.search_products(text,uuid,integer)'::regprocedure)) > 0 AS search_excludes_archived,
       position('archived_at' in pg_get_functiondef('public.get_product_autocomplete(text,uuid,integer)'::regprocedure)) > 0 AS autocomplete_excludes_archived,
       position('archived_at' in pg_get_functiondef('public.inventory_stock_counts(uuid)'::regprocedure)) > 0 AS counts_exclude_archived,
       position('can_access_business_analytics' in pg_get_functiondef('public.search_products(text,uuid,integer)'::regprocedure)) > 0 AS search_keeps_membership_gate,
       position('is_active_business_actor' in pg_get_functiondef('public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)'::regprocedure)) > 0 AS stock_transaction_keeps_actor_gate;

SELECT has_function_privilege('anon', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', 'EXECUTE') AS anon_can_sell,
       has_function_privilege('public', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', 'EXECUTE') AS public_can_sell,
       has_function_privilege('anon', 'public.reverse_quick_sale(uuid,uuid,boolean)', 'EXECUTE') AS anon_can_reverse_sale,
       has_function_privilege('anon', 'public.reverse_inventory_action(uuid,boolean)', 'EXECUTE') AS anon_can_reverse_action,
       has_function_privilege('anon', 'public.archive_product(uuid,text)', 'EXECUTE') AS anon_can_archive,
       has_function_privilege('anon', 'public.reactivate_product(uuid,text)', 'EXECUTE') AS anon_can_reactivate,
       has_function_privilege('anon', 'public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)', 'EXECUTE') AS anon_can_adjust_stock,
       has_table_privilege('anon', 'public.product_cost_events', 'SELECT') AS anon_can_read_cost_events;

ROLLBACK;
