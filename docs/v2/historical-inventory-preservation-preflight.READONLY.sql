-- HI.1 read-only production preflight. This script does not change data.
-- Run it before historical-inventory-preservation.UNAPPLIED.sql.
-- Apply only when every verdict below is expected, legacy_sale is expected or
-- absent, orphan_movements is 0, the archive columns and cost table are absent,
-- both deprecated views are absent, and the dependency query returns no rows.
-- The migration aborts on the same function mismatches.

BEGIN;
SET TRANSACTION READ ONLY;

SELECT c.conname AS inventory_product_fk,
       c.confdeltype AS delete_action,
       c.convalidated AS validated
FROM pg_constraint c
JOIN pg_class t ON t.oid = c.conrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = ANY (c.conkey)
WHERE n.nspname = 'public'
  AND t.relname = 'inventory_actions'
  AND c.contype = 'f'
  AND a.attname = 'product_id';

SELECT COUNT(*) AS orphan_movements
FROM public.inventory_actions a
WHERE a.product_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.products p WHERE p.id = a.product_id);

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

SELECT column_name
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'inventory_actions'
  AND column_name IN ('quantity_before', 'quantity_after')
ORDER BY column_name;

SELECT to_regclass('public.product_cost_events') AS cost_events_table,
       to_regclass('public.products_automation_view') AS automation_view,
       to_regclass('public.stale_products') AS stale_products_view;

SELECT conname, pg_get_constraintdef(oid) AS definition
FROM pg_constraint
WHERE conrelid = 'public.products'::regclass
  AND contype = 'u'
  AND pg_get_constraintdef(oid) ILIKE '%barcode%';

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
    'record_customer_return',
    'execute_inventory_transaction',
    'post_purchase_receipt',
    'inventory_products_page',
    'inventory_stock_counts',
    'products_needing_notifications',
    'search_products',
    'get_product_autocomplete',
    'audit_products_changes'
  )
ORDER BY p.proname, identity_arguments;

SELECT routine_name, grantee, privilege_type
FROM information_schema.routine_privileges
WHERE routine_schema = 'public'
  AND routine_name IN (
    'complete_quick_sale',
    'reverse_quick_sale',
    'reverse_inventory_action',
    'record_legacy_sale',
    'record_customer_return',
    'execute_inventory_transaction',
    'post_purchase_receipt',
    'inventory_products_page',
    'inventory_stock_counts',
    'products_needing_notifications',
    'search_products',
    'get_product_autocomplete'
  )
ORDER BY routine_name, grantee, privilege_type;

SELECT pg_describe_object(dep.classid, dep.objid, dep.objsubid) AS dependent_object,
       p.proname AS referenced_function,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments
FROM pg_depend dep
JOIN pg_proc p ON p.oid = dep.refobjid
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND dep.deptype = 'n'
  AND p.proname IN (
    'complete_quick_sale',
    'reverse_quick_sale',
    'reverse_inventory_action',
    'record_customer_return'
  )
ORDER BY p.proname, dependent_object;

