CREATE OR REPLACE FUNCTION public.import_receipt_confirm(p_receipt_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_receipt public.import_receipts;
  v_order public.import_orders;
  v_line record;
  v_unit_cost numeric;
  v_action jsonb;
  v_lines integer := 0;
  v_units integer := 0;
  v_shortages integer := 0;
  v_overages integer := 0;
  v_prod_bid uuid;
  v_open boolean;
  v_new_received integer;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  -- lock the receipt: serialises concurrent confirmations / double clicks
  SELECT * INTO v_receipt FROM public.import_receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Receipt not found';
  END IF;
  IF NOT public.can_manage_business_imports(v_receipt.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  IF v_receipt.status <> 'draft' THEN
    RAISE EXCEPTION 'הקליטה כבר אושרה או בוטלה (%) — לא ניתן לאשר פעמיים', v_receipt.status
      USING ERRCODE = '55000';
  END IF;

  SELECT * INTO v_order FROM public.import_orders
  WHERE id = v_receipt.import_order_id AND business_id = v_receipt.business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Import order does not match the receipt tenant';
  END IF;
  IF v_order.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Import order is closed';
  END IF;

  FOR v_line IN
    SELECT ri.id,
           ri.import_order_item_id,
           ri.received_quantity,
           oi.product_id AS item_product_id,
           oi.ordered_quantity,
           oi.received_quantity AS prev_received,
           oi.not_arriving_quantity,
           oi.expected_unit_cost_ils,
           oi.supplier_unit_cost,
           oi.product_description
    FROM public.import_receipt_items ri
    JOIN public.import_order_items oi ON oi.id = ri.import_order_item_id
    WHERE ri.import_receipt_id = p_receipt_id
      AND ri.received_quantity > 0
    ORDER BY ri.id
    FOR UPDATE OF ri, oi
  LOOP
    IF v_line.item_product_id IS NULL THEN
      RAISE EXCEPTION 'הפריט "%" אינו מקושר למוצר במלאי — יש לקשר או ליצור מוצר לפני אישור',
        v_line.product_description;
    END IF;

    SELECT business_id INTO v_prod_bid FROM public.products WHERE id = v_line.item_product_id;
    IF v_prod_bid IS DISTINCT FROM v_receipt.business_id THEN
      RAISE EXCEPTION 'Product belongs to a different business';
    END IF;

    -- Provisional GOODS cost only. Import overheads are NOT capitalised here;
    -- the final landed cost adjustment happens at Phase 3 order closure.
    v_unit_cost := COALESCE(
      v_line.expected_unit_cost_ils,
      v_line.supplier_unit_cost * COALESCE(v_order.working_exchange_rate_to_ils, 1)
    );

    v_action := public.execute_inventory_transaction(
      p_business_id      => v_receipt.business_id,
      p_user_id          => v_caller,
      p_product_id       => v_line.item_product_id,
      p_action_type      => 'add',
      p_quantity_changed => v_line.received_quantity,
      p_purchase_unit_ils  => v_unit_cost,
      p_purchase_total_ils => v_unit_cost * v_line.received_quantity,
      p_supplier_id      => v_order.supplier_id,
      p_notes            => 'קליטת יבוא ' || v_order.import_number || ' · ' || v_receipt.receipt_number,
      p_source           => 'import_receiving',
      p_reference_type   => 'import_receipt_item',
      p_reference_id     => v_line.id,
      p_reference_meta   => jsonb_build_object(
        'import_order_id', v_order.id,
        'import_number', v_order.import_number,
        'import_receipt_id', v_receipt.id,
        'receipt_number', v_receipt.receipt_number,
        'import_order_item_id', v_line.import_order_item_id
      )
    );

    UPDATE public.import_receipt_items
    SET inventory_action_id = (v_action->>'action_id')::uuid,
        product_id = v_line.item_product_id,
        applied_at = now(),
        updated_at = now()
    WHERE id = v_line.id;

    v_new_received := v_line.prev_received + v_line.received_quantity;

    UPDATE public.import_order_items
    SET received_quantity = v_new_received,
        item_status = CASE
          WHEN v_new_received + not_arriving_quantity >= ordered_quantity THEN 'received'
          ELSE 'partially_received' END,
        updated_at = now()
    WHERE id = v_line.import_order_item_id;

    v_lines := v_lines + 1;
    v_units := v_units + v_line.received_quantity;

    IF v_new_received > v_line.ordered_quantity THEN
      v_overages := v_overages + 1;
      INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
      VALUES (v_order.id, v_order.business_id, 'receipt_overage_recorded', v_caller,
              jsonb_build_object('receipt_id', v_receipt.id,
                                 'import_order_item_id', v_line.import_order_item_id,
                                 'ordered', v_line.ordered_quantity,
                                 'received_total', v_new_received,
                                 'overage', v_new_received - v_line.ordered_quantity));
    ELSIF v_new_received + v_line.not_arriving_quantity < v_line.ordered_quantity THEN
      v_shortages := v_shortages + 1;
      INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
      VALUES (v_order.id, v_order.business_id, 'receipt_shortage_recorded', v_caller,
              jsonb_build_object('receipt_id', v_receipt.id,
                                 'import_order_item_id', v_line.import_order_item_id,
                                 'ordered', v_line.ordered_quantity,
                                 'received_total', v_new_received,
                                 'shortage', v_line.ordered_quantity - v_new_received - v_line.not_arriving_quantity));
    END IF;
  END LOOP;

  IF v_lines = 0 THEN
    RAISE EXCEPTION 'אין כמויות לקליטה — יש להזין לפחות שורה אחת';
  END IF;

  UPDATE public.import_receipts
  SET status = 'confirmed', confirmed_at = now(), confirmed_by = v_caller, updated_at = now()
  WHERE id = p_receipt_id;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (v_order.id, v_order.business_id, 'receipt_confirmed', v_caller,
          jsonb_build_object('receipt_id', v_receipt.id,
                             'receipt_number', v_receipt.receipt_number,
                             'lines', v_lines, 'units', v_units,
                             'shortage_lines', v_shortages, 'overage_lines', v_overages));

  SELECT EXISTS (
    SELECT 1 FROM public.import_order_items
    WHERE import_order_id = v_order.id
      AND item_status <> 'cancelled'
      AND GREATEST(ordered_quantity - received_quantity - not_arriving_quantity, 0) > 0
  ) INTO v_open;

  UPDATE public.import_orders
  SET status = CASE WHEN v_open THEN 'receiving' ELSE 'received_pending_costs' END,
      updated_at = now()
  WHERE id = v_order.id AND status NOT IN ('completed', 'cancelled');

  RETURN jsonb_build_object('success', true, 'receipt_id', v_receipt.id,
                            'lines', v_lines, 'units', v_units,
                            'order_status', CASE WHEN v_open THEN 'receiving' ELSE 'received_pending_costs' END);
END;
$function$
