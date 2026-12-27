CREATE OR REPLACE FUNCTION public.import_order_landed_cost(p_import_order_id uuid)
 RETURNS TABLE(item_id uuid, product_id uuid, product_description text, ordered_quantity integer, received_quantity integer, unit_purchase_cost_ils numeric, overhead_per_unit_ils numeric, expected_landed_unit_cost_ils numeric, planned_sale_price_ils numeric, expected_gross_profit_per_unit_ils numeric, expected_gross_margin_percent numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_business uuid;
  v_rate numeric;
  v_overhead numeric;
  v_units numeric;
  v_per_unit numeric;
BEGIN
  SELECT o.business_id, COALESCE(o.working_exchange_rate_to_ils, 1)
    INTO v_business, v_rate
  FROM public.import_orders o WHERE o.id = p_import_order_id;

  IF v_business IS NULL OR NOT public.can_manage_business_imports(v_business, auth.uid()) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;

  -- One row per logical cost line; effective_amount_ils = final when present, else estimate.
  -- Estimates and finals of the same line are NEVER summed together.
  SELECT COALESCE(sum(effective_amount_ils), 0) INTO v_overhead
  FROM public.import_costs WHERE import_order_id = p_import_order_id;

  SELECT COALESCE(sum(ordered_quantity), 0) INTO v_units
  FROM public.import_order_items
  WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled';

  v_per_unit := CASE WHEN v_units > 0 THEN round(v_overhead / v_units, 4) ELSE NULL END;

  RETURN QUERY
  SELECT
    i.id,
    i.product_id,
    i.product_description,
    i.ordered_quantity,
    i.received_quantity,
    round(COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate), 4),
    v_per_unit,
    CASE WHEN v_per_unit IS NULL THEN NULL
         ELSE round(COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate) + v_per_unit, 4) END,
    i.planned_sale_price_ils,
    CASE WHEN v_per_unit IS NULL OR i.planned_sale_price_ils IS NULL THEN NULL
         ELSE round(i.planned_sale_price_ils
              - (COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate) + v_per_unit), 4) END,
    CASE WHEN v_per_unit IS NULL OR i.planned_sale_price_ils IS NULL OR i.planned_sale_price_ils = 0 THEN NULL
         ELSE round(((i.planned_sale_price_ils
              - (COALESCE(i.expected_unit_cost_ils, i.supplier_unit_cost * v_rate) + v_per_unit))
              / i.planned_sale_price_ils) * 100, 2) END
  FROM public.import_order_items i
  WHERE i.import_order_id = p_import_order_id
  ORDER BY i.created_at;
END;
$function$
