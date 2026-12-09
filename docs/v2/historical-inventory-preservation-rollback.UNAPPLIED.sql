-- HI.1 rollback. Valid only before any product is archived, any observed cost
-- change exists, or any new movement stores quantity_before.
-- Migration baseline observations are removed with the cost table and do not
-- block this rollback. A later cost change, an archive, or a quantity span does.
-- After one of those exists, restore the database backup instead of running this file.
-- This replays the function definitions and privileges captured at the start of
-- the forward migration. A hardcoded copy is not an exact restoration.

BEGIN;
-- Restored receipt and catalog functions mention tables that are absent from
-- the disposable schema. Production has those tables. Body checks stay off so
-- this restore can be parsed in both places.
SET check_function_bodies = off;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.products WHERE archived_at IS NOT NULL) THEN
    RAISE EXCEPTION 'rollback refused: a product is archived';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.audit_logs
    WHERE action_type IN ('product_archived', 'product_reactivated')
  ) THEN
    RAISE EXCEPTION 'rollback refused: archival lifecycle evidence exists';
  END IF;
  IF to_regclass('public.product_cost_events') IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM public.product_cost_events
       WHERE evidence_kind IS DISTINCT FROM 'migration_baseline'
     ) THEN
    RAISE EXCEPTION 'rollback refused: cost evidence exists';
  END IF;
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'inventory_actions' AND column_name = 'quantity_before'
  ) AND EXISTS (SELECT 1 FROM public.inventory_actions WHERE quantity_before IS NOT NULL) THEN
    RAISE EXCEPTION 'rollback refused: a movement quantity span exists';
  END IF;
END $$;

DROP TRIGGER IF EXISTS products_protect_archive_columns ON public.products;
DROP TRIGGER IF EXISTS products_reject_archived_quantity_change ON public.products;
DROP TRIGGER IF EXISTS products_preserve_history ON public.products;
DROP TRIGGER IF EXISTS trg_record_product_cost_event ON public.products;
DROP TRIGGER IF EXISTS product_cost_events_immutable ON public.product_cost_events;
DROP TRIGGER IF EXISTS inventory_actions_span_matches_stock ON public.inventory_actions;
DROP TRIGGER IF EXISTS inventory_actions_preserve_span ON public.inventory_actions;

DO $hi1_drop_commitment_triggers$
BEGIN
  IF to_regclass('public.purchase_order_lines') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS purchase_lines_reject_archived_commitment ON public.purchase_order_lines;
  END IF;
  IF to_regclass('public.import_order_items') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS import_items_reject_archived_commitment ON public.import_order_items;
  END IF;
  IF to_regclass('public.inventory_reservations') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS reservations_reject_archived_commitment ON public.inventory_reservations;
  END IF;
END;
$hi1_drop_commitment_triggers$;

DROP FUNCTION IF EXISTS public.reactivate_product(uuid, text);
DROP FUNCTION IF EXISTS public.archive_product(uuid, text);
DROP FUNCTION IF EXISTS public.product_identity_snapshot(uuid, uuid, text, text, uuid, uuid, uuid, integer, numeric, numeric);
DROP FUNCTION IF EXISTS public.products_protect_archive_columns();
DROP FUNCTION IF EXISTS public.products_reject_archived_commitment();
DROP FUNCTION IF EXISTS public.products_reject_archived_quantity_change();
DROP FUNCTION IF EXISTS public.products_preserve_history();
DROP FUNCTION IF EXISTS public.inventory_actions_span_matches_stock();
DROP FUNCTION IF EXISTS public.record_product_cost_event();
DROP FUNCTION IF EXISTS public.product_cost_events_immutable();
DROP FUNCTION IF EXISTS public.inventory_actions_preserve_span();

-- Production already has record_legacy_sale. Rollback replays the definitions
-- and privileges captured before HI.1 replaced them. It does not install a
-- different saved copy and it does not drop that function.
DROP FUNCTION IF EXISTS public.reverse_inventory_action(uuid, boolean);
DROP FUNCTION IF EXISTS public.reverse_quick_sale(uuid, uuid, boolean);
DROP FUNCTION IF EXISTS public.record_customer_return(uuid, uuid, integer, uuid, text, text, boolean);
DROP TRIGGER IF EXISTS audit_products_trigger ON public.products;

DO $hi1_restore_functions$
DECLARE
  r record;
  g jsonb;
  v_grant record;
  v_md5 text;
