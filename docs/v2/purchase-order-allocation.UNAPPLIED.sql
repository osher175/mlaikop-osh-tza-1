-- UNAPPLIED. Do not execute until a separate approval.
-- Intentionally outside supabase/migrations.
--
-- Required because purchase_orders.supplier_id is one value for every line,
-- save_purchase_order accepts one supplier, and the browser cannot insert,
-- update, or delete these tables. Multi-supplier creation, revision, split,
-- cancellation, and deletion need security-definer functions and an audit row
-- that remains after an order row is removed.
-- This script does not change products.quantity, inventory movements, receipts,
-- or an existing purchase order.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

ALTER TABLE public.purchase_orders
  ADD COLUMN IF NOT EXISTS split_from_order_id uuid,
  ADD COLUMN IF NOT EXISTS split_from_order_number text;

CREATE TABLE IF NOT EXISTS public.purchase_order_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  purchase_order_id uuid NOT NULL,
  order_number text,
  idempotency_key uuid,
  action text NOT NULL,
  actor_user_id uuid NOT NULL,
  reason text,
  snapshot jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id, idempotency_key)
);

ALTER TABLE public.purchase_order_audit ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS purchase_order_audit_read ON public.purchase_order_audit;
CREATE POLICY purchase_order_audit_read ON public.purchase_order_audit
  FOR SELECT TO authenticated
  USING (public.is_business_member(business_id, auth.uid()));
REVOKE ALL ON TABLE public.purchase_order_audit FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.purchase_order_audit TO authenticated;

CREATE OR REPLACE FUNCTION public.purchase_order_batch_key(p_batch uuid, p_supplier uuid)
RETURNS uuid
LANGUAGE sql IMMUTABLE AS $$
  SELECT (
    substr(md5(p_batch::text || ':' || p_supplier::text), 1, 8) || '-' ||
    substr(md5(p_batch::text || ':' || p_supplier::text), 9, 4) || '-' ||
    substr(md5(p_batch::text || ':' || p_supplier::text), 13, 4) || '-' ||
    substr(md5(p_batch::text || ':' || p_supplier::text), 17, 4) || '-' ||
    substr(md5(p_batch::text || ':' || p_supplier::text), 21, 12)
  )::uuid
$$;

