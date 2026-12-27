CREATE OR REPLACE FUNCTION public.revise_purchase_order(p_business_id uuid, p_order_id uuid, p_expected_version integer, p_idempotency_key uuid, p_employee_id uuid, p_expected_on date, p_notes text, p_reason text, p_groups jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
$function$
;
