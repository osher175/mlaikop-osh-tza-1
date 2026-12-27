CREATE OR REPLACE FUNCTION public.import_orders_page(p_business_id uuid, p_scope text DEFAULT 'active'::text, p_search text DEFAULT NULL::text, p_status text DEFAULT NULL::text, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(id uuid, import_number text, supplier_id uuid, supplier_name text, purchase_type text, status text, currency_code text, order_date date, estimated_arrival_date date, ordered_units bigint, received_units bigint, goods_cost_ils numeric, import_costs_ils numeric, estimated_total_cost_ils numeric, paid_ils numeric, remaining_payment_ils numeric, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);
  v_offset integer := GREATEST(COALESCE(p_offset, 0), 0);
  v_search text := NULLIF(trim(COALESCE(p_search, '')), '');
BEGIN
  IF NOT public.can_manage_business_imports(p_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH base AS (
    SELECT o.*, s.name AS supplier_name
    FROM public.import_orders o
    LEFT JOIN public.suppliers s ON s.id = o.supplier_id
    WHERE o.business_id = p_business_id
      AND (p_status IS NULL OR o.status = p_status)
      AND (
        p_scope = 'all'
        OR (p_scope = 'active' AND o.status NOT IN ('completed', 'cancelled'))
        OR (p_scope = 'completed' AND o.status IN ('completed', 'cancelled'))
      )
      AND (
        v_search IS NULL
        OR o.import_number ILIKE '%' || v_search || '%'
        OR COALESCE(s.name, '') ILIKE '%' || v_search || '%'
        OR COALESCE(o.supplier_order_reference, '') ILIKE '%' || v_search || '%'
      )
  ),
  counted AS (SELECT count(*) AS c FROM base),
  paged AS (
    SELECT * FROM base
    ORDER BY order_date DESC, created_at DESC
    LIMIT v_limit OFFSET v_offset
  )
  SELECT
    p.id,
    p.import_number,
    p.supplier_id,
    p.supplier_name,
    p.purchase_type,
    p.status,
    p.currency_code,
    p.order_date,
    p.estimated_arrival_date,
    COALESCE(it.ordered_units, 0)::bigint,
    COALESCE(it.received_units, 0)::bigint,
    COALESCE(it.goods_cost_ils, 0)::numeric,
    COALESCE(c.costs_ils, 0)::numeric,
    (COALESCE(it.goods_cost_ils, 0) + COALESCE(c.costs_ils, 0))::numeric,
    COALESCE(pm.paid_ils, 0)::numeric,
    GREATEST(
      (COALESCE(it.goods_cost_ils, 0) + COALESCE(c.costs_ils, 0)) - COALESCE(pm.paid_ils, 0),
      0
    )::numeric,
    (SELECT c FROM counted)
  FROM paged p
  LEFT JOIN LATERAL (
    SELECT sum(i.ordered_quantity) AS ordered_units,
           sum(i.received_quantity) AS received_units,
           sum(round(i.ordered_quantity * COALESCE(
                 i.expected_unit_cost_ils,
                 i.supplier_unit_cost * COALESCE(p.working_exchange_rate_to_ils, 1)
               ), 2)) AS goods_cost_ils
    FROM public.import_order_items i
    WHERE i.import_order_id = p.id AND i.item_status <> 'cancelled'
  ) it ON true
  LEFT JOIN LATERAL (
    SELECT sum(x.amount_ils) AS costs_ils
    FROM public.import_costs x WHERE x.import_order_id = p.id
  ) c ON true
  LEFT JOIN LATERAL (
    SELECT sum(y.amount_ils) AS paid_ils
    FROM public.import_payments y
    WHERE y.import_order_id = p.id AND y.payment_status = 'paid'
  ) pm ON true;
END;
$function$