REVOKE ALL ON FUNCTION public.purchase_order_batch_key(uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;

-- Catalog only. No static reference to a reservation table, so this compiles
-- on the deployed schema where those tables are absent.
CREATE OR REPLACE FUNCTION public.purchase_order_reservation_state()
RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $reservation_state$
BEGIN
  IF to_regclass('public.inventory_reservations') IS NULL
     AND to_regclass('public.inventory_reservation_operations') IS NULL THEN
    RETURN 'absent';
  END IF;
  IF to_regclass('public.inventory_reservations') IS NOT NULL
     AND (
       SELECT count(*) FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'inventory_reservations'
         AND (
           (column_name = 'business_id' AND data_type = 'uuid')
           OR (column_name = 'product_id' AND data_type = 'uuid')
           OR (column_name = 'remaining_quantity' AND data_type = 'integer')
         )
     ) = 3 THEN
    RETURN 'ready';
  END IF;
  RETURN 'incomplete';
END;
$reservation_state$;

CREATE OR REPLACE FUNCTION public.purchase_order_reserved_quantity(p_business_id uuid, p_product_id uuid)
RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $reserved_quantity$
DECLARE
  v_state text := public.purchase_order_reservation_state();
  v_reserved integer;
BEGIN
  IF v_state = 'absent' THEN
    RETURN NULL;
  END IF;
  IF v_state IS DISTINCT FROM 'ready' THEN
    RAISE EXCEPTION 'reservation infrastructure is incomplete';
  END IF;
  EXECUTE 'SELECT coalesce(sum(remaining_quantity), 0)::int FROM public.inventory_reservations WHERE business_id = $1 AND product_id = $2 AND remaining_quantity > 0'
    INTO v_reserved
    USING p_business_id, p_product_id;
  RETURN coalesce(v_reserved, 0);
END;
$reserved_quantity$;

-- The linking column is read from the live foreign key. No receipt row is deleted
-- and the foreign key is left unchanged. A missing goods-receipt table means the
-- dependency is not deployed. A table with no readable link fails closed.
CREATE OR REPLACE FUNCTION public.purchase_order_goods_receipt_count(p_order_id uuid, p_line_id uuid)
RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $goods_receipt_count$
DECLARE
  v_rel regclass;
  v_ref regclass;
  v_count integer := 0;
  v_found boolean := false;
  v_col text;
  v_one integer;
BEGIN
  IF p_line_id IS NULL THEN
    v_rel := to_regclass('public.goods_receipts');
    v_ref := to_regclass('public.purchase_orders');
    IF v_rel IS NULL THEN
      RETURN 0;
    END IF;
  ELSE
    v_rel := to_regclass('public.goods_receipt_lines');
    v_ref := to_regclass('public.purchase_order_lines');
    IF v_rel IS NULL THEN
      RETURN 0;
    END IF;
  END IF;
  IF v_ref IS NULL THEN
    RAISE EXCEPTION 'goods receipt link is incomplete';
  END IF;
  FOR v_col IN
    SELECT att.attname
    FROM pg_constraint c
    JOIN LATERAL unnest(c.conkey, c.confkey) AS cols(src, dst) ON true
    JOIN pg_attribute att ON att.attrelid = c.conrelid AND att.attnum = cols.src AND NOT att.attisdropped
    JOIN pg_attribute refatt ON refatt.attrelid = c.confrelid AND refatt.attnum = cols.dst AND NOT refatt.attisdropped
    WHERE c.contype = 'f'
      AND c.conrelid = v_rel
      AND c.confrelid = v_ref
      AND refatt.attname = 'id'
  LOOP
    v_found := true;
    EXECUTE format('SELECT count(*)::int FROM %s WHERE %I = $1', v_rel::text, v_col)
      INTO v_one
      USING CASE WHEN p_line_id IS NULL THEN p_order_id ELSE p_line_id END;
    v_count := v_count + coalesce(v_one, 0);
  END LOOP;
  IF NOT v_found THEN
    RAISE EXCEPTION 'goods receipt link is incomplete';
  END IF;
  RETURN v_count;
END;
$goods_receipt_count$;

CREATE OR REPLACE FUNCTION public.save_purchase_order_batch(
  p_business_id uuid,
  p_idempotency_key uuid,
  p_confirm boolean,
  p_employee_id uuid,
  p_ordered_on date,
  p_expected_on date,
  p_notes text,
  p_supplier_reference text,
  p_groups jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $batch$
DECLARE
  v_group jsonb;
  v_line jsonb;
  v_supplier uuid;
  v_key uuid;
  v_found int;
  v_expected int;
  v_id uuid;
  v_number text;
  v_ids jsonb := '[]'::jsonb;
  v_cost numeric;
  v_product uuid;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_employee_id IS NULL OR jsonb_typeof(p_groups) IS DISTINCT FROM 'array' OR jsonb_array_length(p_groups) = 0 THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees WHERE id = p_employee_id AND business_id = p_business_id AND is_active) THEN
    RAISE EXCEPTION 'employee not found';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-batch:' || p_idempotency_key::text, 0));
  SELECT count(*) INTO v_expected FROM jsonb_array_elements(p_groups);
  SELECT count(*) INTO v_found
  FROM jsonb_array_elements(p_groups) AS grp
  JOIN public.purchase_orders po
    ON po.business_id = p_business_id
   AND po.idempotency_key = public.purchase_order_batch_key(p_idempotency_key, (grp.value->>'supplier_id')::uuid);
  IF v_found = v_expected THEN
    RETURN jsonb_build_object('replayed', true, 'idempotency_key', p_idempotency_key);
  END IF;
  IF v_found > 0 THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF p_confirm THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    v_supplier := (v_group->>'supplier_id')::uuid;
    IF v_supplier IS NULL OR NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = v_supplier AND business_id = p_business_id) THEN
      RAISE EXCEPTION 'supplier not found';
    END IF;
    IF jsonb_typeof(v_group->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(v_group->'lines') = 0 THEN
      RAISE EXCEPTION 'order is incomplete';
    END IF;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      IF coalesce((v_line->>'quantity')::int, 0) <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
      v_cost := NULLIF(v_line->>'agreed_unit_cost', '')::numeric;
      IF v_cost IS NOT NULL AND v_cost < 0 THEN RAISE EXCEPTION 'invalid cost'; END IF;
      IF p_confirm AND v_cost IS NULL THEN RAISE EXCEPTION 'unknown cost is not zero'; END IF;
      IF nullif(v_line->>'supplier_id', '') IS NOT NULL AND (v_line->>'supplier_id')::uuid IS DISTINCT FROM v_supplier THEN
        RAISE EXCEPTION 'line supplier mismatch';
      END IF;
      v_product := NULLIF(v_line->>'product_id', '')::uuid;
      IF v_product IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.products WHERE id = v_product AND business_id = p_business_id) THEN
        RAISE EXCEPTION 'product not found';
      END IF;
    END LOOP;
    v_number := NULL;
    IF p_confirm THEN
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    v_key := public.purchase_order_batch_key(p_idempotency_key, v_supplier);
    INSERT INTO public.purchase_orders (
      business_id, supplier_id, ordering_employee_id, ordered_on, expected_on, supplier_reference, notes,
      status, idempotency_key, last_request_key, version, confirmed_by, confirmed_at, order_number
    ) VALUES (
      p_business_id, v_supplier, p_employee_id, coalesce(p_ordered_on, CURRENT_DATE), p_expected_on,
      NULLIF(p_supplier_reference, ''), NULLIF(p_notes, ''),
      CASE WHEN p_confirm THEN 'awaiting_receipt' ELSE 'draft' END,
      v_key, p_idempotency_key, 1,
      CASE WHEN p_confirm THEN auth.uid() ELSE NULL END,
      CASE WHEN p_confirm THEN now() ELSE NULL END, v_number
    ) RETURNING id INTO v_id;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      INSERT INTO public.purchase_order_lines (
        business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
        supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
      ) VALUES (
        p_business_id, v_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
        v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
        NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
        (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
      );
    END LOOP;
    INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
    VALUES (p_business_id, v_id, v_number, v_key, 'batch', auth.uid(), NULL, jsonb_build_object('supplier_id', v_supplier, 'group', v_group));
    INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type, detail)
    VALUES (p_business_id, v_id, p_employee_id, CASE WHEN p_confirm THEN 'confirmed' ELSE 'draft' END, jsonb_build_object('batch', p_idempotency_key));
    v_ids := v_ids || jsonb_build_array(jsonb_build_object('id', v_id, 'order_number', v_number, 'supplier_id', v_supplier));
  END LOOP;
  RETURN jsonb_build_object('replayed', false, 'orders', v_ids);
