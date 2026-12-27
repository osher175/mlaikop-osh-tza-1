CREATE OR REPLACE FUNCTION public.post_purchase_receipt(p_business_id uuid, p_order_id uuid, p_idempotency_key uuid, p_receiving_employee_id uuid, p_lines jsonb, p_update_current_cost boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
$function$
