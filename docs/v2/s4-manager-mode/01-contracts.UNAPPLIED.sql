-- UNAPPLIED. Do not copy into supabase/migrations and do not run on production
-- until this package is reviewed and a current recovery point exists.
--
-- S4 manager-only read contracts. Additive after S3 foundation.
-- Column revokes in 03-activate apply to authenticated regardless of UI mode,
-- so manager screens must call these SECURITY DEFINER readers.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.operational_inventory_row(p_row jsonb)
RETURNS jsonb
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'id', p_row -> 'id',
    'business_id', p_row -> 'business_id',
    'name', p_row -> 'name',
    'barcode', p_row -> 'barcode',
    'quantity', p_row -> 'quantity',
    'price', p_row -> 'price',
    'image', p_row -> 'image',
    'location', p_row -> 'location',
    'brand_id', p_row -> 'brand_id',
    'product_category_id', p_row -> 'product_category_id',
    'archived_at', p_row -> 'archived_at',
    'created_at', p_row -> 'created_at',
    'updated_at', p_row -> 'updated_at',
    'expiration_date', p_row -> 'expiration_date',
    'product_categories', p_row -> 'product_categories',
    'product_thresholds', p_row -> 'product_thresholds',
    'brands', p_row -> 'brands'
  ));
$$;

CREATE OR REPLACE FUNCTION public.manager_require_reader(p_business_id uuid)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF auth.uid() IS NULL OR p_business_id IS NULL OR NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager session required' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_product_costs(p_business_id uuid, p_ids uuid[])
RETURNS TABLE(id uuid, cost numeric)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.manager_require_reader(p_business_id);
  RETURN QUERY
  SELECT p.id, p.cost
  FROM public.products p
  WHERE p.business_id = p_business_id
    AND p.id = ANY (COALESCE(p_ids, ARRAY[]::uuid[]));
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_action_financials(p_business_id uuid, p_ids uuid[])
RETURNS TABLE(id uuid, cost_snapshot_ils numeric, purchase_unit_ils numeric, purchase_total_ils numeric)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.manager_require_reader(p_business_id);
  RETURN QUERY
  SELECT a.id, a.cost_snapshot_ils, a.purchase_unit_ils, a.purchase_total_ils
  FROM public.inventory_actions a
  WHERE a.business_id = p_business_id
    AND a.id = ANY (COALESCE(p_ids, ARRAY[]::uuid[]));
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_sale_line_costs(p_business_id uuid, p_ids uuid[])
RETURNS TABLE(id uuid, unit_cost_ils numeric, line_cost_ex_vat_ils numeric)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.manager_require_reader(p_business_id);
  RETURN QUERY
  SELECT s.id, s.unit_cost_ils, s.line_cost_ex_vat_ils
  FROM public.sale_lines s
  WHERE s.business_id = p_business_id
    AND s.id = ANY (COALESCE(p_ids, ARRAY[]::uuid[]));
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_import_item_costs(p_business_id uuid, p_ids uuid[])
RETURNS TABLE(id uuid, supplier_unit_cost numeric, expected_unit_cost_ils numeric, local_alternative_unit_cost_ils numeric)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.manager_require_reader(p_business_id);
  RETURN QUERY
  SELECT i.id, i.supplier_unit_cost, i.expected_unit_cost_ils, i.local_alternative_unit_cost_ils
  FROM public.import_order_items i
  WHERE i.business_id = p_business_id
    AND i.id = ANY (COALESCE(p_ids, ARRAY[]::uuid[]));
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_quote_prices(p_business_id uuid, p_ids uuid[])
RETURNS TABLE(id uuid, price_per_unit numeric)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.manager_require_reader(p_business_id);
  RETURN QUERY
  SELECT q.id, q.price_per_unit
  FROM public.supplier_quotes q
  JOIN public.procurement_requests r ON r.id = q.procurement_request_id
  WHERE r.business_id = p_business_id
    AND q.id = ANY (COALESCE(p_ids, ARRAY[]::uuid[]));
END;
$$;

CREATE OR REPLACE FUNCTION public.manager_latest_cycle_profit(p_business_id uuid)
RETURNS TABLE(profit numeric, total_cost numeric)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public.manager_require_reader(p_business_id);
  RETURN QUERY
  SELECT c.profit, c.total_cost
  FROM public.sales_cycles c
  WHERE c.business_id = p_business_id
  ORDER BY c.period_end DESC
  LIMIT 1;
END;
$$;

REVOKE ALL ON FUNCTION public.operational_inventory_row(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.manager_require_reader(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.manager_product_costs(uuid, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_action_financials(uuid, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_sale_line_costs(uuid, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_import_item_costs(uuid, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_quote_prices(uuid, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manager_latest_cycle_profit(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.manager_product_costs(uuid, uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_action_financials(uuid, uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_sale_line_costs(uuid, uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_import_item_costs(uuid, uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_quote_prices(uuid, uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manager_latest_cycle_profit(uuid) TO authenticated, service_role;

COMMIT;
