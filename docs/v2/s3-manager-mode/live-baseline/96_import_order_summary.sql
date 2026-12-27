CREATE OR REPLACE FUNCTION public.import_order_summary(p_import_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_order public.import_orders;
  v_rate numeric;
  v_res jsonb;
BEGIN
  SELECT * INTO v_order FROM public.import_orders WHERE id = p_import_order_id;
  IF v_order.id IS NULL OR NOT public.can_manage_business_imports(v_order.business_id, auth.uid()) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  v_rate := COALESCE(v_order.working_exchange_rate_to_ils, 1);

  SELECT jsonb_build_object(
    'import_number', v_order.import_number,
    'supplier_name', (SELECT name FROM public.suppliers WHERE id = v_order.supplier_id),
    'purchase_type', v_order.purchase_type,
    'status', v_order.status,
    'order_date', v_order.order_date,
    'closed_at', v_order.closed_at,
    'brands', (SELECT COALESCE(jsonb_agg(DISTINCT b.name), '[]'::jsonb)
               FROM public.import_order_items i
               JOIN public.brands b ON b.id = i.brand_id
               WHERE i.import_order_id = p_import_order_id),
    'ordered_units', (SELECT COALESCE(sum(ordered_quantity), 0) FROM public.import_order_items
                      WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'),
    'received_units', (SELECT COALESCE(sum(received_quantity), 0) FROM public.import_order_items
                       WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'),
    'not_arriving_units', (SELECT COALESCE(sum(not_arriving_quantity), 0) FROM public.import_order_items
                           WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'),
    'goods_cost_ils', (SELECT COALESCE(sum(COALESCE(expected_unit_cost_ils, supplier_unit_cost * v_rate)
                                           * received_quantity), 0)
                       FROM public.import_order_items
                       WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'),
    'additional_costs_ils', (SELECT COALESCE(sum(effective_amount_ils), 0) FROM public.import_costs
                             WHERE import_order_id = p_import_order_id),
    'overhead_per_unit_ils', (SELECT CASE WHEN COALESCE(sum(i.received_quantity), 0) > 0
        THEN round((SELECT COALESCE(sum(effective_amount_ils), 0) FROM public.import_costs
                    WHERE import_order_id = p_import_order_id) / sum(i.received_quantity), 4)
        ELSE 0 END
      FROM public.import_order_items i
      WHERE i.import_order_id = p_import_order_id AND i.item_status <> 'cancelled'),
    'planned_sales_value_ils', (SELECT COALESCE(sum(COALESCE(planned_sale_price_ils, 0) * received_quantity), 0)
                                FROM public.import_order_items
                                WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'),
    'payments_paid_ils', (SELECT COALESCE(sum(amount_ils), 0) FROM public.import_payments
                          WHERE import_order_id = p_import_order_id AND payment_status = 'paid'),
    'payments_outstanding_ils', (SELECT COALESCE(sum(amount_ils), 0) FROM public.import_payments
                                 WHERE import_order_id = p_import_order_id AND payment_status <> 'paid'),
    'adjustment_total_ils', (SELECT COALESCE(sum(total_variance_ils), 0) FROM public.import_cost_adjustments
                             WHERE import_order_id = p_import_order_id),
    'adjustment_applied_ils', (SELECT COALESCE(sum(applied_amount_ils), 0) FROM public.import_cost_adjustments
                               WHERE import_order_id = p_import_order_id),
    'adjustment_unabsorbed_ils', (SELECT COALESCE(sum(unabsorbed_amount_ils), 0) FROM public.import_cost_adjustments
                                  WHERE import_order_id = p_import_order_id)
  ) INTO v_res;

  RETURN v_res;
END;
$function$
;
