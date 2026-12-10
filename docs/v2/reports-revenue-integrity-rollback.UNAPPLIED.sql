-- UNAPPLIED. Restores the reviewed production reports_aggregate.
-- The dimension function returns to the installed definition 71a45104f7ce4599b418f00cad042749.
-- This rollback does not modify stored sales, sale lines, or inventory movements.
-- It does not replace can_access_business_analytics or sale_cost_known.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
DECLARE
  v_reports text;
  v_dimension text;
BEGIN
  IF to_regprocedure('public.reports_aggregate(uuid,timestamptz,timestamptz)') IS NULL
     OR to_regprocedure('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'reporting functions are missing';
  END IF;
  v_reports := pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure);
  v_dimension := pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure);
  IF md5(replace(v_reports, E'\r\n', E'\n')) IS DISTINCT FROM '7d964a213ef5773d21a31e8540ba8dcb' THEN
    RAISE EXCEPTION 'reports_aggregate fingerprint mismatch raw % normalized % expected %',
      md5(v_reports), md5(replace(v_reports, E'\r\n', E'\n')), '7d964a213ef5773d21a31e8540ba8dcb';
  END IF;
  IF md5(replace(v_dimension, E'\r\n', E'\n')) IS DISTINCT FROM '64e743dc997f1f4b1ad73719a239e77d' THEN
    RAISE EXCEPTION 'get_top_sales_by_dimension fingerprint mismatch raw % normalized % expected %',
      md5(v_dimension), md5(replace(v_dimension, E'\r\n', E'\n')), '64e743dc997f1f4b1ad73719a239e77d';
  END IF;
END;
$guard$;

