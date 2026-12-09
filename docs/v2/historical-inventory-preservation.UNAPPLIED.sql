-- HI.1 historical inventory preservation. UNAPPLIED.
-- Do not run against production until the owner approves it.
-- Execution order:
--   1. historical-inventory-preservation-preflight.READONLY.sql
--   2. this file
--   3. historical-inventory-preservation-verify.READONLY.sql
-- Rollback, only before any archive, reactivation, observed cost change, or quantity span is stored:
--   historical-inventory-preservation-rollback.UNAPPLIED.sql
-- A migration baseline observation by itself does not block that rollback.
--
-- This file does not rewrite existing inventory_actions or audit_logs rows
-- and does not apply a sign rule. It records one opening cost observation
-- per product. That observation is the cost stored at this migration, including
-- a missing cost or a real zero. It is not an acquisition cost and it is not
-- evidence of any cost before this timestamp.

BEGIN;

-- Refuse an unexpected production function instead of replacing it.
-- The comparisons are the exact md5(pg_get_functiondef) values returned by the
-- approved production fingerprint query. A missing function, a different
-- signature, or a different fingerprint aborts before any object changes.
DO $hi1_function_guard$
DECLARE
  v_name text;
  v_sig text;
  v_expected text;
  v_md5 text;
BEGIN
  IF to_regprocedure('public.reverse_inventory_action(uuid,boolean)') IS NOT NULL
     OR to_regprocedure('public.reverse_quick_sale(uuid,uuid,boolean)') IS NOT NULL
     OR to_regprocedure('public.record_customer_return(uuid,uuid,integer,uuid,text,text,boolean)') IS NOT NULL THEN
    RAISE EXCEPTION 'a reactivation signature is already present'
      USING ERRCODE = '55000';
  END IF;

  FOR v_name, v_sig, v_expected IN
    SELECT * FROM (VALUES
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
    ) AS approved(name, signature, fingerprint)
  LOOP
    IF to_regprocedure(v_sig) IS NULL THEN
      RAISE EXCEPTION '% is missing' , v_name USING ERRCODE = '55000';
    END IF;
    v_md5 := md5(pg_get_functiondef(v_sig::regprocedure));
    IF v_md5 IS DISTINCT FROM v_expected THEN
      IF v_name = 'execute_inventory_transaction' THEN
        RAISE EXCEPTION 'execute_inventory_transaction is not the expected pre-HI.1 stock transaction. fingerprint % expected %', v_md5, v_expected USING ERRCODE = '55000';
      ELSIF v_name = 'post_purchase_receipt' THEN
        RAISE EXCEPTION 'post_purchase_receipt is not the expected pre-HI.1 receipt. fingerprint % expected %', v_md5, v_expected USING ERRCODE = '55000';
      ELSIF v_name = 'search_products' THEN
        RAISE EXCEPTION 'search_products is not the expected pre-HI.1 catalog search. fingerprint % expected %', v_md5, v_expected USING ERRCODE = '55000';
      ELSIF v_name = 'inventory_products_page' THEN
        RAISE EXCEPTION 'inventory_products_page is not the expected pre-HI.1 catalog page. fingerprint % expected %', v_md5, v_expected USING ERRCODE = '55000';
      ELSIF v_name = 'complete_quick_sale' THEN
        RAISE EXCEPTION 'complete_quick_sale is not the expected pre-HI.1 list-price snapshot. fingerprint % expected %', v_md5, v_expected USING ERRCODE = '55000';
      ELSE
        RAISE EXCEPTION '% fingerprint % does not match the approved production fingerprint %', v_name, v_md5, v_expected USING ERRCODE = '55000';
      END IF;
    END IF;
  END LOOP;
END;
$hi1_function_guard$;

-- The guard above is the only compatibility check. The previous marker
-- comparisons are not used. Captured definitions are the rollback source.
CREATE TABLE public.hi1_replaced_functions (
  signature text PRIMARY KEY,
  function_def text NOT NULL,
  owner_name text NOT NULL,
  acl jsonb
);
INSERT INTO public.hi1_replaced_functions (signature, function_def, owner_name, acl)
SELECT p.oid::regprocedure::text,
       pg_get_functiondef(p.oid),
       pg_get_userbyid(p.proowner),
       CASE WHEN p.proacl IS NULL THEN NULL ELSE (
         SELECT jsonb_agg(jsonb_build_object(
           'grantee', CASE WHEN x.grantee = 0 THEN 'public' ELSE pg_get_userbyid(x.grantee) END,
           'privilege', x.privilege_type,
           'grantable', x.is_grantable,
           'grantor', pg_get_userbyid(x.grantor)
         ) ORDER BY x.grantee, x.privilege_type, x.grantor)
         FROM aclexplode(p.proacl) AS x
       ) END
FROM pg_proc p
WHERE p.oid IN (
  'public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure,
  'public.reverse_quick_sale(uuid,uuid)'::regprocedure,
  'public.reverse_inventory_action(uuid)'::regprocedure,
  'public.record_legacy_sale(uuid,uuid,integer,numeric,uuid,text,uuid)'::regprocedure,
  'public.record_customer_return(uuid,uuid,integer,uuid,text,text)'::regprocedure,
  'public.execute_inventory_transaction(uuid,uuid,uuid,text,integer,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,uuid,text,text,text,uuid,jsonb)'::regprocedure,
  'public.post_purchase_receipt(uuid,uuid,uuid,uuid,jsonb,boolean)'::regprocedure,
  'public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure,
  'public.inventory_stock_counts(uuid)'::regprocedure,
  'public.products_needing_notifications(uuid,boolean,integer,boolean,integer,integer)'::regprocedure,
  'public.search_products(text,uuid,integer)'::regprocedure,
  'public.get_product_autocomplete(text,uuid,integer)'::regprocedure,
  'public.audit_products_changes()'::regprocedure
);
REVOKE ALL ON TABLE public.hi1_replaced_functions FROM PUBLIC, anon, authenticated, service_role;

-- The catalog audit trigger is dropped while its function is restored.
-- Keep the definition that was actually installed, including its absence.
CREATE TABLE public.hi1_replaced_triggers (
  trigger_name text PRIMARY KEY,
  trigger_def text NOT NULL
);
INSERT INTO public.hi1_replaced_triggers (trigger_name, trigger_def)
SELECT t.tgname, pg_get_triggerdef(t.oid, true)
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'products'
  AND t.tgname = 'audit_products_trigger'
  AND NOT t.tgisinternal;
REVOKE ALL ON TABLE public.hi1_replaced_triggers FROM PUBLIC, anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- Product identity stays on the row. Active catalog rows have no archive time.
-- ---------------------------------------------------------------------
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS archived_at timestamptz,
  ADD COLUMN IF NOT EXISTS archived_by uuid,
  ADD COLUMN IF NOT EXISTS archive_reason text;

COMMENT ON COLUMN public.products.archived_at IS
  'Set when the product leaves the active catalog. The row, its id, and its quantity stay. Null means active.';

CREATE INDEX IF NOT EXISTS idx_products_active_catalog
  ON public.products (business_id, created_at DESC)
  WHERE archived_at IS NULL;

-- ---------------------------------------------------------------------
-- Ledger rows keep their product. A physical delete cannot erase them.
-- ---------------------------------------------------------------------
DO $$
DECLARE
  v_name text;
BEGIN
  SELECT c.conname INTO v_name
  FROM pg_constraint c
  JOIN pg_class t ON t.oid = c.conrelid
  JOIN pg_namespace n ON n.oid = t.relnamespace
  JOIN pg_attribute a ON a.attrelid = t.oid AND a.attnum = ANY (c.conkey)
  WHERE n.nspname = 'public'
    AND t.relname = 'inventory_actions'
    AND c.contype = 'f'
    AND a.attname = 'product_id';
  IF v_name IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.inventory_actions DROP CONSTRAINT %I', v_name);
  END IF;
END $$;

ALTER TABLE public.inventory_actions
  ADD CONSTRAINT inventory_actions_product_id_fkey
  FOREIGN KEY (product_id) REFERENCES public.products(id) ON DELETE RESTRICT
  NOT VALID;

ALTER TABLE public.inventory_actions
  VALIDATE CONSTRAINT inventory_actions_product_id_fkey;

ALTER TABLE public.inventory_actions
  ADD COLUMN IF NOT EXISTS quantity_before integer,
  ADD COLUMN IF NOT EXISTS quantity_after integer;

COMMENT ON COLUMN public.inventory_actions.quantity_before IS
  'Quantity recorded for a new movement when the writer supplied it or stored stock_before. Existing rows stay null. This is not a rewritten history.';
COMMENT ON COLUMN public.inventory_actions.quantity_after IS
  'Quantity after a new movement when the writer supplied it or stored stock_after. Existing rows stay null.';

-- ---------------------------------------------------------------------
-- Append-only cost evidence. The closing insert copies each product's current
-- cost into a new observation. It does not update products.cost. NULL stays
-- missing and 0 stays a real zero. The observation is not an acquisition cost.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.product_cost_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  previous_cost numeric,
  new_cost numeric,
  source text NOT NULL,
  reference_type text,
  reference_id uuid,
  actor_id uuid,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  evidence_kind text NOT NULL DEFAULT 'observed_change',
  CONSTRAINT product_cost_events_kind_check CHECK (evidence_kind IN ('observed_change', 'migration_baseline')),
  CONSTRAINT product_cost_events_source_check CHECK (length(btrim(source)) > 0)
);

CREATE INDEX IF NOT EXISTS idx_product_cost_events_lookup
  ON public.product_cost_events (business_id, product_id, recorded_at);

CREATE UNIQUE INDEX IF NOT EXISTS product_cost_events_one_baseline
  ON public.product_cost_events (product_id)
  WHERE evidence_kind = 'migration_baseline';

ALTER TABLE public.product_cost_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS product_cost_events_select_member ON public.product_cost_events;
CREATE POLICY product_cost_events_select_member
  ON public.product_cost_events
  FOR SELECT
  TO authenticated
  USING (public.is_business_member(business_id, auth.uid()));

REVOKE ALL ON TABLE public.product_cost_events FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.product_cost_events TO authenticated;

