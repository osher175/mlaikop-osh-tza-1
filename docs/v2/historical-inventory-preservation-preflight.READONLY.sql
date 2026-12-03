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

-- Production compatibility for the functions this migration replaces.
-- Compare each fingerprint with the expected pre-HI.1 body before applying.
-- A missing function is reported and is not treated as a match.
SELECT p.proname,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer,
       p.proconfig AS search_path_config,
       md5(pg_get_functiondef(p.oid)) AS definition_md5
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'complete_quick_sale',
    'reverse_quick_sale',
    'reverse_inventory_action',
    'record_legacy_sale',
    'record_customer_return'
  )
ORDER BY p.proname, identity_arguments;

SELECT routine_name,
       grantee,
       privilege_type
FROM information_schema.routine_privileges
WHERE routine_schema = 'public'
  AND routine_name IN (
    'complete_quick_sale',
    'reverse_quick_sale',
    'reverse_inventory_action',
    'record_legacy_sale',
    'record_customer_return'
  )
ORDER BY routine_name, grantee, privilege_type;

SELECT
  to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NOT NULL AS quick_sale_exists,
  CASE
    WHEN to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NULL THEN 'missing'
    WHEN position('list_unit_gross_ils' IN pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)) = 0
      THEN 'mismatch: list-price snapshot is absent'
    WHEN position('quantity_before' IN pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)) > 0
      THEN 'mismatch: quantity span is already present'
    ELSE 'expected pre-HI.1 list-price snapshot'
  END AS quick_sale_verdict,
  to_regprocedure('public.reverse_quick_sale(uuid,uuid)') IS NOT NULL AS reverse_quick_sale_exists,
  CASE
    WHEN to_regprocedure('public.reverse_quick_sale(uuid,uuid)') IS NULL THEN 'missing'
    WHEN position('full reversal is closed after a partial return' IN pg_get_functiondef('public.reverse_quick_sale(uuid,uuid)'::regprocedure)) = 0
      THEN 'mismatch: customer-return reversal restriction is absent'
    WHEN position('quantity_before' IN pg_get_functiondef('public.reverse_quick_sale(uuid,uuid)'::regprocedure)) > 0
      THEN 'mismatch: quantity span is already present'
    ELSE 'expected pre-HI.1 reversal with the customer-return restriction'
  END AS reverse_quick_sale_verdict,
  to_regprocedure('public.reverse_inventory_action(uuid)') IS NOT NULL AS reverse_inventory_exists,
  CASE
    WHEN to_regprocedure('public.reverse_inventory_action(uuid)') IS NULL THEN 'missing'
    WHEN position('Undo window (10 minutes) has expired' IN pg_get_functiondef('public.reverse_inventory_action(uuid)'::regprocedure)) = 0
      THEN 'mismatch: reversal window is absent'
    WHEN position('quantity_before' IN pg_get_functiondef('public.reverse_inventory_action(uuid)'::regprocedure)) > 0
      THEN 'mismatch: quantity span is already present'
    ELSE 'expected pre-HI.1 reversal'
  END AS reverse_inventory_verdict,
  to_regprocedure('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)') IS NOT NULL AS legacy_sale_exists,
  to_regprocedure('public.record_customer_return(uuid,uuid,integer,uuid,text,text)') IS NOT NULL AS customer_return_six_arg_exists;

ROLLBACK;