CREATE OR REPLACE FUNCTION public.reports_aggregate(business_id uuid, date_from timestamp with time zone, date_to timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_added integer;
  total_removed integer;
  total_value numeric;
  gross_profit numeric;
  net_profit numeric;
  revenue_gross numeric;
  revenue_net numeric;
  cogs_total numeric;
  quick_gross numeric := 0;
  quick_profit numeric := 0;
  top_product text;
  suppliers_breakdown jsonb := '[]'::jsonb;
  timeline_breakdown jsonb := '[]'::jsonb;
  top_products_list jsonb := '[]'::jsonb;
  purchases_breakdown jsonb := '[]'::jsonb;
BEGIN
  IF NOT public.can_access_business_analytics(reports_aggregate.business_id, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(SUM(ia.quantity_changed), 0) INTO total_added
  FROM public.inventory_actions ia
  WHERE ia.action_type = 'add'
    AND ia.business_id = reports_aggregate.business_id
    AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
    AND ia.is_reversal = false AND ia.reversed_at IS NULL;

  SELECT COALESCE(SUM(ABS(ia.quantity_changed)), 0) INTO total_removed
  FROM public.inventory_actions ia
  WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
    AND ia.business_id = reports_aggregate.business_id
    AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
    AND ia.is_reversal = false AND ia.reversed_at IS NULL;

  SELECT COALESCE(SUM(ia.quantity_changed * COALESCE(ia.purchase_unit_ils, p.cost, 0)), 0) INTO total_value
  FROM public.inventory_actions ia
  JOIN public.products p ON p.id = ia.product_id
  WHERE ia.action_type = 'add'
    AND ia.business_id = reports_aggregate.business_id
    AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
    AND ia.is_reversal = false AND ia.reversed_at IS NULL;

  SELECT COALESCE(SUM(ia.sale_total_ils), 0) INTO revenue_gross
  FROM public.inventory_actions ia
  WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
    AND ia.sale_total_ils IS NOT NULL
    AND ia.business_id = reports_aggregate.business_id
    AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
    AND ia.is_reversal = false AND ia.reversed_at IS NULL;

  IF to_regclass('public.sale_lines') IS NOT NULL THEN
    SELECT COALESCE(SUM(l.line_revenue_gross_ils), 0),
           COALESCE(SUM(l.line_revenue_net_ils - l.line_cost_ex_vat_ils) FILTER (WHERE l.unit_cost_ils IS NOT NULL), 0)
      INTO quick_gross, quick_profit
    FROM public.sale_lines l
    JOIN public.sale_transactions t
      ON t.id = l.transaction_id AND t.business_id = l.business_id
    WHERE l.business_id = reports_aggregate.business_id
      AND t.status = 'completed'
      AND t.sold_at >= date_from AND t.sold_at < date_to + interval '1 second';
  END IF;

  revenue_gross := revenue_gross + quick_gross;
  revenue_net := revenue_gross / 1.18;

  SELECT COALESCE(SUM(ia.cost_snapshot_ils * ABS(ia.quantity_changed)), 0) INTO cogs_total
  FROM public.inventory_actions ia
  WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
    AND ia.sale_total_ils IS NOT NULL
    AND public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
    AND ia.business_id = reports_aggregate.business_id
    AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
    AND ia.is_reversal = false AND ia.reversed_at IS NULL;

  SELECT COALESCE(SUM((ia.sale_total_ils / 1.18) - ia.cost_snapshot_ils * ABS(ia.quantity_changed)), 0)
    INTO gross_profit
  FROM public.inventory_actions ia
  WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
    AND ia.sale_total_ils IS NOT NULL
    AND public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
    AND ia.business_id = reports_aggregate.business_id
    AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
    AND ia.is_reversal = false AND ia.reversed_at IS NULL;

  gross_profit := gross_profit + quick_profit;
  net_profit := ROUND(gross_profit, 2);

  SELECT p.name INTO top_product
  FROM public.inventory_actions ia
  JOIN public.products p ON p.id = ia.product_id
  WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
    AND ia.business_id = reports_aggregate.business_id
    AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
    AND ia.is_reversal = false AND ia.reversed_at IS NULL
  GROUP BY p.name
  ORDER BY SUM(ABS(ia.quantity_changed)) DESC
  LIMIT 1;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO suppliers_breakdown
  FROM (
    SELECT s.id as supplier_id, COALESCE(s.name, 'ללא ספק') as supplier_name,
           SUM(ia.quantity_changed) as total_purchased
    FROM public.inventory_actions ia
    LEFT JOIN public.products p ON p.id = ia.product_id
    LEFT JOIN public.suppliers s ON s.id = p.supplier_id
    WHERE ia.action_type = 'add'
      AND ia.business_id = reports_aggregate.business_id
      AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
    GROUP BY s.id, s.name
    ORDER BY SUM(ia.quantity_changed) DESC
  ) t;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO timeline_breakdown
  FROM (
    SELECT to_char(ia.timestamp, 'YYYY-MM-DD') as date,
           SUM(ABS(ia.quantity_changed)) as sales,
           COALESCE(SUM(ia.sale_total_ils), 0) as sales_amount
    FROM public.inventory_actions ia
    WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
      AND ia.business_id = reports_aggregate.business_id
      AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
    GROUP BY to_char(ia.timestamp, 'YYYY-MM-DD')
    ORDER BY to_char(ia.timestamp, 'YYYY-MM-DD')
  ) t;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO top_products_list
  FROM (
    SELECT p.id as product_id, p.name as product_name,
           SUM(ABS(ia.quantity_changed)) as quantity_sold,
           COALESCE(SUM(ia.sale_total_ils), 0) as revenue
    FROM public.inventory_actions ia
    JOIN public.products p ON p.id = ia.product_id
    WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
      AND ia.business_id = reports_aggregate.business_id
      AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
    GROUP BY p.id, p.name
    ORDER BY SUM(ABS(ia.quantity_changed)) DESC
    LIMIT 20
  ) t;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO purchases_breakdown
  FROM (
    SELECT to_char(ia.timestamp, 'YYYY-MM') as month,
           SUM(ia.quantity_changed) as quantity,
           COALESCE(SUM(ia.purchase_total_ils), SUM(ia.quantity_changed * COALESCE(ia.purchase_unit_ils, p.cost, 0))) as amount
    FROM public.inventory_actions ia
    LEFT JOIN public.products p ON p.id = ia.product_id
    WHERE ia.action_type = 'add'
      AND ia.business_id = reports_aggregate.business_id
      AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
    GROUP BY to_char(ia.timestamp, 'YYYY-MM')
    ORDER BY to_char(ia.timestamp, 'YYYY-MM')
  ) t;

  RETURN jsonb_build_object(
    'total_added', total_added,
    'total_removed', total_removed,
    'total_value', total_value,
    'gross_profit', ROUND(gross_profit, 2),
    'net_profit', net_profit,
    'top_product', top_product,
    'suppliers_breakdown', suppliers_breakdown,
    'timeline_breakdown', timeline_breakdown,
    'top_products_list', top_products_list,
    'purchases_breakdown', purchases_breakdown
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_top_sales_by_dimension(p_business_id uuid, p_date_from timestamp with time zone, p_date_to timestamp with time zone, p_dimension text DEFAULT 'product'::text, p_limit integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  result jsonb;
BEGIN
  -- === Phase A2.S1 authorization guard (tenant isolation) ===
  IF NOT public.can_access_business_analytics(p_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;
  -- === end guard ===

  IF p_dimension = 'brand' THEN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO result FROM (
      SELECT COALESCE(b.id::text,'unknown') AS key, COALESCE(b.name,'ללא מותג') AS label,
        SUM(ABS(ia.quantity_changed)) AS quantity_sold, COALESCE(SUM(ia.sale_total_ils),0) AS revenue
      FROM public.inventory_actions ia
      JOIN public.products p ON p.id = ia.product_id
      LEFT JOIN public.brands b ON b.id = p.brand_id
      WHERE (ia.action_type='remove' OR ia.action_type='sale')
        AND ia.business_id = p_business_id
        AND ia.timestamp >= p_date_from AND ia.timestamp < p_date_to + interval '1 second'
        AND ia.is_reversal = false AND ia.reversed_at IS NULL
      GROUP BY b.id, b.name ORDER BY SUM(ABS(ia.quantity_changed)) DESC LIMIT p_limit
    ) t;
  ELSIF p_dimension = 'category' THEN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO result FROM (
      SELECT COALESCE(pc.id::text,'unknown') AS key, COALESCE(pc.name,'ללא קטגוריה') AS label,
        SUM(ABS(ia.quantity_changed)) AS quantity_sold, COALESCE(SUM(ia.sale_total_ils),0) AS revenue
      FROM public.inventory_actions ia
      JOIN public.products p ON p.id = ia.product_id
      LEFT JOIN public.product_categories pc ON pc.id = p.product_category_id
      WHERE (ia.action_type='remove' OR ia.action_type='sale')
        AND ia.business_id = p_business_id
        AND ia.timestamp >= p_date_from AND ia.timestamp < p_date_to + interval '1 second'
        AND ia.is_reversal = false AND ia.reversed_at IS NULL
      GROUP BY pc.id, pc.name ORDER BY SUM(ABS(ia.quantity_changed)) DESC LIMIT p_limit
    ) t;
  ELSIF p_dimension = 'supplier' THEN
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO result FROM (
      SELECT COALESCE(s.id::text,'unknown') AS key, COALESCE(s.name,'ללא ספק') AS label,
        SUM(ABS(ia.quantity_changed)) AS quantity_sold, COALESCE(SUM(ia.sale_total_ils),0) AS revenue
      FROM public.inventory_actions ia
      JOIN public.products p ON p.id = ia.product_id
      LEFT JOIN public.suppliers s ON s.id = p.supplier_id
      WHERE (ia.action_type='remove' OR ia.action_type='sale')
        AND ia.business_id = p_business_id
        AND ia.timestamp >= p_date_from AND ia.timestamp < p_date_to + interval '1 second'
        AND ia.is_reversal = false AND ia.reversed_at IS NULL
      GROUP BY s.id, s.name ORDER BY SUM(ABS(ia.quantity_changed)) DESC LIMIT p_limit
    ) t;
  ELSE
    SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO result FROM (
      SELECT p.id::text AS key, p.name AS label,
        SUM(ABS(ia.quantity_changed)) AS quantity_sold, COALESCE(SUM(ia.sale_total_ils),0) AS revenue
      FROM public.inventory_actions ia
      JOIN public.products p ON p.id = ia.product_id
      WHERE (ia.action_type='remove' OR ia.action_type='sale')
        AND ia.business_id = p_business_id
        AND ia.timestamp >= p_date_from AND ia.timestamp < p_date_to + interval '1 second'
        AND ia.is_reversal = false AND ia.reversed_at IS NULL
      GROUP BY p.id, p.name ORDER BY SUM(ABS(ia.quantity_changed)) DESC LIMIT p_limit
    ) t;
  END IF;
  RETURN result;
END;
$function$;


REVOKE ALL ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) FROM anon;
REVOKE ALL ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) FROM authenticated;
REVOKE ALL ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) FROM service_role;
GRANT EXECUTE ON FUNCTION public.reports_aggregate(uuid, timestamptz, timestamptz) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) FROM anon;
REVOKE ALL ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) FROM authenticated;
REVOKE ALL ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) FROM service_role;
GRANT EXECUTE ON FUNCTION public.get_top_sales_by_dimension(uuid, timestamptz, timestamptz, text, integer) TO authenticated, service_role;

DO $restored$
BEGIN
  IF md5(replace(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure), E'\r\n', E'\n'))
       IS DISTINCT FROM '563bbcc31a57cc74902e8c46c69afbc2' THEN
    RAISE EXCEPTION 'reports_aggregate fingerprint mismatch raw % normalized % expected %',
      md5(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure)),
      md5(replace(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure), E'\r\n', E'\n')),
      '563bbcc31a57cc74902e8c46c69afbc2';
  END IF;
  IF md5(replace(pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure), E'\r\n', E'\n'))
       IS DISTINCT FROM '71a45104f7ce4599b418f00cad042749' THEN
    RAISE EXCEPTION 'get_top_sales_by_dimension fingerprint mismatch raw % normalized % expected %',
      md5(pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure)),
      md5(replace(pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure), E'\r\n', E'\n')),
      '71a45104f7ce4599b418f00cad042749';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE') THEN
    RAISE EXCEPTION 'rollback did not restore privileges';
  END IF;
END;
$restored$;

COMMIT;
