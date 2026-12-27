CREATE OR REPLACE FUNCTION public.get_top_sales_by_dimension(p_business_id uuid, p_date_from timestamp with time zone, p_date_to timestamp with time zone, p_dimension text DEFAULT 'product'::text, p_limit integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  result jsonb;
BEGIN
  IF p_business_id IS NULL
     OR public.can_access_business_analytics(p_business_id, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;

  WITH moves AS (
    SELECT ia.product_id, ABS(ia.quantity_changed) AS units
    FROM public.inventory_actions ia
    WHERE ia.action_type IN ('remove', 'sale')
      AND ia.business_id = p_business_id
      AND ia.timestamp >= p_date_from AND ia.timestamp < p_date_to + interval '1 second'
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
  ), revenue AS (
    SELECT ia.product_id, ia.sale_total_ils AS gross
    FROM public.inventory_actions ia
    WHERE ia.business_id = p_business_id
      AND ia.action_type IN ('remove', 'sale')
      AND ia.sale_total_ils IS NOT NULL
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
      AND ia.reference_type IS DISTINCT FROM 'sale_transaction'
      AND ia.timestamp >= p_date_from
      AND ia.timestamp < p_date_to + interval '1 second'
    UNION ALL
    SELECT l.product_id, l.line_revenue_gross_ils
    FROM public.sale_lines l
    JOIN public.sale_transactions t
      ON t.id = l.transaction_id AND t.business_id = l.business_id
    WHERE l.business_id = p_business_id
      AND t.status = 'completed'
      AND t.reversed_at IS NULL
      AND t.sold_at >= p_date_from
      AND t.sold_at < p_date_to + interval '1 second'
  ), labeled AS (
    SELECT
      CASE p_dimension
        WHEN 'brand' THEN COALESCE(b.id::text, 'unknown')
        WHEN 'category' THEN COALESCE(pc.id::text, 'unknown')
        WHEN 'supplier' THEN COALESCE(s.id::text, 'unknown')
        ELSE p.id::text
      END AS key,
      CASE p_dimension
        WHEN 'brand' THEN COALESCE(b.name, 'ללא מותג')
        WHEN 'category' THEN COALESCE(pc.name, 'ללא קטגוריה')
        WHEN 'supplier' THEN COALESCE(s.name, 'ללא ספק')
        ELSE p.name
      END AS label,
      src.units,
      src.gross
    FROM (
      SELECT product_id, units, NULL::numeric AS gross FROM moves
      UNION ALL
      SELECT product_id, 0::numeric, gross FROM revenue
    ) src
    JOIN public.products p ON p.id = src.product_id AND p.business_id = p_business_id
    LEFT JOIN public.brands b ON b.id = p.brand_id
    LEFT JOIN public.product_categories pc ON pc.id = p.product_category_id
    LEFT JOIN public.suppliers s ON s.id = p.supplier_id
  ), ranked AS (
    SELECT key, label,
           SUM(units) AS quantity_sold,
           COALESCE(SUM(gross), 0) AS revenue
    FROM labeled
    GROUP BY key, label
    ORDER BY SUM(units) DESC, COALESCE(SUM(gross), 0) DESC
    LIMIT p_limit
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'key', key,
           'label', label,
           'quantity_sold', quantity_sold,
           'revenue', revenue
         ) ORDER BY quantity_sold DESC, revenue DESC), '[]'::jsonb)
    INTO result
  FROM ranked;

  RETURN result;
END;
$function$
;
