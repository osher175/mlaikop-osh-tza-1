CREATE OR REPLACE FUNCTION public.import_closure_readiness(p_import_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_order public.import_orders;
  v_rate numeric;
  v_overhead numeric;
  v_units numeric;
  v_per_unit numeric;
  v_has_receipt boolean;
  v_open_qty integer;
  v_unlinked integer;
  v_open_costs integer;
  v_open_drafts integer;
  v_items jsonb;
  v_already boolean;
BEGIN
  SELECT * INTO v_order FROM public.import_orders WHERE id = p_import_order_id;
  IF v_order.id IS NULL OR NOT public.can_manage_business_imports(v_order.business_id, auth.uid()) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;

  v_rate := COALESCE(v_order.working_exchange_rate_to_ils, 1);

  SELECT COALESCE(sum(effective_amount_ils), 0) INTO v_overhead
  FROM public.import_costs WHERE import_order_id = p_import_order_id;

  SELECT COALESCE(sum(received_quantity), 0) INTO v_units
  FROM public.import_order_items
  WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled';

  v_per_unit := CASE WHEN v_units > 0 THEN round(v_overhead / v_units, 4) ELSE 0 END;

  SELECT EXISTS (SELECT 1 FROM public.import_receipts
                 WHERE import_order_id = p_import_order_id AND status = 'confirmed')
    INTO v_has_receipt;

  SELECT COALESCE(sum(GREATEST(ordered_quantity - received_quantity - not_arriving_quantity, 0)), 0)
    INTO v_open_qty
  FROM public.import_order_items
  WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled';

  SELECT count(*) INTO v_unlinked
  FROM public.import_order_items
  WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'
    AND received_quantity > 0 AND product_id IS NULL;

  SELECT count(*) INTO v_open_costs
  FROM public.import_costs
  WHERE import_order_id = p_import_order_id AND final_amount IS NULL;

  SELECT count(*) INTO v_open_drafts
  FROM public.import_receipts
  WHERE import_order_id = p_import_order_id AND status = 'draft';

  SELECT EXISTS (SELECT 1 FROM public.import_cost_adjustments
                 WHERE import_order_id = p_import_order_id) INTO v_already;

  SELECT COALESCE(jsonb_agg(x ORDER BY x->>'description'), '[]'::jsonb) INTO v_items
  FROM (
    SELECT jsonb_build_object(
      'item_id', i.id,
      'product_id', i.product_id,
      'description', i.product_description,
      'received_quantity', i.received_quantity,
      'provisional_unit_cost_ils',
        round(COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate), 4),
      'overhead_per_unit_ils', v_per_unit,
      'final_unit_cost_ils',
        round(COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate) + v_per_unit, 4),
      'unit_variance_ils', v_per_unit,
      'total_variance_ils', round(v_per_unit * i.received_quantity, 2),
      'quantity_on_hand', COALESCE(p.quantity, 0),
      'current_product_cost_ils', COALESCE(p.cost, 0),
      'current_price_ils', p.price,
      'planned_sale_price_ils', i.planned_sale_price_ils,
      'gross_profit_per_unit_ils',
        CASE WHEN COALESCE(i.planned_sale_price_ils, p.price) IS NULL THEN NULL
             ELSE round(COALESCE(i.planned_sale_price_ils, p.price)
                  - (COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate) + v_per_unit), 2) END,
      'gross_margin_percent',
        CASE WHEN COALESCE(i.planned_sale_price_ils, p.price) IS NULL
                  OR COALESCE(i.planned_sale_price_ils, p.price) = 0 THEN NULL
             ELSE round(((COALESCE(i.planned_sale_price_ils, p.price)
                  - (COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate) + v_per_unit))
                  / COALESCE(i.planned_sale_price_ils, p.price)) * 100, 2) END
    ) AS x
    FROM public.import_order_items i
    LEFT JOIN public.products p ON p.id = i.product_id
    WHERE i.import_order_id = p_import_order_id
      AND i.item_status <> 'cancelled'
      AND i.received_quantity > 0
  ) s;

  RETURN jsonb_build_object(
    'order_status', v_order.status,
    'already_closed', v_order.status IN ('completed', 'cancelled'),
    'already_posted', v_already,
    'has_confirmed_receipt', v_has_receipt,
    'open_quantity', v_open_qty,
    'unlinked_received_items', v_unlinked,
    'unfinalized_cost_lines', v_open_costs,
    'open_draft_receipts', v_open_drafts,
    'total_overhead_ils', round(v_overhead, 2),
    'applicable_received_units', v_units,
    'overhead_per_unit_ils', v_per_unit,
    'can_close',
      (v_order.status NOT IN ('completed', 'cancelled'))
      AND v_has_receipt
      AND v_open_qty = 0
      AND v_unlinked = 0
      AND v_open_drafts = 0
      AND NOT v_already,
    'items', v_items
  );
END;
$function$
;
