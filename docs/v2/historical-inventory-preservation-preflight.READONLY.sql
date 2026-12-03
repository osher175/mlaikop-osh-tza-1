-- HI.1 read-only production preflight. This script does not change data.
-- Run it before historical-inventory-preservation.UNAPPLIED.sql.
-- Compare the printed counts with the post-application verification.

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
  (SELECT COUNT(*) FROM public.products WHERE quantity < 0) AS negative_quantity_products,
  (SELECT COUNT(*) FROM public.products WHERE quantity = 0) AS zero_quantity_products,
  (SELECT COUNT(*) FROM public.products WHERE cost IS NULL) AS missing_cost_products,
  (SELECT COUNT(*) FROM public.products WHERE cost = 0) AS zero_cost_products,
  (SELECT COUNT(*) FROM public.inventory_actions) AS inventory_actions,
  (SELECT COUNT(*) FROM public.audit_logs WHERE target_type = 'product') AS product_audit_rows;

SELECT column_name
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'products'
  AND column_name IN ('archived_at', 'archived_by', 'archive_reason')
ORDER BY column_name;

SELECT to_regclass('public.product_cost_events') AS cost_events_table;

SELECT pg_get_functiondef('public.audit_products_changes()'::regprocedure) AS current_product_audit;

ROLLBACK;
