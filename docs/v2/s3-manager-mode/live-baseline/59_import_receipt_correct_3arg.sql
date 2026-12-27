CREATE OR REPLACE FUNCTION public.import_receipt_correct(p_receipt_item_id uuid, p_quantity_delta integer, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_ri record;
  v_receipt public.import_receipts;
  v_order public.import_orders;
  v_unit_cost numeric;
  v_action jsonb;
  v_correction_id uuid;
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  IF p_quantity_delta = 0 THEN RAISE EXCEPTION 'Correction quantity must not be zero'; END IF;
  IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Correction reason is required'; END IF;

  SELECT ri.*, oi.product_id AS item_product_id, oi.ordered_quantity,
         oi.received_quantity AS item_received, oi.not_arriving_quantity,
         oi.expected_unit_cost_ils, oi.supplier_unit_cost
  INTO v_ri
  FROM public.import_receipt_items ri
  JOIN public.import_order_items oi ON oi.id = ri.import_order_item_id
  WHERE ri.id = p_receipt_item_id
  FOR UPDATE OF ri, oi;
  IF NOT FOUND THEN RAISE EXCEPTION 'Receipt line not found'; END IF;

  SELECT * INTO v_receipt FROM public.import_receipts WHERE id = v_ri.import_receipt_id FOR UPDATE;
  IF NOT public.can_manage_business_imports(v_receipt.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  IF v_receipt.status <> 'confirmed' THEN
    RAISE EXCEPTION 'Only confirmed receipts can be corrected';
  END IF;

  SELECT * INTO v_order FROM public.import_orders WHERE id = v_receipt.import_order_id FOR UPDATE;

  IF v_ri.item_product_id IS NULL THEN RAISE EXCEPTION 'Receipt line is not linked to a product'; END IF;
  IF v_ri.item_received + p_quantity_delta < 0 THEN
    RAISE EXCEPTION 'Correction would make the received quantity negative';
  END IF;

  v_unit_cost := COALESCE(
    v_ri.expected_unit_cost_ils,
    v_ri.supplier_unit_cost * COALESCE(v_order.working_exchange_rate_to_ils, 1)
  );

  IF p_quantity_delta > 0 THEN
    v_action := public.execute_inventory_transaction(
      p_business_id => v_receipt.business_id, p_user_id => v_caller,
      p_product_id => v_ri.item_product_id, p_action_type => 'add',
      p_quantity_changed => p_quantity_delta,
      p_purchase_unit_ils => v_unit_cost,
      p_purchase_total_ils => v_unit_cost * p_quantity_delta,
      p_supplier_id => v_order.supplier_id,
      p_notes => 'תיקון קליטת יבוא ' || v_receipt.receipt_number || ' · ' || p_reason,
      p_source => 'import_receiving_correction',
      p_reference_type => 'import_receipt_item',
      p_reference_id => v_ri.id,
      p_reference_meta => jsonb_build_object('import_order_id', v_order.id,
        'import_number', v_order.import_number, 'import_receipt_id', v_receipt.id,
        'receipt_number', v_receipt.receipt_number, 'reason', p_reason)
    );
  ELSE
    -- financially neutral reduction: never recorded as a sale
    v_action := public.execute_inventory_transaction(
      p_business_id => v_receipt.business_id, p_user_id => v_caller,
      p_product_id => v_ri.item_product_id, p_action_type => 'adjust',
      p_quantity_changed => p_quantity_delta,
      p_notes => 'תיקון קליטת יבוא ' || v_receipt.receipt_number || ' · ' || p_reason,
      p_source => 'import_receiving_correction',
      p_reference_type => 'import_receipt_item',
      p_reference_id => v_ri.id,
      p_reference_meta => jsonb_build_object('import_order_id', v_order.id,
        'import_number', v_order.import_number, 'import_receipt_id', v_receipt.id,
        'receipt_number', v_receipt.receipt_number, 'reason', p_reason)
    );
  END IF;

  INSERT INTO public.import_receipt_corrections
    (business_id, import_order_id, import_receipt_id, import_receipt_item_id,
     product_id, quantity_delta, reason, inventory_action_id, created_by)
  VALUES (v_receipt.business_id, v_order.id, v_receipt.id, v_ri.id,
          v_ri.item_product_id, p_quantity_delta, p_reason,
          (v_action->>'action_id')::uuid, v_caller)
  RETURNING id INTO v_correction_id;

  UPDATE public.import_order_items
  SET received_quantity = v_ri.item_received + p_quantity_delta,
      item_status = CASE
        WHEN v_ri.item_received + p_quantity_delta + not_arriving_quantity >= ordered_quantity THEN 'received'
        WHEN v_ri.item_received + p_quantity_delta > 0 THEN 'partially_received'
        ELSE 'pending' END,
      updated_at = now()
  WHERE id = v_ri.import_order_item_id;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (v_order.id, v_order.business_id, 'receipt_corrected', v_caller,
          jsonb_build_object('receipt_id', v_receipt.id, 'receipt_item_id', v_ri.id,
                             'delta', p_quantity_delta, 'reason', p_reason,
                             'correction_id', v_correction_id));

  RETURN jsonb_build_object('success', true, 'correction_id', v_correction_id,
                            'inventory_action_id', v_action->>'action_id');
END;
$function$