SELECT
  CASE
    WHEN to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NULL THEN 'missing'
    WHEN position('list_unit_gross_ils' IN pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)) = 0
      OR position('quantity_before' IN pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS quick_sale,
  CASE
    WHEN to_regprocedure('public.reverse_quick_sale(uuid,uuid)') IS NULL THEN 'missing'
    WHEN position('quantity_before' IN pg_get_functiondef('public.reverse_quick_sale(uuid,uuid)'::regprocedure)) > 0
      OR (
        position('full reversal is closed after a partial return' IN pg_get_functiondef('public.reverse_quick_sale(uuid,uuid)'::regprocedure)) = 0
        AND position('quick sale reversal' IN pg_get_functiondef('public.reverse_quick_sale(uuid,uuid)'::regprocedure)) = 0
      ) THEN 'mismatch'
    ELSE 'expected'
  END AS reverse_quick_sale,
  CASE
    WHEN to_regprocedure('public.reverse_inventory_action(uuid)') IS NULL THEN 'missing'
    WHEN position('quantity_before' IN pg_get_functiondef('public.reverse_inventory_action(uuid)'::regprocedure)) > 0
      OR position('Undo window (10 minutes) has expired' IN pg_get_functiondef('public.reverse_inventory_action(uuid)'::regprocedure)) = 0 THEN 'mismatch'
    ELSE 'expected'
  END AS reverse_inventory,
  CASE
    WHEN to_regprocedure('public.reverse_inventory_action(uuid,boolean)') IS NOT NULL
      OR to_regprocedure('public.reverse_quick_sale(uuid,uuid,boolean)') IS NOT NULL
      OR to_regprocedure('public.record_customer_return(uuid,uuid,integer,uuid,text,text,boolean)') IS NOT NULL THEN 'mismatch'
    ELSE 'expected'
  END AS reactivation_signatures_absent,
  CASE
    WHEN to_regprocedure('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)') IS NULL THEN 'absent'
    WHEN position('legacy_sale' IN pg_get_functiondef('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)'::regprocedure)) = 0
      OR position('quantity_before' IN pg_get_functiondef('public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS legacy_sale,
  CASE
    WHEN to_regprocedure('public.record_customer_return(uuid,uuid,integer,uuid,text,text)') IS NULL THEN 'missing'
    WHEN position('customer_return' IN pg_get_functiondef('public.record_customer_return(uuid,uuid,integer,uuid,text,text)'::regprocedure)) = 0
      OR position('financial_refund' IN pg_get_functiondef('public.record_customer_return(uuid,uuid,integer,uuid,text,text)'::regprocedure)) = 0
      OR position('quantity_before' IN pg_get_functiondef('public.record_customer_return(uuid,uuid,integer,uuid,text,text)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS customer_return,
  CASE
    WHEN to_regprocedure('public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)') IS NULL THEN 'missing'
    WHEN position('is_active_business_actor' IN pg_get_functiondef('public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)'::regprocedure)) = 0
      OR position('adjust' IN pg_get_functiondef('public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)'::regprocedure)) = 0
      OR position('quantity_before' IN pg_get_functiondef('public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS stock_transaction,
  CASE
    WHEN to_regprocedure('public.post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)') IS NULL THEN 'missing'
    WHEN position('access denied' IN pg_get_functiondef('public.post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)'::regprocedure)) = 0
      OR position('stock_before' IN pg_get_functiondef('public.post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)'::regprocedure)) = 0
      OR position('quantity_before' IN pg_get_functiondef('public.post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS purchase_receipt,
  CASE
    WHEN to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer)') IS NULL THEN 'missing'
    WHEN position('is_business_member' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) = 0
      OR position('eff_threshold' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) = 0
      OR position('access denied' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) = 0
      OR position('archived_at' IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS inventory_page,
  CASE
    WHEN to_regprocedure('public.inventory_stock_counts(uuid)') IS NULL THEN 'missing'
    WHEN position('is_business_member' IN pg_get_functiondef('public.inventory_stock_counts(uuid)'::regprocedure)) = 0
      OR position('totalUnits' IN pg_get_functiondef('public.inventory_stock_counts(uuid)'::regprocedure)) = 0
      OR position('archived_at' IN pg_get_functiondef('public.inventory_stock_counts(uuid)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS stock_counts,
  CASE
    WHEN to_regprocedure('public.products_needing_notifications(uuid,boolean,integer,boolean,integer,integer)') IS NULL THEN 'missing'
    WHEN position('is_business_member' IN pg_get_functiondef('public.products_needing_notifications(uuid,boolean,integer,boolean,integer,integer)'::regprocedure)) = 0
      OR position('needs_expiration' IN pg_get_functiondef('public.products_needing_notifications(uuid,boolean,integer,boolean,integer,integer)'::regprocedure)) = 0
      OR position('archived_at' IN pg_get_functiondef('public.products_needing_notifications(uuid,boolean,integer,boolean,integer,integer)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS notifications,
  CASE
    WHEN to_regprocedure('public.search_products(text,uuid,integer)') IS NULL THEN 'missing'
    WHEN position('can_access_business_analytics' IN pg_get_functiondef('public.search_products(text,uuid,integer)'::regprocedure)) = 0
      OR position('search_rank' IN pg_get_functiondef('public.search_products(text,uuid,integer)'::regprocedure)) = 0
      OR position('access denied for this business' IN pg_get_functiondef('public.search_products(text,uuid,integer)'::regprocedure)) = 0
      OR position('archived_at' IN pg_get_functiondef('public.search_products(text,uuid,integer)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS search_products,
  CASE
    WHEN to_regprocedure('public.get_product_autocomplete(text,uuid,integer)') IS NULL THEN 'missing'
    WHEN position('can_access_business_analytics' IN pg_get_functiondef('public.get_product_autocomplete(text,uuid,integer)'::regprocedure)) = 0
      OR position('suggestion' IN pg_get_functiondef('public.get_product_autocomplete(text,uuid,integer)'::regprocedure)) = 0
      OR position('archived_at' IN pg_get_functiondef('public.get_product_autocomplete(text,uuid,integer)'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS autocomplete,
  CASE
    WHEN to_regprocedure('public.audit_products_changes()') IS NULL THEN 'missing'
    WHEN position('product_created' IN pg_get_functiondef('public.audit_products_changes()'::regprocedure)) = 0
      OR position('product_updated' IN pg_get_functiondef('public.audit_products_changes()'::regprocedure)) = 0
      OR position('product_deleted' IN pg_get_functiondef('public.audit_products_changes()'::regprocedure)) = 0
      OR position('product_reactivated' IN pg_get_functiondef('public.audit_products_changes()'::regprocedure)) > 0 THEN 'mismatch'
    ELSE 'expected'
  END AS product_audit;

SELECT name,
       CASE
         WHEN to_regprocedure(signature) IS NULL THEN 'missing'
         WHEN md5(pg_get_functiondef(signature::regprocedure)) = fingerprint THEN 'match'
         ELSE 'mismatch'
       END AS fingerprint_verdict,
       fingerprint AS approved_fingerprint
FROM (VALUES
  ('complete_quick_sale', 'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)', '11162807aa387af9beda604ef555a845'),
  ('reverse_quick_sale', 'public.reverse_quick_sale(uuid,uuid)', '2d00eb384d9b16308a72b0f2995e9fd5'),
  ('reverse_inventory_action', 'public.reverse_inventory_action(uuid)', '2b4e5aab781bbe494d95a642457dd676'),
  ('record_legacy_sale', 'public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)', '682f36269b783c9470acef6fef278080'),
  ('record_customer_return', 'public.record_customer_return(uuid,uuid,integer,uuid,text,text)', '199f593c7f446d44cb1ae271581521ab'),
  ('execute_inventory_transaction', 'public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)', 'da6edad9116597c67eb67109bdfc6926'),
  ('post_purchase_receipt', 'public.post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)', '7ae2039aee31a9f7b148bc69dd752dd6'),
  ('inventory_products_page', 'public.inventory_products_page(uuid,text,text,integer,integer)', '640cb7c062f89dbc45af7a00bf43332b'),
  ('inventory_stock_counts', 'public.inventory_stock_counts(uuid)', '8150c682c12f18b0c4cdcba60480778f'),
  ('products_needing_notifications', 'public.products_needing_notifications(uuid,boolean,integer,boolean,integer,integer)', 'ecc1f6f2327ad9021e707ed1b6ab86a8'),
  ('search_products', 'public.search_products(text,uuid,integer)', '4a978e2d7be65bb44c1bae311438ce29'),
  ('get_product_autocomplete', 'public.get_product_autocomplete(text,uuid,integer)', '94b1e7e78878c9557d22590fcd0639c5'),
  ('audit_products_changes', 'public.audit_products_changes()', '19bbb40fa280112e2919da934c876af6')
) AS approved(name, signature, fingerprint);

ROLLBACK;