-- ---------------------------------------------------------------------
-- Identity snapshot used by the existing product audit trigger.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.product_identity_snapshot(
  p_product_id uuid,
  p_business_id uuid,
  p_name text,
  p_barcode text,
  p_brand_id uuid,
  p_category_id uuid,
  p_supplier_id uuid,
  p_quantity integer,
  p_cost numeric,
  p_price numeric
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT jsonb_build_object(
    'product_id', p_product_id,
    'business_id', p_business_id,
    'name', p_name,
    'barcode', p_barcode,
    'brand_id', p_brand_id,
    'brand_name', (SELECT b.name FROM public.brands b WHERE b.id = p_brand_id),
    'product_category_id', p_category_id,
    'category_name', (SELECT c.name FROM public.product_categories c WHERE c.id = p_category_id),
    'supplier_id', p_supplier_id,
    'supplier_name', (SELECT s.name FROM public.suppliers s WHERE s.id = p_supplier_id),
    'quantity', p_quantity,
    'cost', p_cost,
    'price', p_price
  );
$$;

REVOKE ALL ON FUNCTION public.product_identity_snapshot(uuid, uuid, text, text, uuid, uuid, uuid, integer, numeric, numeric)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.audit_products_changes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_action text := nullif(current_setting('mlaiko.inventory_action_id', true), '');
  v_action_product text := nullif(current_setting('mlaiko.inventory_action_product_id', true), '');
BEGIN
  IF TG_OP <> 'DELETE' AND v_action_product IS DISTINCT FROM NEW.id::text THEN
    v_action := NULL;
  END IF;
  IF TG_OP = 'INSERT' THEN
    PERFORM public.log_audit_event(
      'product_created', 'product', NEW.id, NEW.business_id,
      public.product_identity_snapshot(
        NEW.id, NEW.business_id, NEW.name, NEW.barcode, NEW.brand_id,
        NEW.product_category_id, NEW.supplier_id, NEW.quantity, NEW.cost, NEW.price
      ) || jsonb_build_object('quantity_before', NULL, 'quantity_after', NEW.quantity)
    );
    RETURN NEW;
  ELSIF TG_OP = 'UPDATE' AND OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL THEN
    PERFORM public.log_audit_event(
      'product_archived', 'product', NEW.id, NEW.business_id,
      public.product_identity_snapshot(
        NEW.id, NEW.business_id, NEW.name, NEW.barcode, NEW.brand_id,
        NEW.product_category_id, NEW.supplier_id, NEW.quantity, NEW.cost, NEW.price
      ) || jsonb_build_object('quantity_written_off', false, 'inventory_action_id', v_action)
    );
    IF v_action_product IS NOT DISTINCT FROM NEW.id::text THEN
      PERFORM set_config('mlaiko.inventory_action_id', '', true);
      PERFORM set_config('mlaiko.inventory_action_product_id', '', true);
    END IF;
    RETURN NEW;
  ELSIF TG_OP = 'UPDATE' AND OLD.archived_at IS NOT NULL AND NEW.archived_at IS NULL THEN
    PERFORM public.log_audit_event(
      'product_reactivated', 'product', NEW.id, NEW.business_id,
      public.product_identity_snapshot(
        NEW.id, NEW.business_id, NEW.name, NEW.barcode, NEW.brand_id,
        NEW.product_category_id, NEW.supplier_id, NEW.quantity, NEW.cost, NEW.price
      ) || jsonb_build_object(
        'reason', NULLIF(current_setting('mlaiko.reactivation_reason', true), ''),
        'previous_archived_at', OLD.archived_at,
        'previous_archived_by', OLD.archived_by,
        'previous_archive_reason', OLD.archive_reason,
        'quantity', NEW.quantity
      )
    );
    PERFORM set_config('mlaiko.reactivation_reason', '', true);
    RETURN NEW;
  ELSIF TG_OP = 'UPDATE' THEN
    PERFORM public.log_audit_event(
      'product_updated', 'product', NEW.id, NEW.business_id,
      jsonb_build_object(
        'old_values', public.product_identity_snapshot(
          OLD.id, OLD.business_id, OLD.name, OLD.barcode, OLD.brand_id,
          OLD.product_category_id, OLD.supplier_id, OLD.quantity, OLD.cost, OLD.price
        ),
        'new_values', public.product_identity_snapshot(
          NEW.id, NEW.business_id, NEW.name, NEW.barcode, NEW.brand_id,
          NEW.product_category_id, NEW.supplier_id, NEW.quantity, NEW.cost, NEW.price
        ),
        'inventory_action_id', v_action,
        'quantity_before', OLD.quantity,
        'quantity_after', NEW.quantity
      )
    );
    IF v_action_product IS NOT DISTINCT FROM NEW.id::text THEN
      PERFORM set_config('mlaiko.inventory_action_id', '', true);
      PERFORM set_config('mlaiko.inventory_action_product_id', '', true);
    END IF;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    PERFORM public.log_audit_event(
      'product_deleted', 'product', OLD.id, OLD.business_id,
      public.product_identity_snapshot(
        OLD.id, OLD.business_id, OLD.name, OLD.barcode, OLD.brand_id,
        OLD.product_category_id, OLD.supplier_id, OLD.quantity, OLD.cost, OLD.price
      )
    );
    RETURN OLD;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS audit_products_trigger ON public.products;
CREATE TRIGGER audit_products_trigger
  AFTER INSERT OR UPDATE OR DELETE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.audit_products_changes();

CREATE OR REPLACE FUNCTION public.products_preserve_history()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_setting('mlaiko.allow_product_delete', true) IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION 'product history is preserved' USING ERRCODE = '42501';
  END IF;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS products_preserve_history ON public.products;
CREATE TRIGGER products_preserve_history
  BEFORE DELETE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.products_preserve_history();

CREATE OR REPLACE FUNCTION public.products_reject_archived_quantity_change()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF OLD.archived_at IS NOT NULL AND OLD.quantity IS DISTINCT FROM NEW.quantity THEN
    RAISE EXCEPTION 'מוצר בארכיון אינו יכול לקבל שינוי כמות. יש להחזירו למלאי הפעיל לפני התאמה, החזרה או ביטול.'
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS products_reject_archived_quantity_change ON public.products;
CREATE TRIGGER products_reject_archived_quantity_change
  BEFORE UPDATE OF quantity ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.products_reject_archived_quantity_change();

CREATE OR REPLACE FUNCTION public.products_protect_archive_columns()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_writer text;
BEGIN
  -- A session flag is not an authorization boundary. The only writer is the
  -- owner of archive_product, which is the role inside that security-definer
  -- function. An authenticated caller cannot become that role by set_config.
  SELECT pg_get_userbyid(proowner) INTO v_writer
  FROM pg_proc
  WHERE oid = 'public.archive_product(uuid,text)'::regprocedure;

  IF TG_OP = 'INSERT' THEN
    IF NEW.archived_at IS NOT NULL OR NEW.archived_by IS NOT NULL OR NEW.archive_reason IS NOT NULL THEN
      IF v_writer IS NULL OR current_user IS DISTINCT FROM v_writer THEN
        RAISE EXCEPTION 'archive columns change only through archive_product or reactivate_product' USING ERRCODE = '42501';
      END IF;
    END IF;
    IF NEW.archived_at IS NOT NULL AND NEW.quantity IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם מלאי רשום. יש לאפס את הכמות דרך התאמת מלאי או החזרה לספק לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.archived_at IS DISTINCT FROM OLD.archived_at
     OR NEW.archived_by IS DISTINCT FROM OLD.archived_by
     OR NEW.archive_reason IS DISTINCT FROM OLD.archive_reason THEN
    IF v_writer IS NULL OR current_user IS DISTINCT FROM v_writer THEN
      RAISE EXCEPTION 'archive columns change only through archive_product or reactivate_product' USING ERRCODE = '42501';
    END IF;
  END IF;
  IF OLD.archived_at IS NULL AND NEW.archived_at IS NOT NULL AND NEW.quantity IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם מלאי רשום. יש לאפס את הכמות דרך התאמת מלאי או החזרה לספק לפני הארכיון.'
      USING ERRCODE = '23514';
  END IF;
  IF NEW.archived_at IS NOT NULL AND OLD.quantity IS DISTINCT FROM NEW.quantity THEN
    RAISE EXCEPTION 'מוצר בארכיון אינו יכול לקבל שינוי כמות. יש להחזירו למלאי הפעיל לפני התאמה, החזרה או ביטול.'
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS products_protect_archive_columns ON public.products;
CREATE TRIGGER products_protect_archive_columns
  BEFORE INSERT OR UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.products_protect_archive_columns();

REVOKE ALL ON FUNCTION public.products_preserve_history() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.products_reject_archived_quantity_change() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.products_protect_archive_columns() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.product_cost_events_immutable()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  RAISE EXCEPTION 'historical cost evidence is immutable' USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS product_cost_events_immutable ON public.product_cost_events;
CREATE TRIGGER product_cost_events_immutable
  BEFORE UPDATE OR DELETE ON public.product_cost_events
  FOR EACH ROW EXECUTE FUNCTION public.product_cost_events_immutable();

CREATE OR REPLACE FUNCTION public.record_product_cost_event()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_source text := nullif(current_setting('mlaiko.cost_source', true), '');
  v_reference_type text := nullif(current_setting('mlaiko.cost_reference_type', true), '');
  v_reference_id text := nullif(current_setting('mlaiko.cost_reference_id', true), '');
  v_previous numeric;
  v_new numeric;
BEGIN
  PERFORM set_config('mlaiko.cost_source', '', true);
  PERFORM set_config('mlaiko.cost_reference_type', '', true);
  PERFORM set_config('mlaiko.cost_reference_id', '', true);

  IF TG_OP = 'INSERT' THEN
    IF NEW.cost IS NULL THEN
      RETURN NEW;
    END IF;
    v_previous := NULL;
    v_new := NEW.cost;
    v_source := COALESCE(v_source, 'product_created');
  ELSIF OLD.cost IS NOT DISTINCT FROM NEW.cost THEN
    RETURN NEW;
  ELSE
    v_previous := OLD.cost;
    v_new := NEW.cost;
    v_source := COALESCE(v_source, 'product_update');
  END IF;

  INSERT INTO public.product_cost_events (
    business_id, product_id, previous_cost, new_cost, source,
    reference_type, reference_id, actor_id, recorded_at, evidence_kind
  ) VALUES (
    NEW.business_id, NEW.id, v_previous, v_new, v_source,
    v_reference_type, v_reference_id::uuid, auth.uid(), now(), 'observed_change'
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_record_product_cost_event ON public.products;
CREATE TRIGGER trg_record_product_cost_event
  AFTER INSERT OR UPDATE OF cost ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.record_product_cost_event();

CREATE OR REPLACE FUNCTION public.inventory_actions_preserve_span()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_quantity integer;
  v_archived timestamptz;
  v_business uuid;
BEGIN
  SELECT quantity, archived_at, business_id
    INTO v_quantity, v_archived, v_business
  FROM public.products
  WHERE id = NEW.product_id
  FOR UPDATE;

  IF NOT FOUND OR v_business IS DISTINCT FROM NEW.business_id THEN
    RAISE EXCEPTION 'movement product is not in this business' USING ERRCODE = 'P0002';
  END IF;
  IF NEW.quantity_changed IS DISTINCT FROM 0 AND v_archived IS NOT NULL THEN
    RAISE EXCEPTION 'מוצר בארכיון אינו יכול לקבל שינוי כמות. החזרה למלאי או ביטול תנועה דורשים החזרה של המוצר למלאי הפעיל.'
      USING ERRCODE = '23514';
  END IF;
  IF NEW.quantity_before IS NOT NULL AND NEW.quantity_before IS DISTINCT FROM v_quantity THEN
    RAISE EXCEPTION 'quantity span does not match the stored stock' USING ERRCODE = '23514';
  END IF;
  IF NEW.reference_meta ? 'stock_before'
     AND NULLIF(NEW.reference_meta->>'stock_before', '') IS NOT NULL
     AND (NEW.reference_meta->>'stock_before')::integer IS DISTINCT FROM v_quantity THEN
    RAISE EXCEPTION 'quantity span does not match the stored stock' USING ERRCODE = '23514';
  END IF;
  IF v_quantity IS NULL OR NEW.quantity_changed IS NULL THEN
    RAISE EXCEPTION 'quantity span does not match the stored stock' USING ERRCODE = '23514';
  END IF;

  NEW.quantity_before := v_quantity;
  NEW.quantity_after := v_quantity + NEW.quantity_changed;
  IF NEW.id IS NOT NULL THEN
    PERFORM set_config('mlaiko.inventory_action_id', NEW.id::text, true);
    PERFORM set_config('mlaiko.inventory_action_product_id', NEW.product_id::text, true);
  END IF;
  PERFORM set_config('mlaiko.span_after_' || replace(NEW.product_id::text, '-', '_'), NEW.quantity_after::text, true);
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.inventory_actions_span_matches_stock()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_expected text;
  v_quantity integer;
BEGIN
  IF NEW.quantity_changed IS NOT DISTINCT FROM 0 THEN
    RETURN NULL;
  END IF;
  v_expected := current_setting('mlaiko.span_after_' || replace(NEW.product_id::text, '-', '_'), true);
  SELECT quantity INTO v_quantity
  FROM public.products
  WHERE id = NEW.product_id AND business_id = NEW.business_id;
  IF v_expected IS NULL OR v_quantity IS DISTINCT FROM v_expected::integer THEN
    RAISE EXCEPTION 'movement quantity span does not match the stored stock' USING ERRCODE = '23514';
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS inventory_actions_preserve_span ON public.inventory_actions;
CREATE TRIGGER inventory_actions_preserve_span
  BEFORE INSERT ON public.inventory_actions
  FOR EACH ROW EXECUTE FUNCTION public.inventory_actions_preserve_span();

DROP TRIGGER IF EXISTS inventory_actions_span_matches_stock ON public.inventory_actions;
CREATE CONSTRAINT TRIGGER inventory_actions_span_matches_stock
  AFTER INSERT ON public.inventory_actions
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.inventory_actions_span_matches_stock();

REVOKE ALL ON FUNCTION public.inventory_actions_preserve_span() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.inventory_actions_span_matches_stock() FROM PUBLIC, anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- Archive keeps the id, the quantity, and every movement.
-- The business id is read from the product row.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.archive_product(
  p_product_id uuid,
  p_reason text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.products%ROWTYPE;
  v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF v_reason IS NOT NULL AND length(v_reason) > 200 THEN
    RAISE EXCEPTION 'archive reason is too long' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row
  FROM public.products
  WHERE id = p_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;
  IF public.is_active_business_actor(v_row.business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(v_row.business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.archived_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'product_id', v_row.id,
      'business_id', v_row.business_id,
      'archived_at', v_row.archived_at,
      'quantity', v_row.quantity,
      'quantity_written_off', false,
      'replayed', true
    );
  END IF;

  IF v_row.quantity > 0 THEN
    RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם מלאי רשום. יש לאפס את הכמות דרך התאמת מלאי או החזרה לספק לפני הארכיון.'
      USING ERRCODE = '23514';
  END IF;
  IF v_row.quantity < 0 THEN
    RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם כמות שלילית. יש ליישב את הכמות דרך התאמת מלאי לפני הארכיון.'
      USING ERRCODE = '23514';
  END IF;

  IF to_regclass('public.purchase_order_lines') IS NOT NULL
     AND to_regclass('public.purchase_orders') IS NOT NULL THEN
    PERFORM l.id
    FROM public.purchase_order_lines l
    JOIN public.purchase_orders o
      ON o.id = l.purchase_order_id
     AND o.business_id = l.business_id
    WHERE l.business_id = v_row.business_id
      AND l.product_id = v_row.id
      AND o.status IN ('awaiting_receipt', 'partially_received')
    FOR UPDATE OF l;
    IF EXISTS (
      SELECT 1
      FROM public.purchase_order_lines l
      JOIN public.purchase_orders o
        ON o.id = l.purchase_order_id
       AND o.business_id = l.business_id
      WHERE l.business_id = v_row.business_id
        AND l.product_id = v_row.id
        AND l.received_qty < l.ordered_qty
        AND o.status IN ('awaiting_receipt', 'partially_received')
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם יתרת הזמנת רכש פתוחה. יש להשלים או לבטל את ההזמנה לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF to_regclass('public.import_order_items') IS NOT NULL THEN
    PERFORM i.id
    FROM public.import_order_items i
    WHERE i.business_id = v_row.business_id
      AND i.product_id = v_row.id
      AND i.item_status NOT IN ('cancelled', 'received')
    FOR UPDATE;
    IF EXISTS (
      SELECT 1
      FROM public.import_order_items i
      WHERE i.business_id = v_row.business_id
        AND i.product_id = v_row.id
        AND i.item_status NOT IN ('cancelled', 'received')
        AND i.ordered_quantity - i.received_quantity - COALESCE(i.not_arriving_quantity, 0) > 0
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם יתרת הזמנת יבוא פתוחה. יש להשלים או לבטל את ההזמנה לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF to_regclass('public.inventory_reservations') IS NOT NULL THEN
    IF (
      SELECT count(*) FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'inventory_reservations'
        AND (
          (column_name = 'business_id' AND data_type = 'uuid')
          OR (column_name = 'product_id' AND data_type = 'uuid')
          OR (column_name = 'remaining_quantity' AND data_type = 'integer')
        )
    ) IS DISTINCT FROM 3 THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר כי תשתית השריונים אינה שלמה.'
        USING ERRCODE = '55000';
    END IF;
    PERFORM r.ctid
    FROM public.inventory_reservations r
    WHERE r.business_id = v_row.business_id
      AND r.product_id = v_row.id
    FOR UPDATE;
    IF EXISTS (
      SELECT 1 FROM public.inventory_reservations r
      WHERE r.business_id = v_row.business_id
        AND r.product_id = v_row.id
        AND r.remaining_quantity > 0
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם שריון מלאי פתוח. יש לשחרר את השריון לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  UPDATE public.products
  SET archived_at = now(),
      archived_by = auth.uid(),
      archive_reason = v_reason,
      updated_at = now()
  WHERE id = v_row.id
    AND business_id = v_row.business_id
  RETURNING * INTO v_row;

  RETURN jsonb_build_object(
    'product_id', v_row.id,
    'business_id', v_row.business_id,
    'archived_at', v_row.archived_at,
    'quantity', v_row.quantity,
    'quantity_written_off', false,
    'replayed', false
  );
END;
$$;

REVOKE ALL ON FUNCTION public.archive_product(uuid, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.archive_product(uuid, text) TO authenticated;

-- Reactivation restores the same product row to the active catalog.
-- Quantity, barcode, cost, supplier, and movement history stay as they are.
CREATE OR REPLACE FUNCTION public.reactivate_product(
  p_product_id uuid,
  p_reason text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.products%ROWTYPE;
  v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF v_reason IS NOT NULL AND length(v_reason) > 200 THEN
    RAISE EXCEPTION 'reactivation reason is too long' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row
  FROM public.products
  WHERE id = p_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;
  IF public.is_active_business_actor(v_row.business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(v_row.business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.archived_at IS NULL THEN
    RETURN jsonb_build_object(
      'product_id', v_row.id,
      'business_id', v_row.business_id,
      'quantity', v_row.quantity,
      'replayed', true
    );
  END IF;

  IF v_row.barcode IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.products other
    WHERE other.barcode = v_row.barcode
      AND other.id <> v_row.id
      AND other.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'לא ניתן להחזיר לפעילות כי ברקוד זה כבר משויך למוצר פעיל. לא בוצע מיזוג ולא שונה הברקוד.'
      USING ERRCODE = '23505';
  END IF;

  PERFORM set_config('mlaiko.reactivation_reason', COALESCE(v_reason, ''), true);
  UPDATE public.products
  SET archived_at = NULL,
      archived_by = NULL,
      archive_reason = NULL,
      updated_at = now()
  WHERE id = v_row.id
    AND business_id = v_row.business_id
    AND archived_at IS NOT NULL
  RETURNING * INTO v_row;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'product_id', p_product_id,
      'replayed', true
    );
  END IF;

  RETURN jsonb_build_object(
    'product_id', v_row.id,
    'business_id', v_row.business_id,
    'quantity', v_row.quantity,
    'barcode', v_row.barcode,
    'cost', v_row.cost,
    'supplier_id', v_row.supplier_id,
    'replayed', false
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reactivate_product(uuid, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reactivate_product(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.products_reject_archived_commitment()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_archived timestamptz;
  v_open boolean := false;
BEGIN
  IF NEW.product_id IS NULL THEN
    RETURN NEW;
  END IF;
  SELECT archived_at INTO v_archived
  FROM public.products
  WHERE id = NEW.product_id
  FOR UPDATE;
  IF v_archived IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_TABLE_NAME = 'purchase_order_lines' THEN
    SELECT o.status IN ('awaiting_receipt', 'partially_received')
       AND NEW.received_qty < NEW.ordered_qty
      INTO v_open
    FROM public.purchase_orders o
    WHERE o.id = NEW.purchase_order_id;
  ELSIF TG_TABLE_NAME = 'import_order_items' THEN
    v_open := NEW.item_status NOT IN ('cancelled', 'received')
      AND NEW.ordered_quantity - NEW.received_quantity - COALESCE(NEW.not_arriving_quantity, 0) > 0;
  ELSIF TG_TABLE_NAME = 'inventory_reservations' THEN
    v_open := NEW.remaining_quantity > 0;
  END IF;
  IF COALESCE(v_open, false) THEN
    RAISE EXCEPTION 'לא ניתן לפתוח התחייבות מלאי למוצר בארכיון.' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

DO $hi1_commitment_triggers$
BEGIN
  IF to_regclass('public.purchase_order_lines') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS purchase_lines_reject_archived_commitment ON public.purchase_order_lines;
    CREATE TRIGGER purchase_lines_reject_archived_commitment
      BEFORE INSERT OR UPDATE ON public.purchase_order_lines
      FOR EACH ROW EXECUTE FUNCTION public.products_reject_archived_commitment();
  END IF;
  IF to_regclass('public.import_order_items') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS import_items_reject_archived_commitment ON public.import_order_items;
    CREATE TRIGGER import_items_reject_archived_commitment
      BEFORE INSERT OR UPDATE ON public.import_order_items
      FOR EACH ROW EXECUTE FUNCTION public.products_reject_archived_commitment();
  END IF;
  IF to_regclass('public.inventory_reservations') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS reservations_reject_archived_commitment ON public.inventory_reservations;
    CREATE TRIGGER reservations_reject_archived_commitment
      BEFORE INSERT OR UPDATE ON public.inventory_reservations
      FOR EACH ROW EXECUTE FUNCTION public.products_reject_archived_commitment();
  END IF;
END;
$hi1_commitment_triggers$;

REVOKE ALL ON FUNCTION public.products_reject_archived_commitment() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.record_product_cost_event() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.product_cost_events_immutable() FROM PUBLIC, anon, authenticated, service_role;

-- ---------------------------------------------------------------------
-- Active catalog reads. Historical reads of products by id stay unchanged.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.inventory_products_page(
  p_business_id uuid,
  p_search text DEFAULT NULL,
  p_stock_filter text DEFAULT 'all',
  p_limit integer DEFAULT 50,
  p_offset integer DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_total bigint;
  v_items jsonb;
  v_term text;
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 1000);
  v_offset integer := GREATEST(COALESCE(p_offset, 0), 0);
BEGIN
  IF p_business_id IS NULL THEN
    RAISE EXCEPTION 'business_id is required';
  END IF;

  IF NOT (
    public.is_business_member(p_business_id, auth.uid())
    OR public.has_role_or_higher('admin'::user_role, auth.uid())
  ) THEN
    RAISE EXCEPTION 'access denied';
  END IF;

  v_term := NULLIF(btrim(COALESCE(p_search, '')), '');

  WITH base AS (
    SELECT p.*,
           COALESCE(pt.low_stock_threshold, 5) AS eff_threshold
    FROM public.products p
    LEFT JOIN public.product_thresholds pt
      ON pt.product_id = p.id AND pt.business_id = p.business_id
    WHERE p.business_id = p_business_id
      AND p.archived_at IS NULL
  ), filtered AS (
    SELECT * FROM base b
    WHERE (
      v_term IS NULL
      OR b.name ILIKE '%' || v_term || '%'
      OR b.barcode ILIKE '%' || v_term || '%'
      OR b.location ILIKE '%' || v_term || '%'
    )
    AND (
      COALESCE(p_stock_filter, 'all') = 'all'
      OR (p_stock_filter = 'inStock' AND b.quantity > b.eff_threshold)
      OR (p_stock_filter = 'lowStock' AND b.quantity > 0 AND b.quantity <= b.eff_threshold)
      OR (p_stock_filter = 'outOfStock' AND b.quantity = 0)
    )
  )
  SELECT COUNT(*) INTO v_total FROM filtered;

  WITH base AS (
    SELECT p.*,
           COALESCE(pt.low_stock_threshold, 5) AS eff_threshold
    FROM public.products p
    LEFT JOIN public.product_thresholds pt
      ON pt.product_id = p.id AND pt.business_id = p.business_id
    WHERE p.business_id = p_business_id
      AND p.archived_at IS NULL
  ), filtered AS (
    SELECT * FROM base b
    WHERE (
      v_term IS NULL
      OR b.name ILIKE '%' || v_term || '%'
      OR b.barcode ILIKE '%' || v_term || '%'
      OR b.location ILIKE '%' || v_term || '%'
    )
    AND (
      COALESCE(p_stock_filter, 'all') = 'all'
      OR (p_stock_filter = 'inStock' AND b.quantity > b.eff_threshold)
      OR (p_stock_filter = 'lowStock' AND b.quantity > 0 AND b.quantity <= b.eff_threshold)
      OR (p_stock_filter = 'outOfStock' AND b.quantity = 0)
    )
  ), page AS (
    SELECT * FROM filtered
    ORDER BY created_at DESC NULLS LAST, id DESC
    LIMIT v_limit OFFSET v_offset
  )
  SELECT COALESCE(jsonb_agg(row_json ORDER BY ord), '[]'::jsonb)
  INTO v_items
  FROM (
    SELECT ROW_NUMBER() OVER () AS ord,
      to_jsonb(pg.*) - 'eff_threshold'
      || jsonb_build_object(
           'product_categories',
           CASE WHEN pc.id IS NULL THEN NULL ELSE jsonb_build_object('name', pc.name) END,
           'suppliers',
           CASE WHEN s.id IS NULL THEN NULL ELSE jsonb_build_object('name', s.name) END,
           'product_thresholds',
           jsonb_build_object('low_stock_threshold', pg.eff_threshold)
         ) AS row_json
    FROM page pg
    LEFT JOIN public.product_categories pc ON pc.id = pg.product_category_id
    LEFT JOIN public.suppliers s ON s.id = pg.supplier_id
  ) x;

  RETURN jsonb_build_object('items', v_items, 'total', v_total);
END;
$$;

CREATE OR REPLACE FUNCTION public.inventory_stock_counts(p_business_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v jsonb;
BEGIN
  IF p_business_id IS NULL THEN
    RAISE EXCEPTION 'business_id is required';
  END IF;

  IF NOT (
    public.is_business_member(p_business_id, auth.uid())
    OR public.has_role_or_higher('admin'::user_role, auth.uid())
  ) THEN
    RAISE EXCEPTION 'access denied';
  END IF;

  SELECT jsonb_build_object(
    'total', COUNT(*),
    'inStock', COUNT(*) FILTER (WHERE quantity > 5),
    'lowStock', COUNT(*) FILTER (WHERE quantity > 0 AND quantity <= 5),
    'outOfStock', COUNT(*) FILTER (WHERE quantity = 0),
    'totalUnits', COALESCE(SUM(GREATEST(quantity, 0)), 0)
  )
  INTO v
  FROM public.products
  WHERE business_id = p_business_id
    AND archived_at IS NULL;

  RETURN v;
END;
$$;

CREATE OR REPLACE FUNCTION public.products_needing_notifications(
  p_business_id uuid,
  p_low_stock_enabled boolean,
  p_default_low_threshold integer,
  p_expiration_enabled boolean,
  p_expiration_days integer,
  p_limit integer DEFAULT 200
)
RETURNS TABLE(
  id uuid,
  name text,
  quantity integer,
  expiration_date date,
  business_id uuid,
  low_stock_threshold integer,
  needs_low_stock boolean,
  needs_expiration boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 200), 1), 1000);
BEGIN
  IF p_business_id IS NULL THEN
    RAISE EXCEPTION 'business_id is required';
  END IF;

  IF NOT (
    public.is_business_member(p_business_id, auth.uid())
    OR public.has_role_or_higher('admin'::user_role, auth.uid())
  ) THEN
    RAISE EXCEPTION 'access denied';
  END IF;

  RETURN QUERY
  WITH base AS (
    SELECT p.id, p.name, p.quantity, p.expiration_date, p.business_id,
           COALESCE(pt.low_stock_threshold, COALESCE(p_default_low_threshold, 5)) AS eff_threshold
    FROM public.products p
    LEFT JOIN public.product_thresholds pt
      ON pt.product_id = p.id AND pt.business_id = p.business_id
    WHERE p.business_id = p_business_id
      AND p.archived_at IS NULL
  )
  SELECT b.id, b.name, b.quantity, b.expiration_date, b.business_id,
         b.eff_threshold,
         (COALESCE(p_low_stock_enabled, false) AND b.quantity <= b.eff_threshold) AS needs_low_stock,
         (COALESCE(p_expiration_enabled, false) AND b.expiration_date IS NOT NULL
            AND b.expiration_date <= (CURRENT_DATE + COALESCE(p_expiration_days, 0))) AS needs_expiration
  FROM base b
  WHERE (COALESCE(p_low_stock_enabled, false) AND b.quantity <= b.eff_threshold)
     OR (COALESCE(p_expiration_enabled, false) AND b.expiration_date IS NOT NULL
            AND b.expiration_date <= (CURRENT_DATE + COALESCE(p_expiration_days, 0)))
  ORDER BY b.quantity ASC, b.expiration_date ASC NULLS LAST
  LIMIT v_limit;
END;
$$;

CREATE OR REPLACE FUNCTION public.search_products(search_term text DEFAULT NULL::text, business_uuid uuid DEFAULT NULL::uuid, limit_count integer DEFAULT 50)
 RETURNS TABLE(id uuid, name text, barcode text, quantity integer, price numeric, cost numeric, location text, expiration_date date, category_name text, supplier_name text, search_rank real)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path = public
AS $function$
BEGIN
  IF NOT public.can_access_business_analytics(business_uuid, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    p.id, p.name, p.barcode, p.quantity, p.price, p.cost, p.location, p.expiration_date,
    pc.name as category_name, s.name as supplier_name, 1.0::real as search_rank
  FROM public.products p
  LEFT JOIN public.product_categories pc ON p.product_category_id = pc.id
  LEFT JOIN public.suppliers s ON p.supplier_id = s.id
  WHERE (business_uuid IS NULL OR p.business_id = business_uuid)
    AND p.archived_at IS NULL
    AND (
      search_term IS NULL
      OR p.name ILIKE '%' || search_term || '%'
      OR p.barcode ILIKE '%' || search_term || '%'
    )
  ORDER BY p.name
  LIMIT limit_count;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_product_autocomplete(search_term text, business_uuid uuid DEFAULT NULL::uuid, limit_count integer DEFAULT 10)
 RETURNS TABLE(suggestion text, product_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path = public
AS $function$
BEGIN
  IF NOT public.can_access_business_analytics(business_uuid, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT p.name as suggestion, COUNT(*)::bigint as product_count
  FROM public.products p
  WHERE (business_uuid IS NULL OR p.business_id = business_uuid)
    AND p.archived_at IS NULL
    AND p.name ILIKE '%' || search_term || '%'
  GROUP BY p.name
  ORDER BY product_count DESC
  LIMIT limit_count;
END;
$function$;

REVOKE ALL ON FUNCTION public.inventory_products_page(uuid, text, text, integer, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.inventory_stock_counts(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.products_needing_notifications(uuid, boolean, integer, boolean, integer, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.search_products(text, uuid, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_product_autocomplete(text, uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.inventory_products_page(uuid, text, text, integer, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.inventory_stock_counts(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.products_needing_notifications(uuid, boolean, integer, boolean, integer, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.search_products(text, uuid, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_product_autocomplete(text, uuid, integer) TO authenticated, service_role;

-- ---------------------------------------------------------------------
-- Canonical stock function. The purchase weighted update already existed.
-- New rows store the quantity span. The signed delta is the caller value.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.execute_inventory_transaction(
  p_business_id uuid,
  p_user_id uuid,
  p_product_id uuid,
  p_action_type text,
  p_quantity_changed integer,
  p_sale_total_ils numeric DEFAULT NULL,
  p_sale_unit_ils numeric DEFAULT NULL,
  p_list_unit_ils numeric DEFAULT NULL,
  p_discount_ils numeric DEFAULT NULL,
  p_discount_percent numeric DEFAULT NULL,
  p_cost_snapshot_ils numeric DEFAULT NULL,
  p_purchase_unit_ils numeric DEFAULT NULL,
  p_purchase_total_ils numeric DEFAULT NULL,
  p_supplier_id uuid DEFAULT NULL,
  p_notes text DEFAULT NULL,
  p_source text DEFAULT NULL,
  p_reference_type text DEFAULT NULL,
  p_reference_id uuid DEFAULT NULL,
  p_reference_meta jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_caller UUID := auth.uid();
  v_actor UUID;
  v_current_quantity INTEGER;
  v_current_cost NUMERIC;
  v_stored_cost NUMERIC;
  v_new_quantity INTEGER;
  v_new_cost NUMERIC;
  v_action_id UUID;
BEGIN
  IF v_caller IS NULL THEN
    IF current_setting('role', true) = 'service_role'
       OR current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
      v_actor := p_user_id;
    ELSE
      RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_actor := v_caller;
  END IF;

  IF v_actor IS NULL OR p_business_id IS NULL THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF v_caller IS NOT NULL
     AND NOT public.is_active_business_actor(p_business_id, v_caller) THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF p_action_type NOT IN ('add', 'remove', 'adjust') THEN
    RAISE EXCEPTION 'Invalid action_type: %. Must be "add", "remove" or "adjust"', p_action_type;
  END IF;

  IF p_action_type = 'remove' THEN
    IF p_sale_total_ils IS NULL OR p_cost_snapshot_ils IS NULL THEN
      RAISE EXCEPTION 'Sale (remove) requires sale_total_ils and cost_snapshot_ils';
    END IF;
  ELSIF p_action_type = 'add' THEN
    IF p_purchase_unit_ils IS NULL THEN
      RAISE EXCEPTION 'Purchase (add) requires purchase_unit_ils';
    END IF;
  END IF;

  SELECT quantity, cost
  INTO v_current_quantity, v_stored_cost
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found: %', p_product_id;
  END IF;

  v_new_quantity := v_current_quantity + p_quantity_changed;

  IF v_new_quantity < 0 THEN
    RAISE EXCEPTION 'Insufficient stock. Current: %, Requested change: %', v_current_quantity, p_quantity_changed;
  END IF;

  -- A purchase keeps the production weighted average. NULL is used as zero only
  -- inside that existing addition formula. A sale or adjustment does not write
  -- a cost, so an unknown cost stays NULL and a real zero stays zero.
  IF p_action_type = 'add' AND p_quantity_changed > 0 THEN
    v_current_cost := COALESCE(v_stored_cost, 0);
    IF v_new_quantity > 0 THEN
      v_new_cost := ((v_current_quantity * v_current_cost) + (p_quantity_changed * p_purchase_unit_ils)) / v_new_quantity;
    ELSE
      v_new_cost := p_purchase_unit_ils;
    END IF;
  ELSE
    v_current_cost := v_stored_cost;
    v_new_cost := v_stored_cost;
  END IF;

  INSERT INTO public.inventory_actions (
    id, business_id, user_id, product_id, action_type, quantity_changed, currency,
    sale_total_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent, cost_snapshot_ils,
    purchase_unit_ils, purchase_total_ils, supplier_id, notes, timestamp,
    source, reference_type, reference_id, reference_meta,
    quantity_before, quantity_after
  ) VALUES (
    gen_random_uuid(), p_business_id, v_actor, p_product_id, p_action_type, p_quantity_changed, 'ILS',
    CASE WHEN p_action_type = 'remove' THEN p_sale_total_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_sale_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_list_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_discount_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_discount_percent ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_cost_snapshot_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_purchase_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_purchase_total_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_supplier_id ELSE NULL END,
    p_notes, now(),
    p_source, p_reference_type, p_reference_id, p_reference_meta,
    v_current_quantity, v_new_quantity
  )
  RETURNING id INTO v_action_id;

  PERFORM set_config('mlaiko.cost_source', CASE WHEN p_action_type = 'add' AND p_quantity_changed > 0 THEN 'inventory_purchase' ELSE '' END, true);
  PERFORM set_config('mlaiko.cost_reference_type', COALESCE(p_reference_type, ''), true);
  PERFORM set_config('mlaiko.cost_reference_id', COALESCE(p_reference_id::text, ''), true);

  IF p_action_type = 'add' AND p_quantity_changed > 0 THEN
    UPDATE public.products
    SET quantity = v_new_quantity,
        cost = v_new_cost,
        updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id;
  ELSE
    UPDATE public.products
    SET quantity = v_new_quantity,
        updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id;
  END IF;

  PERFORM set_config('mlaiko.cost_source', '', true);
  PERFORM set_config('mlaiko.cost_reference_type', '', true);
  PERFORM set_config('mlaiko.cost_reference_id', '', true);

  RETURN jsonb_build_object(
    'success', true,
    'action_id', v_action_id,
    'product_id', p_product_id,
    'action_type', p_action_type,
    'old_quantity', v_current_quantity,
    'new_quantity', v_new_quantity,
    'old_cost', v_stored_cost,
    'new_cost', v_new_cost,
    'quantity_changed', p_quantity_changed
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.execute_inventory_transaction(
  uuid, uuid, uuid, text, integer, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric, uuid, text, text, text, uuid, jsonb)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.execute_inventory_transaction(
  uuid, uuid, uuid, text, integer, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric, uuid, text, text, text, uuid, jsonb)
  TO authenticated, service_role;

-- The goods-receipt function below matches docs/v2/purchase-order-receipts.UNAPPLIED.sql.
-- The ledger insert happens before the product update, and the actual unit cost
-- stays on purchase_unit_ils. A null actual cost is stored as null.
CREATE OR REPLACE FUNCTION public.post_purchase_receipt(
  p_business_id uuid,
  p_order_id uuid,
  p_idempotency_key uuid,
  p_receiving_employee_id uuid,
  p_lines jsonb,
  p_update_current_cost boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $post$
DECLARE
  v_existing uuid;
  v_status text;
  v_supplier uuid;
  v_receipt uuid;
  v_line jsonb;
  v_order_line record;
  v_qty integer;
  v_product uuid;
  v_receipt_line uuid;
  v_actual numeric;
  v_before integer;
  v_cost numeric;
  v_new_cost numeric;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.employees
    WHERE id = p_receiving_employee_id AND business_id = p_business_id AND is_active
  ) THEN RAISE EXCEPTION 'receiving employee not found'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':receipt:' || p_idempotency_key::text, 0));
  SELECT id INTO v_existing FROM public.purchase_receipts
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object('id', v_existing, 'replayed', true);
  END IF;
  SELECT status, supplier_id INTO v_status, v_supplier
  FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_status NOT IN ('awaiting_receipt', 'partially_received') THEN
    RAISE EXCEPTION 'order cannot be received';
  END IF;
  INSERT INTO public.purchase_receipts (business_id, purchase_order_id, receiving_employee_id, idempotency_key)
  VALUES (p_business_id, p_order_id, p_receiving_employee_id, p_idempotency_key)
  RETURNING id INTO v_receipt;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_qty := (v_line->>'quantity')::int;
    IF v_qty IS NULL OR v_qty <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
    SELECT * INTO v_order_line FROM public.purchase_order_lines
    WHERE id = (v_line->>'line_id')::uuid AND purchase_order_id = p_order_id FOR UPDATE;
    IF NOT FOUND OR v_order_line.received_qty + v_qty > v_order_line.ordered_qty THEN
      RAISE EXCEPTION 'quantity exceeds the open balance';
    END IF;
    v_actual := NULLIF(v_line->>'actual_unit_cost', '')::numeric;
    IF v_actual IS DISTINCT FROM v_order_line.agreed_unit_cost AND (v_line->>'cost_ack')::boolean IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'a cost difference requires acknowledgment';
    END IF;
    v_product := coalesce(v_order_line.product_id, NULLIF(v_line->>'product_id', '')::uuid);
    IF v_product IS NULL AND (v_line->>'create_product')::boolean IS TRUE THEN
      INSERT INTO public.products (business_id, name, created_by, quantity)
      VALUES (
        p_business_id,
        concat_ws(' ', v_order_line.brand, v_order_line.model, v_order_line.size_label, v_order_line.load_index, v_order_line.speed_rating),
        auth.uid(), 0
      ) RETURNING id INTO v_product;
      UPDATE public.purchase_order_lines SET product_id = v_product WHERE id = v_order_line.id;
    END IF;
    IF v_product IS NULL THEN RAISE EXCEPTION 'the line is not one catalog product'; END IF;
    IF v_order_line.supplier_sku IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.purchase_order_lines other
      WHERE other.business_id = p_business_id AND other.supplier_sku = v_order_line.supplier_sku
        AND other.product_id IS NOT NULL AND other.product_id <> v_product
    ) THEN RAISE EXCEPTION 'supplier sku belongs to another product'; END IF;
    SELECT quantity, cost INTO v_before, v_cost FROM public.products
    WHERE id = v_product AND business_id = p_business_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;
    INSERT INTO public.purchase_receipt_lines (
      business_id, receipt_id, purchase_order_line_id, product_id, quantity, agreed_unit_cost, actual_unit_cost,
      cost_ack_employee_id, cost_ack_at, cost_reason
    ) VALUES (
      p_business_id, v_receipt, v_order_line.id, v_product, v_qty, v_order_line.agreed_unit_cost, v_actual,
      CASE WHEN v_actual IS DISTINCT FROM v_order_line.agreed_unit_cost THEN p_receiving_employee_id ELSE NULL END,
      CASE WHEN v_actual IS DISTINCT FROM v_order_line.agreed_unit_cost THEN now() ELSE NULL END,
      NULLIF(v_line->>'cost_reason', '')
    ) RETURNING id INTO v_receipt_line;
    UPDATE public.purchase_order_lines SET received_qty = received_qty + v_qty, product_id = v_product WHERE id = v_order_line.id;
    v_new_cost := v_cost;
    IF p_update_current_cost AND v_actual IS NOT NULL THEN
      IF v_cost IS NULL AND coalesce(v_before, 0) > 0 THEN v_new_cost := NULL;
      ELSE v_new_cost := ((coalesce(v_before, 0) * coalesce(v_cost, 0)) + (v_qty * v_actual)) / (coalesce(v_before, 0) + v_qty);
      END IF;
    END IF;
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency, purchase_unit_ils, purchase_total_ils,
      supplier_id, notes, timestamp, source, reference_type, reference_id, is_reversal, reference_meta
    ) VALUES (
      p_business_id, auth.uid(), v_product, 'purchase', v_qty, 'ILS', v_actual,
      CASE WHEN v_actual IS NULL THEN NULL ELSE v_actual * v_qty END, v_supplier, 'קליטת הזמנת רכש', now(),
      'purchase_receipt', 'purchase_receipt', v_receipt_line, false,
      jsonb_build_object('stock_before', coalesce(v_before, 0), 'stock_after', coalesce(v_before, 0) + v_qty, 'order_id', p_order_id, 'receiving_employee_id', p_receiving_employee_id)
    );
    PERFORM set_config('mlaiko.cost_source', 'purchase_receipt', true);
    PERFORM set_config('mlaiko.cost_reference_type', 'purchase_receipt', true);
    PERFORM set_config('mlaiko.cost_reference_id', v_receipt_line::text, true);
    UPDATE public.products
    SET quantity = coalesce(quantity, 0) + v_qty, cost = v_new_cost, updated_at = now()
    WHERE id = v_product AND business_id = p_business_id;
    PERFORM set_config('mlaiko.cost_source', '', true);
    PERFORM set_config('mlaiko.cost_reference_type', '', true);
    PERFORM set_config('mlaiko.cost_reference_id', '', true);
    INSERT INTO public.inventory_lots (
      business_id, product_id, received_at, original_quantity, remaining_quantity, unit_cost_ils, supplier_id,
      source_type, receipt_reference_type, receipt_reference_id
    ) VALUES (
      p_business_id, v_product, now(), v_qty, v_qty, v_actual, v_supplier,
      'purchase_receipt', 'purchase_receipt', v_receipt
    );
  END LOOP;
  UPDATE public.purchase_orders o SET
    status = CASE
      WHEN NOT EXISTS (SELECT 1 FROM public.purchase_order_lines l WHERE l.purchase_order_id = o.id AND l.received_qty < l.ordered_qty) THEN 'completed'
      ELSE 'partially_received' END,
    completion = CASE
      WHEN NOT EXISTS (SELECT 1 FROM public.purchase_order_lines l WHERE l.purchase_order_id = o.id AND l.received_qty < l.ordered_qty) THEN 'fully_received'
      ELSE NULL END
  WHERE o.id = p_order_id;
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type, detail)
  VALUES (p_business_id, p_order_id, p_receiving_employee_id, 'received', jsonb_build_object('receipt_id', v_receipt));
  RETURN jsonb_build_object('id', v_receipt, 'replayed', false);
END;
$post$;

-- Movement writers record the locked quantity before the stock update.
DROP FUNCTION IF EXISTS public.complete_quick_sale(uuid, uuid, uuid, text, jsonb);
CREATE OR REPLACE FUNCTION public.complete_quick_sale(
  p_business_id uuid,
  p_idempotency_key uuid,
  p_salesperson_employee_id uuid,
  p_notes text,
  p_lines jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $complete$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_txn uuid;
  v_active boolean;
  v_rec record;
  v_item jsonb;
  v_index integer := 0;
  v_product uuid;
  v_qty integer;
  v_price numeric;
  v_list numeric;
  v_client_list jsonb;
  v_discount numeric;
  v_discount_percent numeric;
  v_axle text;
  v_stock integer;
  v_cost numeric;
  v_action uuid;
  v_needed integer;
  v_line_gross numeric(16, 2);
  v_line_net numeric(16, 2);
  v_line_vat numeric(16, 2);
  v_line_cost numeric(16, 2);
  v_units integer := 0;
  v_gross numeric(16, 2) := 0;
  v_known_cost numeric(16, 2) := 0;
  v_known_lines integer := 0;
  v_net numeric(16, 2);
  v_vat_amount numeric(16, 2);
  v_prepared jsonb := '[]'::jsonb;
  v_vat numeric(6, 4) := 0.1800;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_idempotency_key IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'invalid quick sale';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF jsonb_array_length(p_lines) < 1 OR jsonb_array_length(p_lines) > 50 THEN
    RAISE EXCEPTION 'a sale needs between 1 and 50 lines';
  END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 500 THEN
    RAISE EXCEPTION 'notes are too long';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':' || p_idempotency_key::text, 0));

  SELECT id INTO v_existing
  FROM public.sale_transactions
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object('transaction_id', v_existing, 'replayed', true);
  END IF;

  IF p_salesperson_employee_id IS NULL THEN
    RAISE EXCEPTION 'salesperson is required' USING ERRCODE = '23502';
  END IF;
  SELECT e.is_active INTO v_active
  FROM public.employees e
  WHERE e.id = p_salesperson_employee_id AND e.business_id = p_business_id;
  IF v_active IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'salesperson must be an active employee of this business' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id
  FROM public.products p
  WHERE p.business_id = p_business_id
    AND p.id IN (SELECT DISTINCT (line->>'product_id')::uuid FROM jsonb_array_elements(p_lines) line)
  ORDER BY p.id
  FOR UPDATE;

  FOR v_product, v_needed IN
    SELECT (line->>'product_id')::uuid, SUM((line->>'quantity')::integer)::integer
    FROM jsonb_array_elements(p_lines) line
    GROUP BY 1
  LOOP
    IF v_product IS NULL OR v_needed IS NULL OR v_needed < 1 OR v_needed > 100000 THEN
      RAISE EXCEPTION 'invalid quantity';
    END IF;
    SELECT quantity INTO v_stock
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id;
    IF v_stock IS NULL THEN
      RAISE EXCEPTION 'product is not in this business';
    END IF;
    IF v_stock < v_needed THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;
  END LOOP;

  FOR v_rec IN
    SELECT line.value AS item, line.ordinality::integer AS line_position
    FROM jsonb_array_elements(p_lines) WITH ORDINALITY AS line(value, ordinality)
  LOOP
    v_index := v_rec.line_position;
    v_item := v_rec.item;
    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_price := (v_item->>'unit_price_gross')::numeric;
    v_axle := COALESCE(v_item->>'axle', 'single');
    IF v_product IS NULL
       OR v_qty IS NULL OR v_qty < 1 OR v_qty > 10000
       OR v_price IS NULL OR v_price < 0 OR v_price > 9999999.99
       OR v_price <> round(v_price, 2)
       OR v_axle NOT IN ('single', 'front', 'rear') THEN
      RAISE EXCEPTION 'invalid sale line';
    END IF;

    SELECT cost, price INTO v_cost, v_list
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id;
    IF v_cost IS NOT NULL AND v_cost < 0 THEN
      RAISE EXCEPTION 'product cost is invalid';
    END IF;

    v_client_list := v_item->'list_unit_gross';
    IF v_item ? 'list_unit_gross' THEN
      IF v_client_list = 'null'::jsonb THEN
        IF v_list IS NOT NULL THEN
          RAISE EXCEPTION 'list price does not match the catalog' USING ERRCODE = '23514';
        END IF;
      ELSIF v_list IS NULL OR (v_client_list #>> '{}')::numeric IS DISTINCT FROM v_list THEN
        RAISE EXCEPTION 'list price does not match the catalog' USING ERRCODE = '23514';
      END IF;
    END IF;

    v_line_gross := round(v_price * v_qty, 2);
    v_line_net := round(v_line_gross / (1 + v_vat), 2);
    v_line_vat := v_line_gross - v_line_net;
    v_line_cost := CASE WHEN v_cost IS NULL THEN NULL ELSE round(v_cost * v_qty, 2) END;
    IF v_list IS NULL THEN
      v_discount := NULL;
      v_discount_percent := NULL;
    ELSE
      v_discount := round(v_list * v_qty, 2) - v_line_gross;
      IF v_discount > 0 THEN
        v_discount_percent := round((v_discount / round(v_list * v_qty, 2)) * 100, 4);
      ELSE
        v_discount := 0;
        v_discount_percent := 0;
      END IF;
    END IF;
    v_units := v_units + v_qty;
    v_gross := v_gross + v_line_gross;
    IF v_cost IS NULL THEN
      NULL;
    ELSE
      v_known_lines := v_known_lines + 1;
      v_known_cost := v_known_cost + v_line_cost;
    END IF;

    v_prepared := v_prepared || jsonb_build_array(jsonb_build_object(
      'position', v_index,
      'product_id', v_product,
      'quantity', v_qty,
      'unit_price_gross', v_price,
      'list_unit', v_list,
      'discount_ils', v_discount,
      'discount_percent', v_discount_percent,
      'axle', v_axle,
      'unit_cost', v_cost,
      'line_gross', v_line_gross,
      'line_net', v_line_net,
      'line_vat', v_line_vat,
      'line_cost', v_line_cost
    ));
  END LOOP;

  IF v_index <> jsonb_array_length(p_lines) THEN
    RAISE EXCEPTION 'invalid quick sale';
  END IF;

  v_net := round(v_gross / (1 + v_vat), 2);
  v_vat_amount := v_gross - v_net;

  INSERT INTO public.sale_transactions (
    business_id, idempotency_key, salesperson_employee_id, notes, vat_rate, created_by,
    line_count, units_total, revenue_gross_ils, revenue_net_ils, vat_amount_ils,
    known_cost_ex_vat_ils, cost_known_lines
  ) VALUES (
    p_business_id, p_idempotency_key, p_salesperson_employee_id,
    NULLIF(btrim(p_notes), ''), v_vat, v_uid,
    v_index, v_units, v_gross, v_net, v_vat_amount,
    CASE WHEN v_known_lines = 0 THEN NULL ELSE v_known_cost END,
    v_known_lines
  )
  ON CONFLICT (business_id, idempotency_key) DO NOTHING
  RETURNING id INTO v_txn;

  IF v_txn IS NULL THEN
    SELECT id INTO v_existing
    FROM public.sale_transactions
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
    RETURN jsonb_build_object('transaction_id', v_existing, 'replayed', true);
  END IF;

  FOR v_rec IN
    SELECT value AS item FROM jsonb_array_elements(v_prepared)
  LOOP
    v_item := v_rec.item;
    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_price := (v_item->>'unit_price_gross')::numeric;
    v_list := (v_item->>'list_unit')::numeric;
    v_discount := (v_item->>'discount_ils')::numeric;
    v_discount_percent := (v_item->>'discount_percent')::numeric;
    v_cost := (v_item->>'unit_cost')::numeric;
    v_index := (v_item->>'position')::integer;
    v_axle := v_item->>'axle';
    v_line_gross := (v_item->>'line_gross')::numeric;
    v_line_net := (v_item->>'line_net')::numeric;
    v_line_vat := (v_item->>'line_vat')::numeric;
    v_line_cost := (v_item->>'line_cost')::numeric;

    SELECT quantity INTO v_stock
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id
    FOR UPDATE;
    IF v_stock IS NULL OR v_stock < v_qty THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;

    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      cost_snapshot_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent,
      notes, timestamp, reference_type, reference_id, source, is_reversal,
      quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_product, 'sale', -v_qty, 'ILS',
      v_cost, v_price, v_list, v_discount, v_discount_percent,
      'quick sale', now(), 'sale_transaction', v_txn, 'sale_transaction', false,
      v_stock, v_stock - v_qty,
      jsonb_build_object('stock_before', v_stock, 'stock_after', v_stock - v_qty)
    )
    RETURNING id INTO v_action;

    UPDATE public.products
    SET quantity = v_stock - v_qty, updated_at = now()
    WHERE id = v_product AND business_id = p_business_id;

    INSERT INTO public.sale_lines (
      business_id, transaction_id, product_id, position, quantity,
      unit_price_gross_ils, list_unit_gross_ils, discount_ils, discount_percent,
      vat_rate, unit_cost_ils,
      line_revenue_gross_ils, line_revenue_net_ils, line_vat_ils, line_cost_ex_vat_ils,
      inventory_action_id, axle
    ) VALUES (
      p_business_id, v_txn, v_product, v_index, v_qty,
      v_price, v_list, v_discount, v_discount_percent,
      v_vat, v_cost,
      v_line_gross, v_line_net, v_line_vat, v_line_cost,
      v_action, v_axle
    );
  END LOOP;

  RETURN jsonb_build_object('transaction_id', v_txn, 'replayed', false);
END;
$complete$;

REVOKE ALL ON FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.record_legacy_sale(
  p_business_id uuid,
  p_product_id uuid,
  p_quantity integer,
  p_sale_total_ils numeric,
  p_idempotency_key uuid,
  p_notes text DEFAULT NULL,
  p_salesperson_employee_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $record$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_quantity integer;
  v_price numeric;
  v_cost numeric;
  v_list_total numeric;
  v_discount numeric;
  v_discount_percent numeric;
  v_active boolean;
  v_action_id uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid legacy sale';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'invalid quantity';
  END IF;
  IF p_sale_total_ils IS NULL OR p_sale_total_ils <= 0 THEN
    RAISE EXCEPTION 'invalid sale total';
  END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN
    RAISE EXCEPTION 'notes are too long';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  -- Same key is the same sale. A changed quantity or product needs a new key.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_business_id::text || ':legacy-sale:' || p_idempotency_key::text, 0)
  );

  SELECT id INTO v_existing
  FROM public.inventory_actions
  WHERE business_id = p_business_id
    AND reference_type = 'legacy_sale_request'
    AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT quantity INTO v_quantity
    FROM public.products
    WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object(
      'action_id', v_existing,
      'replayed', true,
      'product_id', p_product_id,
      'new_quantity', v_quantity
    );
  END IF;

  -- An id is checked whenever the client sends one. Null stays allowed until
  -- migration B. The signed-in user is never stored as the salesperson.
  IF p_salesperson_employee_id IS NOT NULL THEN
    SELECT e.is_active INTO v_active
    FROM public.employees e
    WHERE e.id = p_salesperson_employee_id
      AND e.business_id = p_business_id;
    IF v_active IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'salesperson must be an active employee of this business'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- A missing catalog price stays null. It is not stored as 0 and it does
  -- not create a discount. Cost is not coerced: null stays unknown, and 0
  -- stays a real zero.
  SELECT quantity, price, cost
  INTO v_quantity, v_price, v_cost
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found';
  END IF;
  IF COALESCE(v_quantity, 0) < p_quantity THEN
    RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
  END IF;

  IF v_price IS NULL THEN
    v_list_total := NULL;
    v_discount := NULL;
    v_discount_percent := NULL;
  ELSE
    v_list_total := v_price * p_quantity;
    v_discount := v_list_total - p_sale_total_ils;
    IF v_discount > 0 AND v_list_total > 0 THEN
      v_discount_percent := (v_discount / v_list_total) * 100;
    ELSE
      v_discount := 0;
      v_discount_percent := 0;
    END IF;
  END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      sale_total_ils, sale_unit_ils, list_unit_ils, cost_snapshot_ils,
      discount_ils, discount_percent, notes, timestamp,
      salesperson_employee_id, source, reference_type, reference_id, is_reversal,
      quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, p_product_id, 'sale', -p_quantity, 'ILS',
      p_sale_total_ils, p_sale_total_ils / p_quantity, v_price, v_cost,
      v_discount, v_discount_percent,
      COALESCE(NULLIF(btrim(p_notes), ''), 'מכירה של ' || p_quantity::text || ' יחידות'),
      now(),
      p_salesperson_employee_id, 'legacy_sale', 'legacy_sale_request', p_idempotency_key, false,
      v_quantity, v_quantity - p_quantity,
      jsonb_build_object('stock_before', v_quantity, 'stock_after', v_quantity - p_quantity)
    )
    RETURNING id INTO v_action_id;

    UPDATE public.products
    SET quantity = COALESCE(quantity, 0) - p_quantity,
        updated_at = now()
    WHERE id = p_product_id
      AND business_id = p_business_id
      AND COALESCE(quantity, 0) >= p_quantity;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing
    FROM public.inventory_actions
    WHERE business_id = p_business_id
      AND reference_type = 'legacy_sale_request'
      AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN
      RAISE;
    END IF;
    SELECT quantity INTO v_quantity
    FROM public.products
    WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object(
      'action_id', v_existing,
      'replayed', true,
      'product_id', p_product_id,
      'new_quantity', v_quantity
    );
  END;

  RETURN jsonb_build_object(
    'action_id', v_action_id,
    'replayed', false,
    'product_id', p_product_id,
    'new_quantity', COALESCE(v_quantity, 0) - p_quantity
  );
END;
$record$;

REVOKE ALL ON FUNCTION public.record_legacy_sale(uuid, uuid, integer, numeric, uuid, text, uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_legacy_sale(uuid, uuid, integer, numeric, uuid, text, uuid)
  TO authenticated;

DROP FUNCTION IF EXISTS public.reverse_inventory_action(uuid);

CREATE OR REPLACE FUNCTION public.reverse_inventory_action(
  p_action_id UUID,
  p_reactivate boolean DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $reverse_action$
DECLARE
  v_action RECORD;
  v_user UUID := auth.uid();
  v_is_member BOOLEAN;
  v_is_admin BOOLEAN;
  v_before INTEGER;
  v_archived timestamptz;
  v_new_qty INTEGER;
  v_reversal_id UUID;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT * INTO v_action FROM public.inventory_actions WHERE id = p_action_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Action not found';
  END IF;

  IF v_action.is_reversal THEN
    RAISE EXCEPTION 'Cannot reverse a reversal';
  END IF;
  IF v_action.reversed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Action already reversed';
  END IF;
  IF v_action.action_type NOT IN ('remove','sale') THEN
    RAISE EXCEPTION 'Only sales/removals can be reversed via this action';
  END IF;
  IF now() - v_action.timestamp > interval '10 minutes' THEN
    RAISE EXCEPTION 'Undo window (10 minutes) has expired';
  END IF;

  -- Membership is the business boundary. A global has_role(admin) grant does
  -- not reverse another business. A revoked business_users row blocks the
  -- original actor as well. A user who is only in user_businesses, or an
  -- approved member, can still reverse their own action. An approved
  -- owner or admin of this business can reverse another member's action.
  SELECT (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = v_action.business_id AND b.owner_id = v_user
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users bu
      WHERE bu.business_id = v_action.business_id
        AND bu.user_id = v_user
        AND bu.status = 'approved'
    )
    OR (
      EXISTS (
        SELECT 1 FROM public.user_businesses ub
        WHERE ub.business_id = v_action.business_id AND ub.user_id = v_user
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.business_users bu
        WHERE bu.business_id = v_action.business_id
          AND bu.user_id = v_user
          AND bu.status IS DISTINCT FROM 'approved'
      )
    )
  ) INTO v_is_member;

  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = v_action.business_id AND b.owner_id = v_user
  ) OR EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = v_action.business_id
      AND bu.user_id = v_user
      AND bu.status = 'approved'
      AND bu.role IN ('owner', 'admin')
  ) INTO v_is_admin;

  IF v_is_member IS DISTINCT FROM true
     OR (v_action.user_id IS DISTINCT FROM v_user AND v_is_admin IS DISTINCT FROM true) THEN
    RAISE EXCEPTION 'Not authorized to reverse this action';
  END IF;

  SELECT quantity, archived_at INTO v_before, v_archived
  FROM public.products
  WHERE id = v_action.product_id AND business_id = v_action.business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found';
  END IF;
  IF v_archived IS NOT NULL AND (-v_action.quantity_changed) IS DISTINCT FROM 0 THEN
    IF NOT COALESCE(p_reactivate, false) THEN
      RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
        USING ERRCODE = 'P0001';
    END IF;
    PERFORM public.reactivate_product(v_action.product_id, 'החזרה לפעילות לצורך ביטול מכירה');
  END IF;
  v_new_qty := v_before - v_action.quantity_changed;

  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed,
    currency, sale_total_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent,
    cost_snapshot_ils, notes, timestamp,
    is_reversal, reverses_action_id, quantity_before, quantity_after, reference_meta
  ) VALUES (
    v_action.business_id, v_user, v_action.product_id, v_action.action_type,
    -v_action.quantity_changed,
    v_action.currency, v_action.sale_total_ils, v_action.sale_unit_ils, v_action.list_unit_ils,
    v_action.discount_ils, v_action.discount_percent, v_action.cost_snapshot_ils,
    'ביטול פעולה', now(),
    true, v_action.id, v_before, v_new_qty,
    jsonb_build_object('stock_before', v_before, 'stock_after', v_new_qty)
  )
  RETURNING id INTO v_reversal_id;

  UPDATE public.products
    SET quantity = v_new_qty,
        updated_at = now()
    WHERE id = v_action.product_id AND business_id = v_action.business_id;

  UPDATE public.inventory_actions
    SET reversed_at = now(), reversed_by = v_user
    WHERE id = v_action.id;

  RETURN jsonb_build_object(
    'success', true,
    'reversal_id', v_reversal_id,
    'action_id', v_action.id,
    'new_quantity', v_new_qty
  );
END;
$reverse_action$;

REVOKE ALL ON FUNCTION public.reverse_inventory_action(uuid, boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reverse_inventory_action(uuid, boolean) TO authenticated;

DROP FUNCTION IF EXISTS public.reverse_quick_sale(uuid, uuid);

CREATE OR REPLACE FUNCTION public.reverse_quick_sale(
  p_business_id uuid,
  p_transaction_id uuid,
  p_reactivate boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $reverse$
DECLARE
  v_uid uuid := auth.uid();
  v_status text;
  v_created_by uuid;
  v_allowed boolean;
  v_line record;
  v_before integer;
  v_archived timestamptz;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_transaction_id IS NULL THEN
    RAISE EXCEPTION 'invalid reversal';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = p_business_id
      AND bu.user_id = v_uid
      AND bu.status IS DISTINCT FROM 'approved'
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  SELECT status, created_by INTO v_status, v_created_by
  FROM public.sale_transactions
  WHERE id = p_transaction_id AND business_id = p_business_id
  FOR UPDATE;
  IF v_status IS NULL THEN
    RAISE EXCEPTION 'sale not found';
  END IF;

  v_allowed := v_created_by = v_uid
    OR EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = p_business_id AND b.owner_id = v_uid
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users bu
      WHERE bu.business_id = p_business_id
        AND bu.user_id = v_uid
        AND bu.status = 'approved'
        AND bu.role IN ('owner', 'admin')
    );
  IF v_allowed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF v_status = 'reversed' THEN
    RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', true);
  END IF;

  PERFORM a.id
  FROM public.inventory_actions a
  WHERE a.business_id = p_business_id
    AND a.id IN (
      SELECT l.inventory_action_id
      FROM public.sale_lines l
      WHERE l.transaction_id = p_transaction_id AND l.business_id = p_business_id
    )
  ORDER BY a.id
  FOR UPDATE;

  IF EXISTS (
    SELECT 1
    FROM public.inventory_actions r
    JOIN public.sale_lines l
      ON l.inventory_action_id::text = r.reference_meta->>'original_action_id'
     AND l.business_id = r.business_id
    WHERE r.business_id = p_business_id
      AND r.reference_type = 'customer_return'
      AND l.transaction_id = p_transaction_id
  ) THEN
    RAISE EXCEPTION 'full reversal is closed after a partial return' USING ERRCODE = '23514';
  END IF;

  PERFORM p.id
  FROM public.products p
  JOIN public.sale_lines l ON l.product_id = p.id AND l.business_id = p.business_id
  WHERE l.transaction_id = p_transaction_id AND l.business_id = p_business_id
  ORDER BY p.id
  FOR UPDATE;

  PERFORM set_config('mlaiko.quick_sale_reversal', 'on', true);

  FOR v_line IN
    SELECT product_id, quantity, inventory_action_id, unit_cost_ils
    FROM public.sale_lines
    WHERE transaction_id = p_transaction_id AND business_id = p_business_id
    ORDER BY position
  LOOP
    SELECT quantity, archived_at INTO v_before, v_archived
    FROM public.products
    WHERE id = v_line.product_id AND business_id = p_business_id
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'product missing; reversal aborted';
    END IF;
    IF v_archived IS NOT NULL AND v_line.quantity IS DISTINCT FROM 0 THEN
      IF NOT COALESCE(p_reactivate, false) THEN
        RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
          USING ERRCODE = 'P0001';
      END IF;
      PERFORM public.reactivate_product(v_line.product_id, 'החזרה לפעילות לצורך ביטול מכירה');
    END IF;

    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      cost_snapshot_ils, notes, timestamp, reference_type, reference_id, source,
      is_reversal, reverses_action_id, quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_line.product_id, 'sale', v_line.quantity, 'ILS',
      v_line.unit_cost_ils, 'quick sale reversal', now(),
      'sale_transaction', p_transaction_id, 'sale_transaction',
      true, v_line.inventory_action_id, v_before, v_before + v_line.quantity,
      jsonb_build_object('stock_before', v_before, 'stock_after', v_before + v_line.quantity)
    );

    UPDATE public.products
    SET quantity = v_before + v_line.quantity,
        updated_at = now()
    WHERE id = v_line.product_id AND business_id = p_business_id;

    UPDATE public.inventory_actions
    SET reversed_at = now(),
        reversed_by = v_uid
    WHERE id = v_line.inventory_action_id
      AND business_id = p_business_id
      AND reversed_at IS NULL
      AND reference_type = 'sale_transaction'
      AND reference_id = p_transaction_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'sale movement missing; reversal aborted';
    END IF;
  END LOOP;

  UPDATE public.sale_transactions
  SET status = 'reversed',
      reversed_at = now(),
      reversed_by = v_uid
  WHERE id = p_transaction_id
    AND business_id = p_business_id
    AND status = 'completed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'sale reversal was not recorded';
  END IF;

  RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', false);
END;
$reverse$;

REVOKE ALL ON FUNCTION public.reverse_quick_sale(uuid, uuid, boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reverse_quick_sale(uuid, uuid, boolean) TO authenticated, service_role;

DROP FUNCTION IF EXISTS public.record_customer_return(uuid, uuid, integer, uuid, text, text);

CREATE OR REPLACE FUNCTION public.record_customer_return(
  p_business_id uuid,
  p_original_action_id uuid,
  p_quantity integer,
  p_idempotency_key uuid,
  p_disposition text,
  p_notes text DEFAULT NULL,
  p_reactivate boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $customer_return$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_original record;
  v_returned integer;
  v_quantity integer;
  v_archived timestamptz;
  v_delta integer;
  v_sold integer;
  v_action_id uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501'; END IF;
  IF p_business_id IS NULL OR p_original_action_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid customer return';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
  IF p_disposition NOT IN ('restock', 'damaged') THEN RAISE EXCEPTION 'invalid return disposition'; END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN RAISE EXCEPTION 'notes are too long'; END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = p_business_id
      AND bu.user_id = v_uid
      AND bu.status IS DISTINCT FROM 'approved'
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':customer-return:' || p_idempotency_key::text, 0));
  SELECT id INTO v_existing FROM public.inventory_actions
  WHERE business_id = p_business_id AND reference_type = 'customer_return' AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT p.quantity INTO v_quantity
    FROM public.products p
    JOIN public.inventory_actions a ON a.product_id = p.id AND a.business_id = p.business_id
    WHERE a.id = v_existing;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END IF;

  SELECT id, product_id, quantity_changed, sale_total_ils, reference_type, is_reversal, reversed_at
    INTO v_original
  FROM public.inventory_actions
  WHERE id = p_original_action_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'sale movement not found'; END IF;
  IF COALESCE(v_original.is_reversal, false) OR v_original.reversed_at IS NOT NULL THEN
    RAISE EXCEPTION 'sale movement is already reversed';
  END IF;
  IF NOT (
    v_original.sale_total_ils IS NOT NULL
    OR v_original.reference_type = 'sale_transaction'
  ) THEN
    RAISE EXCEPTION 'original movement is not a sale';
  END IF;

  SELECT COALESCE(SUM(COALESCE((reference_meta->>'units')::integer, 0)), 0) INTO v_returned
  FROM public.inventory_actions
  WHERE business_id = p_business_id
    AND reference_type = 'customer_return'
    AND reference_meta->>'original_action_id' = p_original_action_id::text;
  v_sold := v_original.quantity_changed;
  IF v_sold < 0 THEN
    v_sold := 0 - v_sold;
  END IF;
  IF v_returned + p_quantity > v_sold THEN
    RAISE EXCEPTION 'return exceeds the sold quantity';
  END IF;

  SELECT quantity, archived_at INTO v_quantity, v_archived FROM public.products
  WHERE id = v_original.product_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;
  v_delta := CASE WHEN p_disposition = 'restock' THEN p_quantity ELSE 0 END;
  IF v_delta <> 0 AND v_archived IS NOT NULL THEN
    IF NOT COALESCE(p_reactivate, false) THEN
      RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
        USING ERRCODE = 'P0001';
    END IF;
    PERFORM public.reactivate_product(v_original.product_id, 'החזרה לפעילות לצורך החזרת לקוח');
  END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      notes, timestamp, source, reference_type, reference_id, is_reversal, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_original.product_id, 'return', v_delta, 'ILS',
      CASE WHEN p_disposition = 'restock' THEN 'החזרת לקוח למלאי' ELSE 'החזרת לקוח ללא החזרה למלאי' END
        || CASE WHEN NULLIF(btrim(COALESCE(p_notes, '')), '') IS NULL THEN '' ELSE ' · ' || btrim(p_notes) END,
      now(), 'customer_return', 'customer_return', p_idempotency_key, false,
      jsonb_build_object(
        'stock_before', COALESCE(v_quantity, 0),
        'stock_after', COALESCE(v_quantity, 0) + v_delta,
        'original_action_id', p_original_action_id,
        'disposition', p_disposition,
        'units', p_quantity,
        'financial_refund', false
      )
    ) RETURNING id INTO v_action_id;

    IF v_delta <> 0 THEN
      UPDATE public.products
      SET quantity = COALESCE(quantity, 0) + v_delta, updated_at = now()
      WHERE id = v_original.product_id AND business_id = p_business_id;
    END IF;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing FROM public.inventory_actions
    WHERE business_id = p_business_id AND reference_type = 'customer_return' AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN RAISE; END IF;
    SELECT quantity INTO v_quantity FROM public.products
    WHERE id = v_original.product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END;

  RETURN jsonb_build_object('action_id', v_action_id, 'replayed', false, 'new_quantity', COALESCE(v_quantity, 0) + v_delta);
END;
$customer_return$;

REVOKE ALL ON FUNCTION public.record_customer_return(uuid, uuid, integer, uuid, text, text, boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_customer_return(uuid, uuid, integer, uuid, text, text, boolean) TO authenticated;

-- Opening observation of the cost recorded on each product at this migration.
-- NULL stays missing and 0 stays a real zero. This is not an acquisition cost
-- and it is not evidence of the cost before this timestamp.
INSERT INTO public.product_cost_events (
  business_id, product_id, previous_cost, new_cost, source,
  reference_type, reference_id, actor_id, recorded_at, evidence_kind
)
SELECT
  p.business_id, p.id, NULL, p.cost, 'migration_baseline',
  NULL, NULL, NULL, now(), 'migration_baseline'
FROM public.products p
WHERE NOT EXISTS (
  SELECT 1
  FROM public.product_cost_events e
  WHERE e.product_id = p.id
    AND e.evidence_kind = 'migration_baseline'
);

COMMIT;
