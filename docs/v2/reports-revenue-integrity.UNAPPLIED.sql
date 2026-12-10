-- UNAPPLIED. Do not copy into supabase/migrations and do not run without a separate approval.
-- Adds completed Quick Sale line totals to the live report functions.
-- Legacy revenue stays inventory_actions.sale_total_ils.
-- Quick Sale inventory rows are excluded from that sum, including a row whose sale_total_ils was filled.
-- Quick Sale revenue is sale_lines.line_revenue_gross_ils. It is never unit price times quantity.
-- Profit is ex-VAT revenue minus ex-VAT cost, and only when every included sale has a known cost.
-- A null cost is unknown. A stored zero is a real zero on a Quick Sale or a legacy_sale_request.
-- On older sale rows a zero snapshot stays unknown, matching the dashboard.
-- An incomplete profit is JSON null. It is not zero.
-- gross_profit and net_profit are that same ex-VAT total, or both null. The response keys stay the same.
-- can_access_business_analytics is not replaced.
-- Day labels stay on the session timezone, the same expression as the installed production function.
-- The window predicate is unchanged: timestamp >= date_from AND timestamp < date_to + 1 second.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TEMP TABLE pg_temp.report_integrity_guard (
  reports_owner oid,
  dimension_owner oid,
  access_fingerprint text
) ON COMMIT DROP;

INSERT INTO pg_temp.report_integrity_guard
SELECT r.proowner, d.proowner, md5(replace(pg_get_functiondef('public.can_access_business_analytics(uuid,uuid)'::regprocedure), E'\r\n', E'\n'))
FROM pg_proc r, pg_proc d
WHERE r.oid = 'public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure
  AND d.oid = 'public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure;

DO $guard$
DECLARE
  v_reports text;
  v_dimension text;
BEGIN
  IF to_regprocedure('public.reports_aggregate(uuid,timestamptz,timestamptz)') IS NULL
     OR to_regprocedure('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)') IS NULL
     OR to_regprocedure('public.can_access_business_analytics(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'reporting functions are missing';
  END IF;
  v_reports := pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure);
  v_dimension := pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure);
  IF md5(replace(v_reports, E'\r\n', E'\n')) IS DISTINCT FROM '563bbcc31a57cc74902e8c46c69afbc2' THEN
    RAISE EXCEPTION 'reports_aggregate fingerprint mismatch raw % normalized % expected %',
      md5(v_reports), md5(replace(v_reports, E'\r\n', E'\n')), '563bbcc31a57cc74902e8c46c69afbc2';
  END IF;
  IF md5(replace(v_dimension, E'\r\n', E'\n')) IS DISTINCT FROM '71a45104f7ce4599b418f00cad042749' THEN
    RAISE EXCEPTION 'get_top_sales_by_dimension fingerprint mismatch raw % normalized % expected %',
      md5(v_dimension), md5(replace(v_dimension, E'\r\n', E'\n')), '71a45104f7ce4599b418f00cad042749';
  END IF;
  IF to_regprocedure('public.sale_cost_known(numeric,text)') IS NULL THEN
    RAISE EXCEPTION 'sale_cost_known is missing';
  END IF;
  IF md5(replace(pg_get_functiondef('public.can_access_business_analytics(uuid,uuid)'::regprocedure), E'\r\n', E'\n'))
       IS DISTINCT FROM '5ba1130c8313cc676d9c2dd061d4e851' THEN
    RAISE EXCEPTION 'can_access_business_analytics fingerprint mismatch raw % normalized % expected %',
      md5(pg_get_functiondef('public.can_access_business_analytics(uuid,uuid)'::regprocedure)),
      md5(replace(pg_get_functiondef('public.can_access_business_analytics(uuid,uuid)'::regprocedure), E'\r\n', E'\n')),
      '5ba1130c8313cc676d9c2dd061d4e851';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)', 'EXECUTE') THEN
    RAISE EXCEPTION 'reporting privileges differ from the installed functions';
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
  top_product text;
  suppliers_breakdown jsonb := '[]'::jsonb;
  timeline_breakdown jsonb := '[]'::jsonb;
  top_products_list jsonb := '[]'::jsonb;
  purchases_breakdown jsonb := '[]'::jsonb;
