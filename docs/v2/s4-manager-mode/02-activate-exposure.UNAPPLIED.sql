-- UNAPPLIED. Do not copy into supabase/migrations and do not run on production
-- until S3 activation, S4 frontend, and a current recovery point exist.
--
-- Closes remaining S4 exposure paths that S3 left on tenant policies.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $audit$
BEGIN
  IF to_regclass('public.audit_logs') IS NOT NULL THEN
    EXECUTE 'DROP POLICY IF EXISTS audit_logs_select_manager ON public.audit_logs';
    EXECUTE $policy$
      CREATE POLICY audit_logs_select_manager
        ON public.audit_logs
        AS RESTRICTIVE
        FOR SELECT
        TO authenticated
        USING (
          business_id IS NULL
          OR public.manager_session_is_valid(business_id)
        )
    $policy$;
  END IF;
END;
$audit$;

DO $realtime$
DECLARE
  v_table text;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    FOREACH v_table IN ARRAY ARRAY[
      'products',
      'inventory_actions',
      'sale_lines',
      'sale_transactions',
      'product_cost_events',
      'audit_logs',
      'inventory_lots',
      'import_order_items',
      'purchase_order_lines',
      'supplier_quotes'
    ]
    LOOP
      IF EXISTS (
        SELECT 1
        FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = v_table
      ) THEN
        EXECUTE format('ALTER PUBLICATION supabase_realtime DROP TABLE public.%I', v_table);
      END IF;
    END LOOP;
  END IF;
END;
$realtime$;

COMMIT;
