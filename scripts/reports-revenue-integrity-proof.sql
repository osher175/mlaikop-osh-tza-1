-- Isolated proof for the reporting revenue function. Not a production script.
DO $proof$
DECLARE
  business_a uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  business_b uuid := 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  member uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  outsider uuid := 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  payload jsonb;
  amount numeric;
  profit numeric;
  product_revenue numeric;
  day_key text;
  dashboard_revenue numeric;
BEGIN
  PERFORM set_config('TimeZone', 'Asia/Jerusalem', false);
  IF round(216.67 * 3, 2) IS DISTINCT FROM 650.01 THEN
    RAISE EXCEPTION 'rounded unit times quantity is no longer 650.01';
  END IF;
  IF position('unit_price_gross_ils' in pg_get_functiondef('public.reports_aggregate(uuid,timestamptz,timestamptz)'::regprocedure)) > 0
     OR position('unit_price_gross_ils' in pg_get_functiondef('public.get_top_sales_by_dimension(uuid,timestamptz,timestamptz,text,integer)'::regprocedure)) > 0 THEN
    RAISE EXCEPTION 'report functions reconstruct revenue from the unit price';
  END IF;

  PERFORM set_config('mlaiko.role', '', false);
  PERFORM set_config('mlaiko.uid', member::text, false);

  payload := public.reports_aggregate(business_a, '2026-12-10 09:00:00+02', '2026-12-10 12:30:00+02');
  IF (
    SELECT array_agg(key ORDER BY key) FROM jsonb_object_keys(payload) key
  ) IS DISTINCT FROM ARRAY[
    'gross_profit', 'net_profit', 'purchases_breakdown', 'suppliers_breakdown',
    'timeline_breakdown', 'top_product', 'top_products_list', 'total_added', 'total_removed', 'total_value'
  ]::text[] THEN
    RAISE EXCEPTION 'response keys changed: %', (SELECT jsonb_agg(key) FROM jsonb_object_keys(payload) key);
  END IF;
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 768 THEN
    RAISE EXCEPTION 'mixed window revenue %', amount;
  END IF;
  IF payload->'gross_profit' IS DISTINCT FROM payload->'net_profit'
     OR (payload->>'gross_profit')::numeric IS DISTINCT FROM 310.85 THEN
    RAISE EXCEPTION 'mixed window profit % / %', payload->'gross_profit', payload->'net_profit';
  END IF;
  SELECT (item->>'revenue')::numeric INTO product_revenue
  FROM jsonb_array_elements(payload->'top_products_list') item
  WHERE item->>'product_name' = 'Quick Tire';
  IF product_revenue IS DISTINCT FROM 650 THEN
    RAISE EXCEPTION '650 sale became %', product_revenue;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(payload->'top_products_list') item
    WHERE item ? 'product_id' AND item ? 'product_name' AND item ? 'quantity_sold' AND item ? 'revenue'
  ) THEN
    RAISE EXCEPTION 'top product shape changed';
  END IF;

  SELECT
    (SELECT COALESCE(SUM(ia.sale_total_ils), 0)
     FROM public.inventory_actions ia
     WHERE ia.business_id = business_a
       AND ia.action_type IN ('remove', 'sale')
       AND ia.sale_total_ils IS NOT NULL
       AND ia.is_reversal = false AND ia.reversed_at IS NULL
       AND ia.timestamp >= '2026-12-10 09:00:00+02'
       AND ia.timestamp < '2026-12-10 12:30:00+02'::timestamptz + interval '1 second')
    +
    (SELECT COALESCE(SUM(l.line_revenue_gross_ils), 0)
     FROM public.sale_lines l
     JOIN public.sale_transactions t ON t.id = l.transaction_id AND t.business_id = l.business_id
     WHERE l.business_id = business_a
       AND t.status = 'completed' AND t.reversed_at IS NULL
       AND t.sold_at >= '2026-12-10 09:00:00+02'
       AND t.sold_at < '2026-12-10 12:30:00+02'::timestamptz + interval '1 second')
  INTO dashboard_revenue;
  IF dashboard_revenue IS DISTINCT FROM amount THEN
    RAISE EXCEPTION 'dashboard revenue % disagrees with reports %', dashboard_revenue, amount;
  END IF;

  payload := public.get_top_sales_by_dimension(business_a, '2026-12-10 09:00:00+02', '2026-12-10 12:30:00+02', 'brand', 10);
  SELECT (item->>'revenue')::numeric INTO product_revenue
  FROM jsonb_array_elements(payload) item
  WHERE item->>'label' = 'Michelin';
  IF product_revenue IS DISTINCT FROM 650 THEN
    RAISE EXCEPTION 'brand revenue %', product_revenue;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(payload) item
    WHERE item ? 'key' AND item ? 'label' AND item ? 'quantity_sold' AND item ? 'revenue'
  ) THEN
    RAISE EXCEPTION 'dimension shape changed';
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 11:30:00+02', '2026-12-10 12:30:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 650 OR (payload->>'net_profit')::numeric IS DISTINCT FROM 250.85 THEN
    RAISE EXCEPTION 'quick-only window % profit %', amount, payload->'net_profit';
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 09:30:00+02', '2026-12-10 10:30:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 118 OR (payload->>'net_profit')::numeric IS DISTINCT FROM 60 THEN
    RAISE EXCEPTION 'legacy-only window % profit %', amount, payload->'net_profit';
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 14:30:00+02', '2026-12-10 15:30:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 20 OR (payload->>'gross_profit')::numeric IS DISTINCT FROM 16.95 THEN
    RAISE EXCEPTION 'explicit zero cost window % profit %', amount, payload->'gross_profit';
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 13:45:00+02', '2026-12-10 14:15:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 50 OR payload->'gross_profit' IS DISTINCT FROM 'null'::jsonb THEN
    RAISE EXCEPTION 'unknown cost was presented as % on revenue %', payload->'gross_profit', amount;
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 12:45:00+02', '2026-12-10 13:15:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 0 OR (payload->>'gross_profit')::numeric IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'reversed sale remained % profit %', amount, payload->'gross_profit';
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 15:45:00+02', '2026-12-10 16:15:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 80 THEN
    RAISE EXCEPTION 'duplicate movements counted %', amount;
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 00:00:00+02', '2026-12-10 00:59:59+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  SELECT item->>'date' INTO day_key FROM jsonb_array_elements(payload->'timeline_breakdown') item;
  IF amount IS DISTINCT FROM 10 OR day_key IS DISTINCT FROM '2026-12-10' THEN
    RAISE EXCEPTION 'Jerusalem morning boundary amount % day %', amount, day_key;
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 928 OR payload->'gross_profit' IS DISTINCT FROM 'null'::jsonb THEN
    RAISE EXCEPTION 'full business day % profit %', amount, payload->'gross_profit';
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-11 00:00:00+02', '2026-12-11 00:00:00+02');
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  SELECT item->>'date' INTO day_key FROM jsonb_array_elements(payload->'timeline_breakdown') item;
  IF amount IS DISTINCT FROM 7 OR day_key IS DISTINCT FROM '2026-12-11' THEN
    RAISE EXCEPTION 'next midnight amount % day %', amount, day_key;
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-12 00:00:00+02', '2026-12-12 23:59:59+02');
  IF (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item) IS DISTINCT FROM 40
     OR (payload->>'net_profit')::numeric IS DISTINCT FROM 33.90 THEN
    RAISE EXCEPTION 'stored zero on an atomic sale was withheld %', payload;
  END IF;

  payload := public.reports_aggregate(business_a, '2026-12-13 00:00:00+02', '2026-12-13 23:59:59+02');
  IF (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item) IS DISTINCT FROM 30
     OR payload->'gross_profit' IS DISTINCT FROM 'null'::jsonb THEN
    RAISE EXCEPTION 'older zero snapshot was treated as known %', payload->'gross_profit';
  END IF;

  payload := public.reports_aggregate(business_a, '2020-01-01 00:00:00+02', '2020-01-01 23:59:59+02');
  IF (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item) IS DISTINCT FROM 0
     OR (payload->>'gross_profit')::numeric IS DISTINCT FROM 0 THEN
    RAISE EXCEPTION 'empty window %', payload->'gross_profit';
  END IF;

  BEGIN
    PERFORM set_config('mlaiko.uid', outsider::text, false);
    PERFORM public.reports_aggregate(business_a, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02');
    RAISE EXCEPTION 'unauthorized caller was allowed';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  PERFORM set_config('mlaiko.uid', member::text, false);
  BEGIN
    PERFORM public.reports_aggregate(business_b, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02');
    RAISE EXCEPTION 'another business was visible';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    PERFORM public.get_top_sales_by_dimension(business_b, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02', 'product', 10);
    RAISE EXCEPTION 'dimension leaked another business';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  PERFORM set_config('mlaiko.role', 'service_role', false);
  PERFORM set_config('mlaiko.uid', outsider::text, false);
  payload := public.reports_aggregate(business_b, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02');
  profit := (payload->>'net_profit')::numeric;
  amount := (SELECT COALESCE(SUM((item->>'sales_amount')::numeric), 0) FROM jsonb_array_elements(payload->'timeline_breakdown') item);
  IF amount IS DISTINCT FROM 999 OR profit IS DISTINCT FROM round(999 / numeric '1.18', 2) - 100 THEN
    RAISE EXCEPTION 'service role business B % profit %', amount, profit;
  END IF;

  BEGIN
    PERFORM public.reports_aggregate(NULL, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02');
    RAISE EXCEPTION 'null business was allowed';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    PERFORM public.get_top_sales_by_dimension(NULL, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02', 'product', 10);
    RAISE EXCEPTION 'null dimension business was allowed';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  PERFORM set_config('mlaiko.uid', '', false);
  PERFORM set_config('mlaiko.role', '', false);
  BEGIN
    PERFORM public.reports_aggregate(business_a, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02');
    RAISE EXCEPTION 'unauthenticated caller was allowed';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    PERFORM public.get_top_sales_by_dimension(business_a, '2026-12-10 00:00:00+02', '2026-12-10 23:59:59+02', 'product', 10);
    RAISE EXCEPTION 'unauthenticated dimension caller was allowed';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END;
$proof$;