BEGIN
  IF reports_aggregate.business_id IS NULL
     OR public.can_access_business_analytics(reports_aggregate.business_id, auth.uid()) IS DISTINCT FROM true THEN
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

  WITH legacy AS (
    SELECT ia.timestamp AS sold_at,
           ia.product_id,
           ia.sale_total_ils AS gross,
           round(ia.sale_total_ils / numeric '1.18', 2) AS net,
           ia.cost_snapshot_ils AS unit_cost,
           ABS(ia.quantity_changed)::numeric AS units,
           ia.reference_type,
           'legacy'::text AS source
    FROM public.inventory_actions ia
    WHERE ia.business_id = reports_aggregate.business_id
      AND ia.action_type IN ('remove', 'sale')
      AND ia.sale_total_ils IS NOT NULL
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
      AND ia.reference_type IS DISTINCT FROM 'sale_transaction'
      AND ia.timestamp >= date_from
      AND ia.timestamp < date_to + interval '1 second'
  ), quick AS (
    SELECT t.sold_at,
           l.product_id,
           l.line_revenue_gross_ils AS gross,
           l.line_revenue_net_ils AS net,
           l.unit_cost_ils AS unit_cost,
           l.quantity::numeric AS units,
           l.line_cost_ex_vat_ils AS stored_cost,
           'sale_transaction'::text AS reference_type,
           'quick'::text AS source
    FROM public.sale_lines l
    JOIN public.sale_transactions t
      ON t.id = l.transaction_id AND t.business_id = l.business_id
    WHERE l.business_id = reports_aggregate.business_id
      AND t.status = 'completed'
      AND t.reversed_at IS NULL
      AND t.sold_at >= date_from
      AND t.sold_at < date_to + interval '1 second'
  ), revenue AS (
    SELECT sold_at, product_id, gross, net, unit_cost, units, NULL::numeric AS stored_cost, reference_type, source
    FROM legacy
    UNION ALL
    SELECT sold_at, product_id, gross, net, unit_cost, units, stored_cost, reference_type, source
    FROM quick
  ), priced AS (
    SELECT *,
      CASE
        WHEN source = 'quick' THEN unit_cost IS NOT NULL
        ELSE public.sale_cost_known(unit_cost, reference_type)
      END AS cost_known,
      CASE
        WHEN source = 'quick' THEN COALESCE(stored_cost, round(unit_cost * units, 2))
        ELSE round(unit_cost * units, 2)
      END AS line_cost
    FROM revenue
  )
  SELECT COALESCE(SUM(gross), 0),
         CASE
           WHEN COUNT(*) FILTER (WHERE NOT cost_known) > 0 THEN NULL
           ELSE COALESCE(SUM(net - line_cost), 0)
         END
    INTO revenue_gross, gross_profit
  FROM priced;

  net_profit := gross_profit;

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

  WITH movement_days AS (
    SELECT to_char(ia.timestamp, 'YYYY-MM-DD') AS day,
           SUM(ABS(ia.quantity_changed)) AS sales
    FROM public.inventory_actions ia
    WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
      AND ia.business_id = reports_aggregate.business_id
      AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
    GROUP BY 1
  ), money_days AS (
    SELECT to_char(sold_at, 'YYYY-MM-DD') AS day,
           SUM(gross) AS sales_amount
    FROM (
      SELECT ia.timestamp AS sold_at, ia.sale_total_ils AS gross
      FROM public.inventory_actions ia
      WHERE ia.business_id = reports_aggregate.business_id
        AND ia.action_type IN ('remove', 'sale')
        AND ia.sale_total_ils IS NOT NULL
        AND ia.is_reversal = false
        AND ia.reversed_at IS NULL
        AND ia.reference_type IS DISTINCT FROM 'sale_transaction'
        AND ia.timestamp >= date_from
        AND ia.timestamp < date_to + interval '1 second'
      UNION ALL
      SELECT t.sold_at, l.line_revenue_gross_ils
      FROM public.sale_lines l
      JOIN public.sale_transactions t
        ON t.id = l.transaction_id AND t.business_id = l.business_id
      WHERE l.business_id = reports_aggregate.business_id
        AND t.status = 'completed'
        AND t.reversed_at IS NULL
        AND t.sold_at >= date_from
        AND t.sold_at < date_to + interval '1 second'
    ) money
    GROUP BY 1
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'date', day,
           'sales', sales,
           'sales_amount', sales_amount
         ) ORDER BY day), '[]'::jsonb)
    INTO timeline_breakdown
  FROM (
    SELECT COALESCE(movement_days.day, money_days.day) AS day,
           COALESCE(movement_days.sales, 0) AS sales,
           COALESCE(money_days.sales_amount, 0) AS sales_amount
    FROM movement_days
    FULL OUTER JOIN money_days ON money_days.day = movement_days.day
  ) days;

  WITH product_qty AS (
    SELECT p.id AS product_id, p.name AS product_name,
           SUM(ABS(ia.quantity_changed)) AS quantity_sold
    FROM public.inventory_actions ia
    JOIN public.products p ON p.id = ia.product_id AND p.business_id = ia.business_id
    WHERE (ia.action_type = 'remove' OR ia.action_type = 'sale')
      AND ia.business_id = reports_aggregate.business_id
      AND ia.timestamp >= date_from AND ia.timestamp < date_to + interval '1 second'
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
    GROUP BY p.id, p.name
  ), product_money AS (
    SELECT product_id, SUM(gross) AS revenue
    FROM (
      SELECT ia.product_id, ia.sale_total_ils AS gross
      FROM public.inventory_actions ia
      WHERE ia.business_id = reports_aggregate.business_id
        AND ia.action_type IN ('remove', 'sale')
        AND ia.sale_total_ils IS NOT NULL
        AND ia.is_reversal = false
        AND ia.reversed_at IS NULL
        AND ia.reference_type IS DISTINCT FROM 'sale_transaction'
        AND ia.timestamp >= date_from
        AND ia.timestamp < date_to + interval '1 second'
      UNION ALL
      SELECT l.product_id, l.line_revenue_gross_ils
      FROM public.sale_lines l
      JOIN public.sale_transactions t
        ON t.id = l.transaction_id AND t.business_id = l.business_id
      WHERE l.business_id = reports_aggregate.business_id
        AND t.status = 'completed'
        AND t.reversed_at IS NULL
        AND t.sold_at >= date_from
        AND t.sold_at < date_to + interval '1 second'
    ) money
    GROUP BY product_id
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'product_id', product_id,
           'product_name', product_name,
           'quantity_sold', quantity_sold,
           'revenue', revenue
         ) ORDER BY quantity_sold DESC, revenue DESC), '[]'::jsonb)
    INTO top_products_list
  FROM (
    SELECT COALESCE(product_qty.product_id, product_money.product_id) AS product_id,
           COALESCE(product_qty.product_name, p.name) AS product_name,
           COALESCE(product_qty.quantity_sold, 0) AS quantity_sold,
           COALESCE(product_money.revenue, 0) AS revenue
    FROM product_qty
    FULL OUTER JOIN product_money ON product_money.product_id = product_qty.product_id
    JOIN public.products p
      ON p.id = COALESCE(product_qty.product_id, product_money.product_id)
     AND p.business_id = reports_aggregate.business_id
    ORDER BY 3 DESC, 4 DESC
    LIMIT 20
  ) ranked;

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
    'gross_profit', gross_profit,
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