END;
$batch$;

CREATE OR REPLACE FUNCTION public.revise_purchase_order(
  p_business_id uuid,
  p_order_id uuid,
  p_expected_version integer,
  p_idempotency_key uuid,
  p_employee_id uuid,
  p_expected_on date,
  p_notes text,
  p_reason text,
  p_groups jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $revise$
DECLARE
  v_status text;
  v_version integer;
  v_supplier uuid;
  v_number text;
  v_last uuid;
  v_group jsonb;
  v_line jsonb;
  v_kept jsonb;
  v_id uuid;
  v_line_id uuid;
  v_received integer;
  v_cost numeric;
  v_product uuid;
  v_reserved integer;
  v_physical integer;
  v_incoming integer;
  v_payload_incoming integer;
  v_current_incoming integer;
  v_any_received boolean;
  v_still_open boolean;
  v_new_number text;
  v_reservation_state text;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'reason required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || p_order_id::text, 0));
  SELECT status, version, supplier_id, order_number, last_request_key
    INTO v_status, v_version, v_supplier, v_number, v_last
  FROM public.purchase_orders
  WHERE id = p_order_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_last = p_idempotency_key THEN
    RETURN jsonb_build_object('replayed', true, 'id', p_order_id, 'order_number', v_number);
  END IF;
  IF v_status NOT IN ('draft', 'awaiting_receipt', 'partially_received') THEN
    RAISE EXCEPTION 'order cannot be edited';
  END IF;
  IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF jsonb_typeof(p_groups) IS DISTINCT FROM 'array' OR jsonb_array_length(p_groups) = 0 THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF (
    SELECT count(*) FROM jsonb_array_elements(p_groups)
  ) IS DISTINCT FROM (
    SELECT count(DISTINCT value->>'supplier_id') FROM jsonb_array_elements(p_groups)
  ) THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF p_employee_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.employees
    WHERE id = p_employee_id AND business_id = p_business_id AND is_active
  ) THEN
    RAISE EXCEPTION 'employee not found';
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    IF NULLIF(v_group->>'supplier_id', '') IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.suppliers
      WHERE id = (v_group->>'supplier_id')::uuid AND business_id = p_business_id
    ) THEN
      RAISE EXCEPTION 'supplier not found';
    END IF;
    IF jsonb_typeof(v_group->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(v_group->'lines') = 0 THEN
      RAISE EXCEPTION 'order is incomplete';
    END IF;
  END LOOP;
  IF (
    SELECT count(*)
    FROM jsonb_array_elements(p_groups) AS grp,
         jsonb_array_elements(grp.value->'lines') AS line_item(value)
    WHERE NULLIF(line_item.value->>'line_id', '') IS NOT NULL
  ) IS DISTINCT FROM (
    SELECT count(DISTINCT NULLIF(line_item.value->>'line_id', ''))
    FROM jsonb_array_elements(p_groups) AS grp,
         jsonb_array_elements(grp.value->'lines') AS line_item(value)
    WHERE NULLIF(line_item.value->>'line_id', '') IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      v_line_id := NULLIF(v_line->>'line_id', '')::uuid;
      IF coalesce((v_line->>'quantity')::int, 0) <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
      v_cost := NULLIF(v_line->>'agreed_unit_cost', '')::numeric;
      IF v_cost IS NOT NULL AND v_cost < 0 THEN RAISE EXCEPTION 'invalid cost'; END IF;
      IF NULLIF(v_line->>'supplier_id', '') IS NOT NULL
         AND (v_line->>'supplier_id')::uuid IS DISTINCT FROM (v_group->>'supplier_id')::uuid THEN
        RAISE EXCEPTION 'line supplier mismatch';
      END IF;
      v_product := NULLIF(v_line->>'product_id', '')::uuid;
      IF v_product IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.products WHERE id = v_product AND business_id = p_business_id
      ) THEN
        RAISE EXCEPTION 'product not found';
      END IF;
      IF v_line_id IS NOT NULL THEN
        SELECT received_qty, agreed_unit_cost INTO v_received, v_cost
        FROM public.purchase_order_lines
        WHERE id = v_line_id AND purchase_order_id = p_order_id
        FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
        IF v_received IS DISTINCT FROM coalesce((v_line->>'received_qty')::int, 0) THEN
          RAISE EXCEPTION 'version conflict';
        END IF;
        IF coalesce((v_line->>'quantity')::int, 0) < v_received THEN
          RAISE EXCEPTION 'quantity below received';
        END IF;
        IF v_received > 0 AND (
          (v_group->>'supplier_id')::uuid IS DISTINCT FROM v_supplier
          OR (v_line->>'supplier_id')::uuid IS DISTINCT FROM v_supplier
        ) THEN
          RAISE EXCEPTION 'received line cannot move';
        END IF;
        IF v_received > 0 AND NULLIF(v_line->>'agreed_unit_cost', '')::numeric IS DISTINCT FROM v_cost THEN
          RAISE EXCEPTION 'received cost is fixed';
        END IF;
      ELSIF coalesce((v_line->>'received_qty')::int, 0) <> 0 THEN
        RAISE EXCEPTION 'received line cannot move';
      END IF;
    END LOOP;
  END LOOP;
  v_reservation_state := public.purchase_order_reservation_state();
  IF v_reservation_state = 'incomplete' THEN
    RAISE EXCEPTION 'reservation infrastructure is incomplete';
  END IF;
  IF v_reservation_state = 'ready' THEN
    FOR v_product IN
      SELECT DISTINCT pid FROM (
        SELECT product_id AS pid FROM public.purchase_order_lines
        WHERE purchase_order_id = p_order_id AND product_id IS NOT NULL
        UNION
        SELECT NULLIF(line.line_item->>'product_id', '')::uuid
        FROM jsonb_array_elements(p_groups) AS grp(group_item),
             jsonb_array_elements(grp.group_item->'lines') AS line(line_item)
        WHERE NULLIF(line.line_item->>'product_id', '') IS NOT NULL
      ) products
    LOOP
      v_reserved := public.purchase_order_reserved_quantity(p_business_id, v_product);
      SELECT coalesce(quantity, 0) INTO v_physical FROM public.products WHERE id = v_product AND business_id = p_business_id;
      SELECT coalesce(sum(greatest(l.ordered_qty - l.received_qty, 0)), 0) INTO v_incoming
      FROM public.purchase_order_lines l
      JOIN public.purchase_orders o ON o.id = l.purchase_order_id
      WHERE l.business_id = p_business_id AND l.product_id = v_product
        AND o.status IN ('awaiting_receipt', 'partially_received') AND o.id <> p_order_id;
      SELECT coalesce(sum(greatest(coalesce((line.line_item->>'quantity')::int, 0) - coalesce((line.line_item->>'received_qty')::int, 0), 0)), 0)
        INTO v_payload_incoming
      FROM jsonb_array_elements(p_groups) AS grp(group_item),
           jsonb_array_elements(grp.group_item->'lines') AS line(line_item)
      WHERE NULLIF(line.line_item->>'product_id', '')::uuid = v_product;
      SELECT coalesce(sum(greatest(ordered_qty - received_qty, 0)), 0) INTO v_current_incoming
      FROM public.purchase_order_lines
      WHERE purchase_order_id = p_order_id AND product_id = v_product;
      IF v_status NOT IN ('awaiting_receipt', 'partially_received') THEN
        v_payload_incoming := 0;
        v_current_incoming := 0;
      END IF;
      IF coalesce(v_physical, 0) + coalesce(v_incoming, 0) + coalesce(v_payload_incoming, 0) < coalesce(v_reserved, 0)
         AND coalesce(v_payload_incoming, 0) < coalesce(v_current_incoming, 0) THEN
        RAISE EXCEPTION 'reservation would be invalidated';
      END IF;
    END LOOP;
  END IF;
  SELECT value INTO v_kept FROM jsonb_array_elements(p_groups)
  WHERE (value->>'supplier_id')::uuid = v_supplier LIMIT 1;
  IF v_kept IS NULL AND EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty > 0) THEN
    RAISE EXCEPTION 'received line cannot move';
  END IF;
  IF jsonb_array_length(p_groups) = 1 THEN
    v_supplier := (p_groups->0->>'supplier_id')::uuid;
    IF EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty > 0)
       AND v_supplier IS DISTINCT FROM (SELECT supplier_id FROM public.purchase_orders WHERE id = p_order_id) THEN
      RAISE EXCEPTION 'received line cannot move';
    END IF;
    UPDATE public.purchase_orders SET supplier_id = v_supplier WHERE id = p_order_id;
    v_kept := p_groups->0;
  END IF;
  IF v_kept IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.received_qty = 0
        AND l.id NOT IN (
          SELECT NULLIF(value->>'line_id', '')::uuid FROM jsonb_array_elements(v_kept->'lines')
          WHERE NULLIF(value->>'line_id', '') IS NOT NULL
        )
        AND public.purchase_order_goods_receipt_count(p_order_id, l.id) > 0
    ) THEN
      RAISE EXCEPTION 'order has goods receipts';
    END IF;
    DELETE FROM public.purchase_order_lines
    WHERE purchase_order_id = p_order_id AND received_qty = 0
      AND id NOT IN (
        SELECT NULLIF(value->>'line_id', '')::uuid FROM jsonb_array_elements(v_kept->'lines')
        WHERE NULLIF(value->>'line_id', '') IS NOT NULL
      );
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_kept->'lines') LOOP
      v_line_id := NULLIF(v_line->>'line_id', '')::uuid;
      IF v_line_id IS NULL THEN
        INSERT INTO public.purchase_order_lines (
          business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
          supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
        ) VALUES (
          p_business_id, p_order_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
          v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
          NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
          (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
        );
      ELSE
        UPDATE public.purchase_order_lines
        SET ordered_qty = (v_line->>'quantity')::int
        WHERE id = v_line_id AND purchase_order_id = p_order_id AND received_qty > 0;
        UPDATE public.purchase_order_lines
        SET ordered_qty = (v_line->>'quantity')::int,
            agreed_unit_cost = NULLIF(v_line->>'agreed_unit_cost', '')::numeric,
            brand = v_line->>'brand', model = v_line->>'model', size_label = v_line->>'size_label'
        WHERE id = v_line_id AND purchase_order_id = p_order_id AND received_qty = 0;
      END IF;
    END LOOP;
  ELSE
    UPDATE public.purchase_orders SET status = 'cancelled', close_reason = p_reason WHERE id = p_order_id AND business_id = p_business_id;
    IF EXISTS (
      SELECT 1 FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.received_qty = 0
        AND public.purchase_order_goods_receipt_count(p_order_id, l.id) > 0
    ) THEN
      RAISE EXCEPTION 'order has goods receipts';
    END IF;
    DELETE FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty = 0;
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    IF (v_group->>'supplier_id')::uuid = (SELECT supplier_id FROM public.purchase_orders WHERE id = p_order_id) AND v_kept IS NOT NULL THEN
      CONTINUE;
    END IF;
    IF jsonb_array_length(p_groups) = 1 THEN CONTINUE; END IF;
    v_new_number := NULL;
    IF v_status <> 'draft' THEN
      PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_new_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    INSERT INTO public.purchase_orders (
      business_id, supplier_id, ordering_employee_id, ordered_on, expected_on, notes, status,
      idempotency_key, last_request_key, version, order_number, split_from_order_id, split_from_order_number,
      confirmed_by, confirmed_at
    ) VALUES (
      p_business_id, (v_group->>'supplier_id')::uuid, p_employee_id, CURRENT_DATE, p_expected_on, NULLIF(p_notes, ''),
      CASE WHEN v_status = 'draft' THEN 'draft' ELSE 'awaiting_receipt' END,
      public.purchase_order_batch_key(p_idempotency_key, (v_group->>'supplier_id')::uuid), p_idempotency_key, 1, v_new_number,
      p_order_id, v_number,
      CASE WHEN v_status = 'draft' THEN NULL ELSE auth.uid() END,
      CASE WHEN v_status = 'draft' THEN NULL ELSE now() END
    ) RETURNING id INTO v_id;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      INSERT INTO public.purchase_order_lines (
        business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
        supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
      ) VALUES (
        p_business_id, v_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
        v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
        NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
        (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
      );
    END LOOP;
  END LOOP;
  IF v_status <> 'draft' AND (SELECT status FROM public.purchase_orders WHERE id = p_order_id) IS DISTINCT FROM 'cancelled' THEN
    SELECT coalesce(bool_or(received_qty > 0), false), coalesce(bool_or(ordered_qty > received_qty), false)
      INTO v_any_received, v_still_open
    FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id;
    v_status := CASE
      WHEN v_any_received AND NOT v_still_open THEN 'completed'
      WHEN v_any_received THEN 'partially_received'
      ELSE 'awaiting_receipt'
    END;
  END IF;
  UPDATE public.purchase_orders
  SET expected_on = p_expected_on, notes = NULLIF(p_notes, ''), version = version + 1,
      last_request_key = p_idempotency_key, updated_at = now(),
      status = CASE WHEN status = 'cancelled' THEN status ELSE v_status END
  WHERE id = p_order_id;
  INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
  VALUES (p_business_id, p_order_id, v_number, p_idempotency_key, 'revise', auth.uid(), p_reason, p_groups);
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type, detail)
  VALUES (p_business_id, p_order_id, p_employee_id, 'revised', jsonb_build_object('reason', p_reason, 'actor', auth.uid()));
  RETURN jsonb_build_object('replayed', false, 'id', p_order_id, 'order_number', v_number);
END;
$revise$;

CREATE OR REPLACE FUNCTION public.cancel_purchase_order(
  p_business_id uuid,
  p_order_id uuid,
  p_expected_version integer,
  p_idempotency_key uuid,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $cancel$
DECLARE
  v_status text;
  v_version integer;
  v_number text;
  v_last uuid;
  v_product uuid;
  v_reserved integer;
  v_physical integer;
  v_incoming integer;
  v_reservation_state text;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'reason required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || p_order_id::text, 0));
  SELECT status, version, order_number, last_request_key INTO v_status, v_version, v_number, v_last
  FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_last = p_idempotency_key THEN
    RETURN jsonb_build_object('replayed', true, 'id', p_order_id);
  END IF;
  IF v_status = 'completed' THEN RAISE EXCEPTION 'order cannot be edited'; END IF;
  IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
  v_reservation_state := public.purchase_order_reservation_state();
  IF v_reservation_state = 'incomplete' THEN
    RAISE EXCEPTION 'reservation infrastructure is incomplete';
  END IF;
  IF v_reservation_state = 'ready' THEN
    FOR v_product IN
      SELECT DISTINCT l.product_id FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.product_id IS NOT NULL
        AND l.ordered_qty > l.received_qty
        AND v_status IN ('awaiting_receipt', 'partially_received')
    LOOP
      SELECT coalesce(quantity, 0) INTO v_physical
      FROM public.products WHERE id = v_product AND business_id = p_business_id;
      SELECT coalesce(sum(greatest(ol.ordered_qty - ol.received_qty, 0)), 0) INTO v_incoming
      FROM public.purchase_order_lines ol
      JOIN public.purchase_orders o ON o.id = ol.purchase_order_id
      WHERE ol.business_id = p_business_id AND ol.product_id = v_product
        AND o.status IN ('awaiting_receipt', 'partially_received') AND o.id <> p_order_id;
      v_reserved := public.purchase_order_reserved_quantity(p_business_id, v_product);
      IF coalesce(v_physical, 0) + coalesce(v_incoming, 0) < coalesce(v_reserved, 0) THEN
        RAISE EXCEPTION 'reservation would be invalidated';
      END IF;
    END LOOP;
  END IF;
  UPDATE public.purchase_orders
  SET status = 'cancelled', close_reason = p_reason, version = version + 1, last_request_key = p_idempotency_key, updated_at = now()
  WHERE id = p_order_id;
  INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
  VALUES (p_business_id, p_order_id, v_number, p_idempotency_key, 'cancel', auth.uid(), p_reason, jsonb_build_object('status', v_status));
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, event_type, detail)
  VALUES (p_business_id, p_order_id, 'cancelled', jsonb_build_object('reason', p_reason, 'actor', auth.uid()));
  RETURN jsonb_build_object('replayed', false, 'id', p_order_id);
END;
$cancel$;

CREATE OR REPLACE FUNCTION public.delete_purchase_order(
  p_business_id uuid,
  p_order_id uuid,
  p_expected_version integer,
  p_idempotency_key uuid,
  p_reason text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $delete$
DECLARE
  v_status text;
  v_version integer;
  v_number text;
  v_snapshot jsonb;
  v_product uuid;
  v_reserved integer;
  v_physical integer;
  v_incoming integer;
  v_reservation_state text;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'reason required'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.purchase_order_audit
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key AND action = 'deleted'
  ) THEN
    RETURN jsonb_build_object('replayed', true, 'id', p_order_id);
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || p_order_id::text, 0));
  SELECT status, version, order_number INTO v_status, v_version, v_number
  FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF v_status NOT IN ('draft', 'awaiting_receipt') THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty > 0) THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.purchase_receipts WHERE purchase_order_id = p_order_id) THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.inventory_actions
    WHERE business_id = p_business_id
      AND (reference_meta->>'order_id' = p_order_id::text OR (reference_type = 'purchase_order' AND reference_id = p_order_id))
  ) THEN
    RAISE EXCEPTION 'order has inventory movements';
  END IF;
  IF public.purchase_order_goods_receipt_count(p_order_id, NULL) > 0
     OR EXISTS (
       SELECT 1 FROM public.purchase_order_lines l
       WHERE l.purchase_order_id = p_order_id
         AND public.purchase_order_goods_receipt_count(p_order_id, l.id) > 0
     ) THEN
    RAISE EXCEPTION 'order has goods receipts';
  END IF;
  v_reservation_state := public.purchase_order_reservation_state();
  IF v_reservation_state = 'incomplete' THEN
    RAISE EXCEPTION 'reservation infrastructure is incomplete';
  END IF;
  IF v_reservation_state = 'ready' THEN
    FOR v_product IN
      SELECT DISTINCT l.product_id FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.product_id IS NOT NULL
        AND l.ordered_qty > l.received_qty
        AND v_status IN ('awaiting_receipt', 'partially_received')
    LOOP
      SELECT coalesce(quantity, 0) INTO v_physical
      FROM public.products WHERE id = v_product AND business_id = p_business_id;
      SELECT coalesce(sum(greatest(ol.ordered_qty - ol.received_qty, 0)), 0) INTO v_incoming
      FROM public.purchase_order_lines ol
      JOIN public.purchase_orders o ON o.id = ol.purchase_order_id
      WHERE ol.business_id = p_business_id AND ol.product_id = v_product
        AND o.status IN ('awaiting_receipt', 'partially_received') AND o.id <> p_order_id;
      v_reserved := public.purchase_order_reserved_quantity(p_business_id, v_product);
      IF coalesce(v_physical, 0) + coalesce(v_incoming, 0) < coalesce(v_reserved, 0) THEN
        RAISE EXCEPTION 'reservation would be invalidated';
      END IF;
    END LOOP;
  END IF;
  SELECT jsonb_build_object(
    'supplier_id', supplier_id, 'notes', notes, 'expected_on', expected_on, 'order_number', order_number
  ) INTO v_snapshot FROM public.purchase_orders WHERE id = p_order_id;
  INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
  VALUES (p_business_id, p_order_id, v_number, p_idempotency_key, 'deleted', auth.uid(), p_reason, v_snapshot);
  DELETE FROM public.purchase_order_events WHERE purchase_order_id = p_order_id;
  DELETE FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id;
  DELETE FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id;
  RETURN jsonb_build_object('replayed', false, 'id', p_order_id);
END;
$delete$;

REVOKE ALL ON FUNCTION public.save_purchase_order_batch(uuid, uuid, boolean, uuid, date, date, text, text, jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_purchase_order_batch(uuid, uuid, boolean, uuid, date, date, text, text, jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.revise_purchase_order(uuid, uuid, integer, uuid, uuid, date, text, text, jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.revise_purchase_order(uuid, uuid, integer, uuid, uuid, date, text, text, jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.cancel_purchase_order(uuid, uuid, integer, uuid, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_purchase_order(uuid, uuid, integer, uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION public.delete_purchase_order(uuid, uuid, integer, uuid, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_purchase_order(uuid, uuid, integer, uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION public.purchase_order_reservation_state() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.purchase_order_reserved_quantity(uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.purchase_order_goods_receipt_count(uuid, uuid) FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
