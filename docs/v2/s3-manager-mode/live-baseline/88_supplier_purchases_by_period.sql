CREATE OR REPLACE FUNCTION public.supplier_purchases_by_period(p_business_id uuid, p_date_from timestamp with time zone, p_date_to timestamp with time zone, p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  IF NOT public.can_access_business_analytics(p_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;

  IF p_date_from IS NULL OR p_date_to IS NULL OR p_date_to < p_date_from THEN
    RAISE EXCEPTION 'invalid date range' USING ERRCODE = '22023';
  END IF;

  WITH act AS (
    SELECT
      COALESCE(ia.supplier_id, p.supplier_id) AS supplier_id,
      ABS(COALESCE(ia.quantity_changed, 0))   AS qty,
      COALESCE(
        ia.purchase_total_ils,
        ABS(COALESCE(ia.quantity_changed, 0)) * COALESCE(ia.purchase_unit_ils, p.cost, 0)
      ) AS cost_total
    FROM public.inventory_actions ia
    LEFT JOIN public.products p ON p.id = ia.product_id
    WHERE ia.business_id = p_business_id
      AND ia.timestamp >= p_date_from
      AND ia.timestamp <= p_date_to
      AND ia.action_type IN ('add', 'purchase')
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
      AND COALESCE(ia.supplier_id, p.supplier_id) IS NOT NULL
  ),
  ranked AS (
    SELECT
      a.supplier_id,
      COALESCE(s.name, 'ספק לא ידוע') AS supplier_name,
      SUM(a.qty)::bigint              AS product_count,
      ROUND(SUM(a.cost_total), 2)     AS total_cost
    FROM act a
    LEFT JOIN public.suppliers s ON s.id = a.supplier_id
    GROUP BY a.supplier_id, s.name
    ORDER BY SUM(a.qty) DESC
    LIMIT GREATEST(COALESCE(p_limit, 50), 1)
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'supplierId',   supplier_id,
               'supplierName', supplier_name,
               'productCount', product_count,
               'totalCost',    total_cost
             ) ORDER BY product_count DESC
           ),
           '[]'::jsonb
         )
  INTO v_result
  FROM ranked;

  RETURN v_result;
END;
$function$
;