DO $owner$
DECLARE
  v_reports_owner oid;
  v_dimension_owner oid;
  v_access text;
BEGIN
  SELECT proowner INTO v_reports_owner
  FROM pg_proc WHERE oid = 'public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure;
  SELECT proowner INTO v_dimension_owner
  FROM pg_proc WHERE oid = 'public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure;
  v_access := md5(replace(pg_get_functiondef('public.can_access_business_analytics(uuid,uuid)'::regprocedure), E'\r\n', E'\n'));
  IF v_reports_owner IS DISTINCT FROM (SELECT reports_owner FROM pg_temp.report_integrity_guard)
     OR v_dimension_owner IS DISTINCT FROM (SELECT dimension_owner FROM pg_temp.report_integrity_guard) THEN
    RAISE EXCEPTION 'reporting function owner changed';
  END IF;
  IF v_access IS DISTINCT FROM (SELECT access_fingerprint FROM pg_temp.report_integrity_guard)
     OR v_access IS DISTINCT FROM '5ba1130c8313cc676d9c2dd061d4e851' THEN
    RAISE EXCEPTION 'can_access_business_analytics fingerprint mismatch raw % normalized % expected %',
      md5(pg_get_functiondef('public.can_access_business_analytics(uuid,uuid)'::regprocedure)),
      v_access,
      '5ba1130c8313cc676d9c2dd061d4e851';
  END IF;
  IF md5(replace(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure), E'\r\n', E'\n'))
       IS DISTINCT FROM '7d964a213ef5773d21a31e8540ba8dcb' THEN
    RAISE EXCEPTION 'replacement reports_aggregate fingerprint mismatch raw % normalized % expected %',
      md5(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure)),
      md5(replace(pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure), E'\r\n', E'\n')),
      '7d964a213ef5773d21a31e8540ba8dcb';
  END IF;
  IF md5(replace(pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure), E'\r\n', E'\n'))
       IS DISTINCT FROM '64e743dc997f1f4b1ad73719a239e77d' THEN
    RAISE EXCEPTION 'replacement get_top_sales_by_dimension fingerprint mismatch raw % normalized % expected %',
      md5(pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure)),
      md5(replace(pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure), E'\r\n', E'\n')),
      '64e743dc997f1f4b1ad73719a239e77d';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.reports_aggregate(uuid,timestamptz,timestamptz)', 'EXECUTE') THEN
    RAISE EXCEPTION 'reports_aggregate privileges were not restored';
  END IF;
END;
$owner$;

COMMIT;
