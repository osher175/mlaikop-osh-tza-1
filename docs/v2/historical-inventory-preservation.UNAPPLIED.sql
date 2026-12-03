-- HI.1 historical inventory preservation. UNAPPLIED.
-- Do not run against production until the owner approves it.
-- Execution order:
--   1. historical-inventory-preservation-preflight.READONLY.sql
--   2. this file
--   3. historical-inventory-preservation-verify.READONLY.sql
-- Rollback, only before any archive, cost event, or quantity span is stored:
--   historical-inventory-preservation-rollback.UNAPPLIED.sql
--
-- This file does not rewrite existing inventory_actions or audit_logs rows,
-- does not backfill costs from products.cost, and does not apply a sign rule.

BEGIN;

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
-- Append-only cost evidence for changes from this migration forward.
-- No rows are copied from products.cost.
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
  CONSTRAINT product_cost_events_kind_check CHECK (evidence_kind = 'observed_change'),
  CONSTRAINT product_cost_events_source_check CHECK (length(btrim(source)) > 0)
);

CREATE INDEX IF NOT EXISTS idx_product_cost_events_lookup
  ON public.product_cost_events (business_id, product_id, recorded_at);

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
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.log_audit_event(
      'product_created', 'product', NEW.id, NEW.business_id,
      public.product_identity_snapshot(
        NEW.id, NEW.business_id, NEW.name, NEW.barcode, NEW.brand_id,
        NEW.product_category_id, NEW.supplier_id, NEW.quantity, NEW.cost, NEW.price
      )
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
    PERFORM set_config('mlaiko.inventory_action_id', '', true);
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
        'inventory_action_id', v_action
      )
    );
    PERFORM set_config('mlaiko.inventory_action_id', '', true);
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
BEGIN
  IF COALESCE(NEW.is_reversal, false) = false
     AND EXISTS (
       SELECT 1 FROM public.products p
       WHERE p.id = NEW.product_id
         AND p.business_id = NEW.business_id
         AND p.archived_at IS NOT NULL
     )
     AND (
       NEW.action_type = 'sale'
       OR (NEW.action_type = 'remove' AND NEW.sale_total_ils IS NOT NULL)
     )
  THEN
    RAISE EXCEPTION 'archived product is not sellable' USING ERRCODE = '42501';
  END IF;

  IF NEW.quantity_before IS NULL AND NEW.reference_meta ? 'stock_before' THEN
    NEW.quantity_before := (NEW.reference_meta->>'stock_before')::integer;
    NEW.quantity_after := CASE
      WHEN NEW.reference_meta ? 'stock_after' THEN (NEW.reference_meta->>'stock_after')::integer
      ELSE NEW.quantity_before + NEW.quantity_changed
    END;
  ELSIF NEW.quantity_before IS NOT NULL AND NEW.quantity_after IS NULL THEN
    NEW.quantity_after := NEW.quantity_before + NEW.quantity_changed;
  END IF;

  IF NEW.id IS NOT NULL THEN
    PERFORM set_config('mlaiko.inventory_action_id', NEW.id::text, true);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS inventory_actions_preserve_span ON public.inventory_actions;
CREATE TRIGGER inventory_actions_preserve_span
  BEFORE INSERT ON public.inventory_actions
  FOR EACH ROW EXECUTE FUNCTION public.inventory_actions_preserve_span();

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

  SELECT quantity, COALESCE(cost, 0)
  INTO v_current_quantity, v_current_cost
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

  IF p_action_type = 'add' AND p_quantity_changed > 0 THEN
    IF v_new_quantity > 0 THEN
      v_new_cost := ((v_current_quantity * v_current_cost) + (p_quantity_changed * p_purchase_unit_ils)) / v_new_quantity;
    ELSE
      v_new_cost := p_purchase_unit_ils;
    END IF;
  ELSE
    v_new_cost := v_current_cost;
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

  PERFORM set_config('mlaiko.cost_source', CASE WHEN p_action_type = 'add' THEN 'inventory_purchase' ELSE 'inventory_transaction' END, true);
  PERFORM set_config('mlaiko.cost_reference_type', COALESCE(p_reference_type, ''), true);
  PERFORM set_config('mlaiko.cost_reference_id', COALESCE(p_reference_id::text, ''), true);

  UPDATE public.products
  SET quantity = v_new_quantity,
      cost = v_new_cost,
      updated_at = now()
  WHERE id = p_product_id AND business_id = p_business_id;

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
    'old_cost', v_current_cost,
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

CREATE OR REPLACE VIEW public.products_automation_view AS
SELECT id, name, supplier_id
FROM public.products
WHERE archived_at IS NULL;

CREATE OR REPLACE VIEW public.stale_products AS
SELECT
  p.id,
  p.name,
  p.quantity,
  p.business_id,
  p.location,
  p.cost,
  p.price,
  p.created_at as product_created_at,
  COALESCE(MAX(ia.timestamp), p.created_at) as last_activity,
  EXTRACT(days FROM (now() - COALESCE(MAX(ia.timestamp), p.created_at))) as days_since_activity
FROM public.products p
LEFT JOIN public.inventory_actions ia ON p.id = ia.product_id
WHERE p.archived_at IS NULL
GROUP BY p.id, p.name, p.quantity, p.business_id, p.location, p.cost, p.price, p.created_at
HAVING EXTRACT(days FROM (now() - COALESCE(MAX(ia.timestamp), p.created_at))) > 60
ORDER BY days_since_activity DESC;

COMMIT;