BEGIN
  IF to_regclass('public.hi1_replaced_functions') IS NULL
     OR (SELECT COUNT(*) FROM public.hi1_replaced_functions) <> 13 THEN
    RAISE EXCEPTION 'rollback refused: captured production functions are missing';
  END IF;
  FOR r IN SELECT * FROM public.hi1_replaced_functions ORDER BY signature LOOP
    -- CREATE OR REPLACE cannot rename parameters. Drop the HI.1 signature
    -- first so the captured definition is restored exactly.
    EXECUTE format('DROP FUNCTION IF EXISTS %s', r.signature);
    EXECUTE r.function_def;
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role', r.signature);
    FOR v_grant IN
      SELECT CASE WHEN x.grantee = 0 THEN 'public' ELSE pg_get_userbyid(x.grantee) END AS grantee,
             x.privilege_type AS privilege
      FROM pg_proc p
      CROSS JOIN LATERAL aclexplode(p.proacl) AS x
      WHERE p.oid = r.signature::regprocedure
        AND p.proacl IS NOT NULL
    LOOP
      EXECUTE format(
        'REVOKE %s ON FUNCTION %s FROM %s',
        v_grant.privilege,
        r.signature,
        CASE WHEN v_grant.grantee = 'public' THEN 'PUBLIC' ELSE format('%I', v_grant.grantee) END
      );
    END LOOP;
    IF r.acl IS NULL THEN
      UPDATE pg_proc SET proacl = NULL WHERE oid = r.signature::regprocedure;
    ELSE
      FOR g IN SELECT value FROM jsonb_array_elements(r.acl) LOOP
        IF g->>'grantor' IS NULL THEN
          RAISE EXCEPTION 'rollback refused: % is missing a captured grantor', r.signature;
        END IF;
        -- PostgreSQL 15 rejects GRANTED BY for any role except the current
        -- user. Assuming the captured grantor records that same grantor.
        EXECUTE format('SET LOCAL ROLE %I', g->>'grantor');
        EXECUTE format(
          'GRANT %s ON FUNCTION %s TO %s%s',
          g->>'privilege',
          r.signature,
          CASE WHEN g->>'grantee' = 'public' THEN 'PUBLIC' ELSE format('%I', g->>'grantee') END,
          CASE WHEN COALESCE((g->>'grantable')::boolean, false) THEN ' WITH GRANT OPTION' ELSE '' END
        );
        EXECUTE 'RESET ROLE';
      END LOOP;
    END IF;
    EXECUTE format('ALTER FUNCTION %s OWNER TO %I', r.signature, r.owner_name);
    v_md5 := md5(pg_get_functiondef(r.signature::regprocedure));
    IF v_md5 IS DISTINCT FROM md5(r.function_def) THEN
      RAISE EXCEPTION 'rollback refused: % was not restored exactly', r.signature;
    END IF;
  END LOOP;
END;
$hi1_restore_functions$;

DO $hi1_restore_audit_trigger$
DECLARE
  v_def text;
BEGIN
  IF to_regclass('public.hi1_replaced_triggers') IS NULL THEN
    RAISE EXCEPTION 'rollback refused: captured trigger metadata is missing';
  END IF;
  SELECT trigger_def INTO v_def
  FROM public.hi1_replaced_triggers
  WHERE trigger_name = 'audit_products_trigger';
  IF v_def IS NOT NULL THEN
    EXECUTE v_def;
  END IF;
END;
$hi1_restore_audit_trigger$;

DROP TABLE public.hi1_replaced_functions;
DROP TABLE public.hi1_replaced_triggers;

DROP TABLE IF EXISTS public.product_cost_events;
DROP INDEX IF EXISTS public.idx_products_active_catalog;

ALTER TABLE public.products
  DROP COLUMN IF EXISTS archived_at,
  DROP COLUMN IF EXISTS archived_by,
  DROP COLUMN IF EXISTS archive_reason;

ALTER TABLE public.inventory_actions
  DROP COLUMN IF EXISTS quantity_before,
  DROP COLUMN IF EXISTS quantity_after;

ALTER TABLE public.inventory_actions DROP CONSTRAINT IF EXISTS inventory_actions_product_id_fkey;
ALTER TABLE public.inventory_actions
  ADD CONSTRAINT inventory_actions_product_id_fkey
  FOREIGN KEY (product_id) REFERENCES public.products(id) ON DELETE CASCADE;

COMMIT;
