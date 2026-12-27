-- UNAPPLIED. Do not copy into supabase/migrations and do not run on production
-- until S4 is deployed and a current recovery point exists.
--
-- S3 Manager Mode activation. Deny-by-default for browser-authenticated access.
-- Function bodies are derived from the verified production catalog, not from
-- older local migrations.
--
-- Apply only after:
--   1. 02-foundation.UNAPPLIED.sql
--   2. The S4 frontend that uses operational reads and the manager token header

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DO $preflight$
BEGIN
  IF to_regclass('public.manager_pin_sessions') IS NULL THEN
    RAISE EXCEPTION 'manager foundation is missing';
  END IF;
  IF to_regprocedure('public.operational_inventory_products_page(uuid,text,text,integer,integer,text[])') IS NULL THEN
    RAISE EXCEPTION 'operational inventory contract is missing';
  END IF;
END;
$preflight$;


-- Live six-argument inventory search, with operational cost stripping.

CREATE OR REPLACE FUNCTION public.inventory_products_page(p_business_id uuid, p_search text, p_stock_filter text, p_limit integer, p_offset integer, p_search_terms text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_total bigint;
  v_items jsonb;
  v_term text;
  v_candidate text;
  v_terms text[] := ARRAY[]::text[];

  v_limit integer :=
    LEAST(GREATEST(COALESCE(p_limit, 50), 1), 1000);

  v_offset integer :=
    GREATEST(COALESCE(p_offset, 0), 0);

BEGIN

  -- Business authorization

  IF p_business_id IS NULL THEN
    RAISE EXCEPTION 'business_id is required';
  END IF;

  IF NOT (
    public.is_business_member(p_business_id, auth.uid())
    OR public.has_role_or_higher('admin'::user_role, auth.uid())
  ) THEN
    RAISE EXCEPTION 'access denied';
  END IF;


  -- Search term validation

  IF p_search_terms IS NULL THEN
    RAISE EXCEPTION 'search terms are required';
  END IF;

  IF COALESCE(cardinality(p_search_terms), 0) > 8 THEN
    RAISE EXCEPTION 'too many search terms';
  END IF;

  FOREACH v_candidate IN ARRAY p_search_terms LOOP

    v_candidate :=
      NULLIF(btrim(COALESCE(v_candidate, '')), '');

    IF v_candidate IS NULL THEN
      CONTINUE;
    END IF;

    IF char_length(v_candidate) > 200 THEN
      RAISE EXCEPTION 'search term is too long';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM unnest(v_terms) AS existing(term)
      WHERE lower(existing.term) = lower(v_candidate)
    ) THEN
      v_terms := array_append(v_terms, v_candidate);
    END IF;

  END LOOP;


  -- Preserve the original typed search term

  v_term := NULLIF(btrim(COALESCE(p_search, '')), '');

  IF v_term IS NOT NULL THEN

    IF char_length(v_term) > 200 THEN
      RAISE EXCEPTION 'search term is too long';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM unnest(v_terms) AS existing(term)
      WHERE lower(existing.term) = lower(v_term)
    ) THEN
      v_terms := array_append(v_terms, v_term);
    END IF;

  END IF;

  IF COALESCE(array_length(v_terms, 1), 0) > 8 THEN
    RAISE EXCEPTION 'too many search terms';
  END IF;


  -- Count matching active products

  WITH base AS (
    SELECT
      p.*,
      COALESCE(pt.low_stock_threshold, 5) AS eff_threshold
    FROM public.products p
    LEFT JOIN public.product_thresholds pt
      ON pt.product_id = p.id
      AND pt.business_id = p.business_id
    WHERE p.business_id = p_business_id
      AND p.archived_at IS NULL
  ),

  filtered AS (
    SELECT *
    FROM base b
    WHERE (
      COALESCE(array_length(v_terms, 1), 0) = 0
      OR EXISTS (
        SELECT 1
        FROM unnest(v_terms) AS term
        WHERE b.name ILIKE '%' || term || '%'
           OR b.barcode ILIKE '%' || term || '%'
           OR b.location ILIKE '%' || term || '%'
      )
    )
    AND (
      COALESCE(p_stock_filter, 'all') = 'all'
      OR (
        p_stock_filter = 'inStock'
        AND b.quantity > b.eff_threshold
      )
      OR (
        p_stock_filter = 'lowStock'
        AND b.quantity > 0
        AND b.quantity <= b.eff_threshold
      )
      OR (
        p_stock_filter = 'outOfStock'
        AND b.quantity = 0
      )
    )
  )

  SELECT COUNT(*)
  INTO v_total
  FROM filtered;


  -- Retrieve only the requested page

  WITH base AS (
    SELECT
      p.*,
      COALESCE(pt.low_stock_threshold, 5) AS eff_threshold
    FROM public.products p
    LEFT JOIN public.product_thresholds pt
      ON pt.product_id = p.id
      AND pt.business_id = p.business_id
    WHERE p.business_id = p_business_id
      AND p.archived_at IS NULL
  ),

  filtered AS (
    SELECT *
    FROM base b
    WHERE (
      COALESCE(array_length(v_terms, 1), 0) = 0
      OR EXISTS (
        SELECT 1
        FROM unnest(v_terms) AS term
        WHERE b.name ILIKE '%' || term || '%'
           OR b.barcode ILIKE '%' || term || '%'
           OR b.location ILIKE '%' || term || '%'
      )
    )
    AND (
      COALESCE(p_stock_filter, 'all') = 'all'
      OR (
        p_stock_filter = 'inStock'
        AND b.quantity > b.eff_threshold
      )
      OR (
        p_stock_filter = 'lowStock'
        AND b.quantity > 0
        AND b.quantity <= b.eff_threshold
      )
      OR (
        p_stock_filter = 'outOfStock'
        AND b.quantity = 0
      )
    )
  ),

  page AS (
    SELECT *
    FROM filtered
    ORDER BY created_at DESC NULLS LAST, id DESC
    LIMIT v_limit OFFSET v_offset
  )

  SELECT COALESCE(
    jsonb_agg(row_json ORDER BY ord),
    '[]'::jsonb
  )
  INTO v_items

  FROM (
    SELECT
      ROW_NUMBER() OVER (
        ORDER BY pg.created_at DESC NULLS LAST, pg.id DESC
      ) AS ord,

      CASE WHEN public.manager_session_is_valid(p_business_id) THEN to_jsonb(pg.*) - 'eff_threshold' ELSE public.operational_inventory_row(to_jsonb(pg.*) - 'eff_threshold') END
      || jsonb_build_object(

        'product_categories',
        CASE
          WHEN pc.id IS NULL THEN NULL
          ELSE jsonb_build_object('name', pc.name)
        END,

        'suppliers',
        CASE
          WHEN NOT public.manager_session_is_valid(p_business_id) OR s.id IS NULL THEN NULL
          ELSE jsonb_build_object('name', s.name)
        END,

        'product_thresholds',
        jsonb_build_object(
          'low_stock_threshold',
          pg.eff_threshold
        )

      ) AS row_json

    FROM page pg

    LEFT JOIN public.product_categories pc
      ON pc.id = pg.product_category_id

    LEFT JOIN public.suppliers s
      ON s.id = pg.supplier_id

  ) x;


  RETURN jsonb_build_object(
    'items', v_items,
    'total', v_total
  );

END;
$function$;

-- Live five-argument inventory search, with operational cost stripping.

CREATE OR REPLACE FUNCTION public.inventory_products_page(p_business_id uuid, p_search text DEFAULT NULL::text, p_stock_filter text DEFAULT 'all'::text, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_total bigint;
  v_items jsonb;
  v_term text;
  v_limit integer := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 1000);
  v_offset integer := GREATEST(COALESCE(p_offset, 0), 0);
BEGIN
  IF p_business_id IS NULL THEN
    RAISE EXCEPTION 'business_id is required';
  END IF;

  IF NOT (
    public.is_business_member(p_business_id, auth.uid())
    OR public.has_role_or_higher('admin'::user_role, auth.uid())
  ) THEN
    RAISE EXCEPTION 'access denied';
  END IF;

  v_term := NULLIF(btrim(COALESCE(p_search, '')), '');

  WITH base AS (
    SELECT p.*,
           COALESCE(pt.low_stock_threshold, 5) AS eff_threshold
    FROM public.products p
    LEFT JOIN public.product_thresholds pt
      ON pt.product_id = p.id AND pt.business_id = p.business_id
    WHERE p.business_id = p_business_id
      AND p.archived_at IS NULL
  ), filtered AS (
    SELECT * FROM base b
    WHERE (
      v_term IS NULL
      OR b.name ILIKE '%' || v_term || '%'
      OR b.barcode ILIKE '%' || v_term || '%'
      OR b.location ILIKE '%' || v_term || '%'
    )
    AND (
      COALESCE(p_stock_filter, 'all') = 'all'
      OR (p_stock_filter = 'inStock' AND b.quantity > b.eff_threshold)
      OR (p_stock_filter = 'lowStock' AND b.quantity > 0 AND b.quantity <= b.eff_threshold)
      OR (p_stock_filter = 'outOfStock' AND b.quantity = 0)
    )
  )
  SELECT COUNT(*) INTO v_total FROM filtered;

  WITH base AS (
    SELECT p.*,
           COALESCE(pt.low_stock_threshold, 5) AS eff_threshold
    FROM public.products p
    LEFT JOIN public.product_thresholds pt
      ON pt.product_id = p.id AND pt.business_id = p.business_id
    WHERE p.business_id = p_business_id
      AND p.archived_at IS NULL
  ), filtered AS (
    SELECT * FROM base b
    WHERE (
      v_term IS NULL
      OR b.name ILIKE '%' || v_term || '%'
      OR b.barcode ILIKE '%' || v_term || '%'
      OR b.location ILIKE '%' || v_term || '%'
    )
    AND (
      COALESCE(p_stock_filter, 'all') = 'all'
      OR (p_stock_filter = 'inStock' AND b.quantity > b.eff_threshold)
      OR (p_stock_filter = 'lowStock' AND b.quantity > 0 AND b.quantity <= b.eff_threshold)
      OR (p_stock_filter = 'outOfStock' AND b.quantity = 0)
    )
  ), page AS (
    SELECT * FROM filtered
    ORDER BY created_at DESC NULLS LAST, id DESC
    LIMIT v_limit OFFSET v_offset
  )
  SELECT COALESCE(jsonb_agg(row_json ORDER BY ord), '[]'::jsonb)
  INTO v_items
  FROM (
    SELECT ROW_NUMBER() OVER () AS ord,
      CASE WHEN public.manager_session_is_valid(p_business_id) THEN to_jsonb(pg.*) - 'eff_threshold' ELSE public.operational_inventory_row(to_jsonb(pg.*) - 'eff_threshold') END
      || jsonb_build_object(
           'product_categories',
           CASE WHEN pc.id IS NULL THEN NULL ELSE jsonb_build_object('name', pc.name) END,
           'suppliers',
           CASE WHEN NOT public.manager_session_is_valid(p_business_id) OR s.id IS NULL THEN NULL ELSE jsonb_build_object('name', s.name) END,
           'product_thresholds',
           jsonb_build_object('low_stock_threshold', pg.eff_threshold)
         ) AS row_json
    FROM page pg
    LEFT JOIN public.product_categories pc ON pc.id = pg.product_category_id
    LEFT JOIN public.suppliers s ON s.id = pg.supplier_id
  ) x;

  RETURN jsonb_build_object('items', v_items, 'total', v_total);
END;
$function$;

-- Live search_products, cost returned only to a valid manager session.

CREATE OR REPLACE FUNCTION public.search_products(search_term text DEFAULT NULL::text, business_uuid uuid DEFAULT NULL::uuid, limit_count integer DEFAULT 50)
 RETURNS TABLE(id uuid, name text, barcode text, quantity integer, price numeric, cost numeric, location text, expiration_date date, category_name text, supplier_name text, search_rank real)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT public.can_access_business_analytics(business_uuid, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    p.id, p.name, p.barcode, p.quantity, p.price, CASE WHEN public.manager_session_is_valid(business_uuid) THEN p.cost ELSE NULL END, p.location, p.expiration_date,
    pc.name as category_name, s.name as supplier_name, 1.0::real as search_rank
  FROM public.products p
  LEFT JOIN public.product_categories pc ON p.product_category_id = pc.id
  LEFT JOIN public.suppliers s ON p.supplier_id = s.id
  WHERE (business_uuid IS NULL OR p.business_id = business_uuid)
    AND p.archived_at IS NULL
    AND (
      search_term IS NULL
      OR p.name ILIKE '%' || search_term || '%'
      OR p.barcode ILIKE '%' || search_term || '%'
    )
  ORDER BY p.name
  LIMIT limit_count;
END;
$function$;

-- Live complete_quick_sale. Operational mode charges the catalog price.

CREATE OR REPLACE FUNCTION public.complete_quick_sale(p_business_id uuid, p_idempotency_key uuid, p_salesperson_employee_id uuid, p_notes text, p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_txn uuid;
  v_active boolean;
  v_rec record;
  v_item jsonb;
  v_index integer := 0;
  v_product uuid;
  v_qty integer;
  v_price numeric;
  v_line_total numeric;
  v_list numeric;
  v_client_list jsonb;
  v_discount numeric;
  v_discount_percent numeric;
  v_axle text;
  v_stock integer;
  v_cost numeric;
  v_action uuid;
  v_needed integer;
  v_line_gross numeric(16, 2);
  v_line_net numeric(16, 2);
  v_line_vat numeric(16, 2);
  v_line_cost numeric(16, 2);
  v_units integer := 0;
  v_gross numeric(16, 2) := 0;
  v_known_cost numeric(16, 2) := 0;
  v_known_lines integer := 0;
  v_net numeric(16, 2);
  v_vat_amount numeric(16, 2);
  v_prepared jsonb := '[]'::jsonb;
  v_vat numeric(6, 4) := 0.1800;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_idempotency_key IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'invalid quick sale';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF jsonb_array_length(p_lines) < 1 OR jsonb_array_length(p_lines) > 50 THEN
    RAISE EXCEPTION 'a sale needs between 1 and 50 lines';
  END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 500 THEN
    RAISE EXCEPTION 'notes are too long';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':' || p_idempotency_key::text, 0));

  SELECT id INTO v_existing
  FROM public.sale_transactions
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object('transaction_id', v_existing, 'replayed', true);
  END IF;

  IF p_salesperson_employee_id IS NULL THEN
    RAISE EXCEPTION 'salesperson is required' USING ERRCODE = '23502';
  END IF;
  SELECT e.is_active INTO v_active
  FROM public.employees e
  WHERE e.id = p_salesperson_employee_id AND e.business_id = p_business_id;
  IF v_active IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'salesperson must be an active employee of this business' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id
  FROM public.products p
  WHERE p.business_id = p_business_id
    AND p.id IN (SELECT DISTINCT (line->>'product_id')::uuid FROM jsonb_array_elements(p_lines) line)
  ORDER BY p.id
  FOR UPDATE;

  FOR v_product, v_needed IN
    SELECT (line->>'product_id')::uuid, SUM((line->>'quantity')::integer)::integer
    FROM jsonb_array_elements(p_lines) line
    GROUP BY 1
  LOOP
    IF v_product IS NULL OR v_needed IS NULL OR v_needed < 1 OR v_needed > 100000 THEN
      RAISE EXCEPTION 'invalid quantity';
    END IF;
    SELECT quantity INTO v_stock
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id;
    IF v_stock IS NULL THEN
      RAISE EXCEPTION 'product is not in this business';
    END IF;
    IF v_stock < v_needed THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;
  END LOOP;

  FOR v_rec IN
    SELECT line.value AS item, line.ordinality::integer AS line_position
    FROM jsonb_array_elements(p_lines) WITH ORDINALITY AS line(value, ordinality)
  LOOP
    v_index := v_rec.line_position;
    v_item := v_rec.item;
    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_axle := COALESCE(v_item->>'axle', 'single');
    IF v_product IS NULL
       OR v_qty IS NULL OR v_qty < 1 OR v_qty > 10000
       OR v_axle NOT IN ('single', 'front', 'rear') THEN
      RAISE EXCEPTION 'invalid sale line';
    END IF;
    BEGIN
      v_line_total := NULLIF(v_item->>'line_total_gross', '')::numeric;
    EXCEPTION
      WHEN invalid_text_representation OR numeric_value_out_of_range THEN
        RAISE EXCEPTION 'invalid sale line total';
    END;
    IF v_line_total IS NOT NULL THEN
      IF v_line_total <> v_line_total
         OR v_line_total < 0
         OR v_line_total <> round(v_line_total, 2)
         OR v_line_total > round(9999999.99 * v_qty, 2) THEN
        RAISE EXCEPTION 'invalid sale line total';
      END IF;
      v_line_gross := v_line_total;
      v_price := round(v_line_total / v_qty, 2);
      IF v_price <> v_price OR v_price < 0 OR v_price > 9999999.99 THEN
        RAISE EXCEPTION 'invalid sale line total';
      END IF;
    ELSE
      BEGIN
        v_price := NULLIF(v_item->>'unit_price_gross', '')::numeric;
      EXCEPTION
        WHEN invalid_text_representation OR numeric_value_out_of_range THEN
          RAISE EXCEPTION 'invalid sale line';
      END;
      IF v_price IS NULL AND NOT public.manager_session_is_valid(p_business_id) THEN
        v_line_gross := 0;
      ELSIF v_price IS NULL OR v_price <> v_price OR v_price < 0 OR v_price > 9999999.99
         OR v_price <> round(v_price, 2) THEN
        RAISE EXCEPTION 'invalid sale line';
      ELSE
        v_line_gross := round(v_price * v_qty, 2);
      END IF;
    END IF;

    SELECT cost, price INTO v_cost, v_list
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id;
    IF v_cost IS NOT NULL AND v_cost < 0 THEN
      RAISE EXCEPTION 'product cost is invalid';
    END IF;
    IF v_list IS NULL OR v_list <= 0 THEN
      RAISE EXCEPTION 'catalog price required' USING ERRCODE = '23514';
    END IF;
    IF NOT public.manager_session_is_valid(p_business_id) THEN
      IF v_item ? 'line_total_gross'
         AND NULLIF(v_item->>'line_total_gross', '') IS NOT NULL
         AND (v_item->>'line_total_gross')::numeric IS DISTINCT FROM round(v_list * v_qty, 2) THEN
        RAISE EXCEPTION 'price override rejected' USING ERRCODE = '42501';
      END IF;
      IF v_item ? 'unit_price_gross'
         AND NULLIF(v_item->>'unit_price_gross', '') IS NOT NULL
         AND (v_item->>'unit_price_gross')::numeric IS DISTINCT FROM v_list THEN
        RAISE EXCEPTION 'price override rejected' USING ERRCODE = '42501';
      END IF;
      v_price := v_list;
      v_line_gross := round(v_list * v_qty, 2);
    END IF;

    v_client_list := v_item->'list_unit_gross';
    IF v_item ? 'list_unit_gross' THEN
      IF v_client_list = 'null'::jsonb THEN
        IF v_list IS NOT NULL THEN
          RAISE EXCEPTION 'list price does not match the catalog' USING ERRCODE = '23514';
        END IF;
      ELSIF v_list IS NULL OR (v_client_list #>> '{}')::numeric IS DISTINCT FROM v_list THEN
        RAISE EXCEPTION 'list price does not match the catalog' USING ERRCODE = '23514';
      END IF;
    END IF;

    v_line_net := round(v_line_gross / (1 + v_vat), 2);
    v_line_vat := v_line_gross - v_line_net;
    v_line_cost := CASE WHEN v_cost IS NULL THEN NULL ELSE round(v_cost * v_qty, 2) END;
    IF v_list IS NULL THEN
      v_discount := NULL;
      v_discount_percent := NULL;
    ELSE
      v_discount := round(v_list * v_qty, 2) - v_line_gross;
      IF v_discount > 0 THEN
        v_discount_percent := round((v_discount / round(v_list * v_qty, 2)) * 100, 4);
      ELSE
        v_discount := 0;
        v_discount_percent := 0;
      END IF;
    END IF;
    v_units := v_units + v_qty;
    v_gross := v_gross + v_line_gross;
    IF v_cost IS NULL THEN
      NULL;
    ELSE
      v_known_lines := v_known_lines + 1;
      v_known_cost := v_known_cost + v_line_cost;
    END IF;

    v_prepared := v_prepared || jsonb_build_array(jsonb_build_object(
      'position', v_index,
      'product_id', v_product,
      'quantity', v_qty,
      'unit_price_gross', v_price,
      'list_unit', v_list,
      'discount_ils', v_discount,
      'discount_percent', v_discount_percent,
      'axle', v_axle,
      'unit_cost', v_cost,
      'line_gross', v_line_gross,
      'line_net', v_line_net,
      'line_vat', v_line_vat,
      'line_cost', v_line_cost
    ));
  END LOOP;

  IF v_index <> jsonb_array_length(p_lines) THEN
    RAISE EXCEPTION 'invalid quick sale';
  END IF;

  v_net := round(v_gross / (1 + v_vat), 2);
  v_vat_amount := v_gross - v_net;

  INSERT INTO public.sale_transactions (
    business_id, idempotency_key, salesperson_employee_id, notes, vat_rate, created_by,
    line_count, units_total, revenue_gross_ils, revenue_net_ils, vat_amount_ils,
    known_cost_ex_vat_ils, cost_known_lines
  ) VALUES (
    p_business_id, p_idempotency_key, p_salesperson_employee_id,
    NULLIF(btrim(p_notes), ''), v_vat, v_uid,
    v_index, v_units, v_gross, v_net, v_vat_amount,
    CASE WHEN v_known_lines = 0 THEN NULL ELSE v_known_cost END,
    v_known_lines
  )
  ON CONFLICT (business_id, idempotency_key) DO NOTHING
  RETURNING id INTO v_txn;

  IF v_txn IS NULL THEN
    SELECT id INTO v_existing
    FROM public.sale_transactions
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
    RETURN jsonb_build_object('transaction_id', v_existing, 'replayed', true);
  END IF;

  FOR v_rec IN
    SELECT value AS item FROM jsonb_array_elements(v_prepared)
  LOOP
    v_item := v_rec.item;
    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_price := (v_item->>'unit_price_gross')::numeric;
    v_list := (v_item->>'list_unit')::numeric;
    v_discount := (v_item->>'discount_ils')::numeric;
    v_discount_percent := (v_item->>'discount_percent')::numeric;
    v_cost := (v_item->>'unit_cost')::numeric;
    v_index := (v_item->>'position')::integer;
    v_axle := v_item->>'axle';
    v_line_gross := (v_item->>'line_gross')::numeric;
    v_line_net := (v_item->>'line_net')::numeric;
    v_line_vat := (v_item->>'line_vat')::numeric;
    v_line_cost := (v_item->>'line_cost')::numeric;

    SELECT quantity INTO v_stock
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id
    FOR UPDATE;
    IF v_stock IS NULL OR v_stock < v_qty THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;

    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      cost_snapshot_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent,
      notes, timestamp, reference_type, reference_id, source, is_reversal,
      quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_product, 'sale', -v_qty, 'ILS',
      v_cost, v_price, v_list, v_discount, v_discount_percent,
      'quick sale', now(), 'sale_transaction', v_txn, 'sale_transaction', false,
      v_stock, v_stock - v_qty,
      jsonb_build_object('stock_before', v_stock, 'stock_after', v_stock - v_qty)
    )
    RETURNING id INTO v_action;

    UPDATE public.products
    SET quantity = v_stock - v_qty, updated_at = now()
    WHERE id = v_product AND business_id = p_business_id;

    INSERT INTO public.sale_lines (
      business_id, transaction_id, product_id, position, quantity,
      unit_price_gross_ils, list_unit_gross_ils, discount_ils, discount_percent,
      vat_rate, unit_cost_ils,
      line_revenue_gross_ils, line_revenue_net_ils, line_vat_ils, line_cost_ex_vat_ils,
      inventory_action_id, axle
    ) VALUES (
      p_business_id, v_txn, v_product, v_index, v_qty,
      v_price, v_list, v_discount, v_discount_percent,
      v_vat, v_cost,
      v_line_gross, v_line_net, v_line_vat, v_line_cost,
      v_action, v_axle
    );
  END LOOP;

  RETURN jsonb_build_object('transaction_id', v_txn, 'replayed', false);
END;
$function$;

-- Live record_legacy_sale. Operational mode charges the catalog price.

CREATE OR REPLACE FUNCTION public.record_legacy_sale(p_business_id uuid, p_product_id uuid, p_quantity integer, p_sale_total_ils numeric, p_idempotency_key uuid, p_notes text DEFAULT NULL::text, p_salesperson_employee_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_quantity integer;
  v_price numeric;
  v_cost numeric;
  v_list_total numeric;
  v_discount numeric;
  v_discount_percent numeric;
  v_active boolean;
  v_action_id uuid;
  v_sale_total numeric;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid legacy sale';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'invalid quantity';
  END IF;
  IF p_sale_total_ils IS NOT NULL AND p_sale_total_ils <= 0 THEN
    RAISE EXCEPTION 'invalid sale total';
  END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN
    RAISE EXCEPTION 'notes are too long';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  -- Same key is the same sale. A changed quantity or product needs a new key.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_business_id::text || ':legacy-sale:' || p_idempotency_key::text, 0)
  );

  SELECT id INTO v_existing
  FROM public.inventory_actions
  WHERE business_id = p_business_id
    AND reference_type = 'legacy_sale_request'
    AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT quantity INTO v_quantity
    FROM public.products
    WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object(
      'action_id', v_existing,
      'replayed', true,
      'product_id', p_product_id,
      'new_quantity', v_quantity
    );
  END IF;

  -- An id is checked whenever the client sends one. Null stays allowed until
  -- migration B. The signed-in user is never stored as the salesperson.
  IF p_salesperson_employee_id IS NOT NULL THEN
    SELECT e.is_active INTO v_active
    FROM public.employees e
    WHERE e.id = p_salesperson_employee_id
      AND e.business_id = p_business_id;
    IF v_active IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'salesperson must be an active employee of this business'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- A missing catalog price stays null. It is not stored as 0 and it does
  -- not create a discount. Cost is not coerced: null stays unknown, and 0
  -- stays a real zero.
  SELECT quantity, price, cost
  INTO v_quantity, v_price, v_cost
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found';
  END IF;
  IF COALESCE(v_quantity, 0) < p_quantity THEN
    RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
  END IF;

  v_sale_total := p_sale_total_ils;
  IF NOT public.manager_session_is_valid(p_business_id) THEN
    IF v_price IS NULL OR v_price <= 0 THEN
      RAISE EXCEPTION 'catalog price required' USING ERRCODE = '23514';
    END IF;
    IF p_sale_total_ils IS NOT NULL
       AND p_sale_total_ils IS DISTINCT FROM round(v_price * p_quantity, 2) THEN
      RAISE EXCEPTION 'price override rejected' USING ERRCODE = '42501';
    END IF;
    v_sale_total := round(v_price * p_quantity, 2);
  END IF;
  IF v_sale_total IS NULL OR v_sale_total <= 0 THEN
    RAISE EXCEPTION 'invalid sale total';
  END IF;

  IF v_price IS NULL THEN
    v_list_total := NULL;
    v_discount := NULL;
    v_discount_percent := NULL;
  ELSE
    v_list_total := v_price * p_quantity;
    v_discount := v_list_total - v_sale_total;
    IF v_discount > 0 AND v_list_total > 0 THEN
      v_discount_percent := (v_discount / v_list_total) * 100;
    ELSE
      v_discount := 0;
      v_discount_percent := 0;
    END IF;
  END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      sale_total_ils, sale_unit_ils, list_unit_ils, cost_snapshot_ils,
      discount_ils, discount_percent, notes, timestamp,
      salesperson_employee_id, source, reference_type, reference_id, is_reversal,
      quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, p_product_id, 'sale', -p_quantity, 'ILS',
      v_sale_total, v_sale_total / p_quantity, v_price, v_cost,
      v_discount, v_discount_percent,
      COALESCE(NULLIF(btrim(p_notes), ''), 'מכירה של ' || p_quantity::text || ' יחידות'),
      now(),
      p_salesperson_employee_id, 'legacy_sale', 'legacy_sale_request', p_idempotency_key, false,
      v_quantity, v_quantity - p_quantity,
      jsonb_build_object('stock_before', v_quantity, 'stock_after', v_quantity - p_quantity)
    )
    RETURNING id INTO v_action_id;

    UPDATE public.products
    SET quantity = COALESCE(quantity, 0) - p_quantity,
        updated_at = now()
    WHERE id = p_product_id
      AND business_id = p_business_id
      AND COALESCE(quantity, 0) >= p_quantity;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing
    FROM public.inventory_actions
    WHERE business_id = p_business_id
      AND reference_type = 'legacy_sale_request'
      AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN
      RAISE;
    END IF;
    SELECT quantity INTO v_quantity
    FROM public.products
    WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object(
      'action_id', v_existing,
      'replayed', true,
      'product_id', p_product_id,
      'new_quantity', v_quantity
    );
  END;

  RETURN jsonb_build_object(
    'action_id', v_action_id,
    'replayed', false,
    'product_id', p_product_id,
    'new_quantity', COALESCE(v_quantity, 0) - p_quantity
  );
END;
$function$;

-- Live execute_inventory_transaction. Browser callers need manager elevation.

CREATE OR REPLACE FUNCTION public.execute_inventory_transaction(p_business_id uuid, p_user_id uuid, p_product_id uuid, p_action_type text, p_quantity_changed integer, p_sale_total_ils numeric DEFAULT NULL::numeric, p_sale_unit_ils numeric DEFAULT NULL::numeric, p_list_unit_ils numeric DEFAULT NULL::numeric, p_discount_ils numeric DEFAULT NULL::numeric, p_discount_percent numeric DEFAULT NULL::numeric, p_cost_snapshot_ils numeric DEFAULT NULL::numeric, p_purchase_unit_ils numeric DEFAULT NULL::numeric, p_purchase_total_ils numeric DEFAULT NULL::numeric, p_supplier_id uuid DEFAULT NULL::uuid, p_notes text DEFAULT NULL::text, p_source text DEFAULT NULL::text, p_reference_type text DEFAULT NULL::text, p_reference_id uuid DEFAULT NULL::uuid, p_reference_meta jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller UUID := auth.uid();
  v_actor UUID;
  v_current_quantity INTEGER;
  v_current_cost NUMERIC;
  v_stored_cost NUMERIC;
  v_new_quantity INTEGER;
  v_new_cost NUMERIC;
  v_action_id UUID;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_caller IS NULL THEN
    IF current_setting('role', true) = 'service_role'
       OR current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
      v_actor := p_user_id;
    ELSE
      RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_actor := v_caller;
  END IF;

  IF v_actor IS NULL OR p_business_id IS NULL THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF v_caller IS NOT NULL
     AND NOT public.is_active_business_actor(p_business_id, v_caller) THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF p_action_type NOT IN ('add', 'remove', 'adjust') THEN
    RAISE EXCEPTION 'Invalid action_type: %. Must be "add", "remove" or "adjust"', p_action_type;
  END IF;

  IF p_action_type = 'remove' THEN
    IF p_sale_total_ils IS NULL OR p_cost_snapshot_ils IS NULL THEN
      RAISE EXCEPTION 'Sale (remove) requires sale_total_ils and cost_snapshot_ils';
    END IF;
  ELSIF p_action_type = 'add' THEN
    IF p_purchase_unit_ils IS NULL THEN
      RAISE EXCEPTION 'Purchase (add) requires purchase_unit_ils';
    END IF;
  END IF;

  SELECT quantity, cost
  INTO v_current_quantity, v_stored_cost
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found: %', p_product_id;
  END IF;

  v_new_quantity := v_current_quantity + p_quantity_changed;

  IF v_new_quantity < 0 THEN
    RAISE EXCEPTION 'Insufficient stock. Current: %, Requested change: %', v_current_quantity, p_quantity_changed;
  END IF;

  -- A purchase keeps the production weighted average. NULL is used as zero only
  -- inside that existing addition formula. A sale or adjustment does not write
  -- a cost, so an unknown cost stays NULL and a real zero stays zero.
  IF p_action_type = 'add' AND p_quantity_changed > 0 THEN
    v_current_cost := COALESCE(v_stored_cost, 0);
    IF v_new_quantity > 0 THEN
      v_new_cost := ((v_current_quantity * v_current_cost) + (p_quantity_changed * p_purchase_unit_ils)) / v_new_quantity;
    ELSE
      v_new_cost := p_purchase_unit_ils;
    END IF;
  ELSE
    v_current_cost := v_stored_cost;
    v_new_cost := v_stored_cost;
  END IF;

  INSERT INTO public.inventory_actions (
    id, business_id, user_id, product_id, action_type, quantity_changed, currency,
    sale_total_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent, cost_snapshot_ils,
    purchase_unit_ils, purchase_total_ils, supplier_id, notes, timestamp,
    source, reference_type, reference_id, reference_meta,
    quantity_before, quantity_after
  ) VALUES (
    gen_random_uuid(), p_business_id, v_actor, p_product_id, p_action_type, p_quantity_changed, 'ILS',
    CASE WHEN p_action_type = 'remove' THEN p_sale_total_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_sale_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_list_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_discount_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_discount_percent ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_cost_snapshot_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_purchase_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_purchase_total_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_supplier_id ELSE NULL END,
    p_notes, now(),
    p_source, p_reference_type, p_reference_id, p_reference_meta,
    v_current_quantity, v_new_quantity
  )
  RETURNING id INTO v_action_id;

  PERFORM set_config('mlaiko.cost_source', CASE WHEN p_action_type = 'add' AND p_quantity_changed > 0 THEN 'inventory_purchase' ELSE '' END, true);
  PERFORM set_config('mlaiko.cost_reference_type', COALESCE(p_reference_type, ''), true);
  PERFORM set_config('mlaiko.cost_reference_id', COALESCE(p_reference_id::text, ''), true);

  IF p_action_type = 'add' AND p_quantity_changed > 0 THEN
    UPDATE public.products
    SET quantity = v_new_quantity,
        cost = v_new_cost,
        updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id;
  ELSE
    UPDATE public.products
    SET quantity = v_new_quantity,
        updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id;
  END IF;

  PERFORM set_config('mlaiko.cost_source', '', true);
  PERFORM set_config('mlaiko.cost_reference_type', '', true);
  PERFORM set_config('mlaiko.cost_reference_id', '', true);

  RETURN jsonb_build_object(
    'success', true,
    'action_id', v_action_id,
    'product_id', p_product_id,
    'action_type', p_action_type,
    'old_quantity', v_current_quantity,
    'new_quantity', v_new_quantity,
    'old_cost', CASE WHEN public.manager_session_is_valid(p_business_id) OR auth.role() = 'service_role' THEN v_stored_cost ELSE NULL END,
    'new_cost', CASE WHEN public.manager_session_is_valid(p_business_id) OR auth.role() = 'service_role' THEN v_new_cost ELSE NULL END,
    'quantity_changed', p_quantity_changed
  );
END;
$function$;

-- Live financial report RPCs. Authenticated callers need manager elevation.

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
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(reports_aggregate.business_id);
  END IF;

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

CREATE OR REPLACE FUNCTION public.yoy_financials(p_business_id uuid, p_years integer DEFAULT 3)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tz            constant text := 'Asia/Jerusalem';
  v_vat           constant numeric := 1.18;
  v_min_year      constant integer := 2020;
  v_current_year  integer;
  v_first_year    integer;
  v_range_start   timestamptz;
  v_range_end     timestamptz;
  v_years         jsonb;
  v_monthly       jsonb;
  v_comparisons   jsonb;
  v_cur_rev       numeric;
  v_cur_prof      numeric;
  v_cur_disc      numeric;
  v_prev_rev      numeric;
  v_prev_prof     numeric;
  v_prev_disc     numeric;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

  IF NOT public.can_access_business_analytics(p_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;

  p_years := GREATEST(COALESCE(p_years, 3), 1);
  v_current_year := extract(year from (now() AT TIME ZONE v_tz))::int;
  v_first_year   := GREATEST(v_current_year - (p_years - 1), v_min_year);
  v_range_start := (make_timestamp(v_first_year, 1, 1, 0, 0, 0) AT TIME ZONE v_tz);
  v_range_end   := ((make_timestamp(v_current_year, 12, 31, 23, 59, 59) + interval '0.999 second') AT TIME ZONE v_tz);

  WITH scope AS (
    SELECT
      extract(year  from (ia.timestamp AT TIME ZONE v_tz))::int      AS y,
      extract(month from (ia.timestamp AT TIME ZONE v_tz))::int - 1  AS m,
      (ia.action_type IN ('remove','sale') AND ia.sale_total_ils IS NOT NULL) AS is_sale,
      (ia.action_type IN ('add','purchase') AND ia.purchase_total_ils IS NOT NULL) AS is_purchase,
      COALESCE(ia.sale_total_ils, 0) AS sale_total,
      COALESCE(ia.purchase_total_ils, 0) AS purchase_total,
      COALESCE(ia.discount_ils, 0) AS discount,
      public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type) AS cost_known,
      CASE WHEN public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
           THEN ia.cost_snapshot_ils * ABS(ia.quantity_changed) ELSE NULL END AS cogs,
      CASE WHEN public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
           THEN ia.sale_total_ils / v_vat ELSE NULL END AS known_net
    FROM public.inventory_actions ia
    WHERE ia.business_id = p_business_id
      AND ia.timestamp >= v_range_start AND ia.timestamp <= v_range_end
      AND ia.is_reversal = false AND ia.reversed_at IS NULL
      AND (
        (ia.action_type IN ('remove','sale') AND ia.sale_total_ils IS NOT NULL)
        OR (ia.action_type IN ('add','purchase') AND ia.purchase_total_ils IS NOT NULL)
      )
    UNION ALL
    SELECT
      extract(year  from (t.sold_at AT TIME ZONE v_tz))::int,
      extract(month from (t.sold_at AT TIME ZONE v_tz))::int - 1,
      true, false,
      l.line_revenue_gross_ils, 0::numeric, 0::numeric,
      l.unit_cost_ils IS NOT NULL,
      CASE WHEN l.unit_cost_ils IS NOT NULL THEN l.line_cost_ex_vat_ils ELSE NULL END,
      CASE WHEN l.unit_cost_ils IS NOT NULL THEN l.line_revenue_net_ils ELSE NULL END
    FROM public.sale_lines l
    JOIN public.sale_transactions t
      ON t.id = l.transaction_id AND t.business_id = l.business_id
    WHERE to_regclass('public.sale_lines') IS NOT NULL
      AND t.business_id = p_business_id
      AND t.status = 'completed'
      AND t.sold_at >= v_range_start AND t.sold_at <= v_range_end
  ),
  cells AS (
    SELECT
      g.y, g.m,
      COALESCE(SUM(s.sale_total) FILTER (WHERE s.is_sale), 0) AS revenue,
      COALESCE(SUM(s.purchase_total) FILTER (WHERE s.is_purchase), 0) AS purchases,
      COALESCE(SUM(s.discount) FILTER (WHERE s.is_sale), 0) AS discounts,
      COALESCE(SUM(s.known_net) FILTER (WHERE s.is_sale AND s.cost_known), 0)
        - COALESCE(SUM(s.cogs) FILTER (WHERE s.is_sale AND s.cost_known), 0) AS profit,
      COUNT(s.y) FILTER (WHERE s.is_sale) AS txn
    FROM (
      SELECT y, m
      FROM generate_series(v_first_year, v_current_year) AS y,
           generate_series(0, 11) AS m
    ) g
    LEFT JOIN scope s ON s.y = g.y AND s.m = g.m
    GROUP BY g.y, g.m
  ),
  per_year AS (
    SELECT c.y, SUM(c.revenue) AS revenue, SUM(c.purchases) AS purchases,
           SUM(c.discounts) AS discounts, SUM(c.profit) AS profit, SUM(c.txn) AS txn
    FROM cells c GROUP BY c.y
  )
  SELECT
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'year', p.y,
        'totalRevenue', ROUND(p.revenue, 2),
        'totalRevenueNet', ROUND(p.revenue / v_vat, 2),
        'totalPurchases', ROUND(p.purchases, 2),
        'grossProfit', ROUND(p.profit, 2),
        'netProfit', ROUND(p.profit, 2),
        'totalDiscounts', ROUND(p.discounts, 2),
        'transactionCount', p.txn
      ) ORDER BY p.y) FROM per_year p
    ), '[]'::jsonb),
    COALESCE((
      SELECT jsonb_object_agg(t.y::text, t.months) FROM (
        SELECT c.y, jsonb_agg(jsonb_build_object(
          'monthIndex', c.m,
          'revenue', ROUND(c.revenue, 2),
          'revenueNet', ROUND(c.revenue / v_vat, 2),
          'purchases', ROUND(c.purchases, 2),
          'grossProfit', ROUND(c.profit, 2),
          'netProfit', ROUND(c.profit, 2),
          'discounts', ROUND(c.discounts, 2),
          'transactionCount', c.txn
        ) ORDER BY c.m) AS months
        FROM cells c GROUP BY c.y
      ) t
    ), '{}'::jsonb)
  INTO v_years, v_monthly;

  SELECT (e->>'totalRevenue')::numeric, (e->>'netProfit')::numeric, (e->>'totalDiscounts')::numeric
    INTO v_cur_rev, v_cur_prof, v_cur_disc
  FROM jsonb_array_elements(v_years) e
  WHERE (e->>'year')::int = v_current_year;

  SELECT (e->>'totalRevenue')::numeric, (e->>'netProfit')::numeric, (e->>'totalDiscounts')::numeric
    INTO v_prev_rev, v_prev_prof, v_prev_disc
  FROM jsonb_array_elements(v_years) e
  WHERE (e->>'year')::int = v_current_year - 1;

  IF v_cur_rev IS NOT NULL AND v_prev_rev IS NOT NULL AND v_prev_rev > 0 THEN
    v_comparisons := jsonb_build_object(
      'currentYear', v_current_year,
      'previousYear', v_current_year - 1,
      'revenueChange', ROUND(v_cur_rev - v_prev_rev, 2),
      'revenueChangePercent', ROUND(((v_cur_rev - v_prev_rev) / v_prev_rev) * 100, 2),
      'profitChange', ROUND(v_cur_prof - v_prev_prof, 2),
      'profitChangePercent', CASE WHEN v_prev_prof <> 0
        THEN ROUND(((v_cur_prof - v_prev_prof) / ABS(v_prev_prof)) * 100, 2) ELSE 0 END,
      'discountChange', ROUND(v_cur_disc - v_prev_disc, 2),
      'discountChangePercent', CASE WHEN v_prev_disc <> 0
        THEN ROUND(((v_cur_disc - v_prev_disc) / v_prev_disc) * 100, 2) ELSE 0 END
    );
  ELSE
    v_comparisons := 'null'::jsonb;
  END IF;

  RETURN jsonb_build_object('years', v_years, 'monthlyByYear', v_monthly, 'comparisons', v_comparisons);
END;
$function$;

CREATE OR REPLACE FUNCTION public.insights_aggregate(p_business_id uuid, p_lookback_sales_days integer DEFAULT 30, p_lookback_purchases_days integer DEFAULT 90, p_stockout_days_cover numeric DEFAULT 7, p_dead_stock_days integer DEFAULT 60, p_high_discount_percent numeric DEFAULT 25, p_cost_increase_percent numeric DEFAULT 10, p_low_margin_percent numeric DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tz          text := 'Asia/Jerusalem';
  v_vat         numeric := 1.18;
  v_now         timestamptz := now();
  v_year        integer;
  v_year_start  timestamptz;
  v_sales_from  timestamptz;
  v_pur_from    timestamptz;
  v_pur30_from  timestamptz;
  v_result      jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

  IF NOT public.can_access_business_analytics(p_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for business %', p_business_id
      USING ERRCODE = '42501';
  END IF;

  v_year       := extract(year from (v_now AT TIME ZONE v_tz))::int;
  v_year_start := make_timestamp(v_year, 1, 1, 0, 0, 0) AT TIME ZONE v_tz;
  v_sales_from := v_now - make_interval(days => p_lookback_sales_days);
  v_pur_from   := v_now - make_interval(days => p_lookback_purchases_days);
  v_pur30_from := v_now - make_interval(days => p_lookback_sales_days);

  WITH live AS (
    SELECT ia.*
    FROM public.inventory_actions ia
    WHERE ia.business_id = p_business_id
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
  ),
  -- ---- year-to-date sales (financial insights) ----
  ytd_sales AS (
    SELECT l.product_id,
           l.sale_total_ils,
           l.discount_ils,
           l.discount_percent,
           l.cost_snapshot_ils,
           l.reference_type,
           l.quantity_changed,
           extract(month from (l."timestamp" AT TIME ZONE v_tz))::int - 1 AS m
    FROM live l
    WHERE l.action_type IN ('remove', 'sale')
      AND l.sale_total_ils IS NOT NULL
      AND l."timestamp" >= v_year_start
  ),
  -- ---- INSIGHT A: low margin ----
  prof AS (
    SELECT s.product_id,
           sum(abs(coalesce(s.quantity_changed, 0)))                                    AS units_sold,
           sum(s.sale_total_ils)                                                        AS revenue,
           sum(CASE WHEN public.sale_cost_known(s.cost_snapshot_ils, s.reference_type)
                    THEN s.sale_total_ils / v_vat ELSE 0 END)                              AS known_net,
           sum(CASE WHEN public.sale_cost_known(s.cost_snapshot_ils, s.reference_type)
                    THEN s.cost_snapshot_ils * abs(coalesce(s.quantity_changed, 0)) ELSE 0 END) AS known_cogs,
           bool_or(public.sale_cost_known(s.cost_snapshot_ils, s.reference_type))          AS any_known
    FROM ytd_sales s
    GROUP BY s.product_id
  ),
  low_margin AS (
    SELECT jsonb_build_object(
             'productId',     pr.product_id,
             'productName',   p.name,
             'unitsSold',     pr.units_sold,
             'revenue',       round(pr.revenue, 2),
             'grossProfit',   round(pr.known_net - pr.known_cogs, 2),
             'marginPercent', round(CASE WHEN pr.known_net > 0
                                         THEN (pr.known_net - pr.known_cogs) / pr.known_net * 100
                                         ELSE 0 END, 4)
           ) AS j,
           CASE WHEN pr.known_net > 0 THEN (pr.known_net - pr.known_cogs) / pr.known_net * 100 ELSE 0 END AS mp
    FROM prof pr
    JOIN public.products p ON p.id = pr.product_id
    WHERE pr.any_known
      AND ((CASE WHEN pr.known_net > 0 THEN (pr.known_net - pr.known_cogs) / pr.known_net * 100 ELSE 0 END)
            < p_low_margin_percent
       OR (pr.known_net - pr.known_cogs) < 0)
    ORDER BY mp ASC
    LIMIT 10
  ),
  -- ---- INSIGHT B: high discounts ----
  disc AS (
    SELECT s.product_id,
           sum(coalesce(s.discount_ils, 0)) AS total_discount,
           avg(s.discount_percent)          AS avg_discount,
           count(*)                         AS sales_count
    FROM ytd_sales s
    WHERE s.discount_percent IS NOT NULL
    GROUP BY s.product_id
  ),
  high_discount AS (
    SELECT jsonb_build_object(
             'productId',          d.product_id,
             'productName',        p.name,
             'avgDiscountPercent', round(d.avg_discount, 4),
             'totalDiscountIls',   round(d.total_discount, 2),
             'salesCount',         d.sales_count
           ) AS j
    FROM disc d
    JOIN public.products p ON p.id = d.product_id
    WHERE d.avg_discount >= p_high_discount_percent
    ORDER BY d.avg_discount DESC
    LIMIT 10
  ),
  -- ---- INSIGHT C: dead stock (full history) ----
  last_sale AS (
    SELECT l.product_id, max(l."timestamp") AS t
    FROM live l
    WHERE l.action_type IN ('remove', 'sale')
      AND l.sale_total_ils IS NOT NULL
    GROUP BY l.product_id
  ),
  dead AS (
    SELECT p.id,
           p.name,
           p.quantity,
           CASE WHEN ls.t IS NULL THEN NULL
                ELSE floor(extract(epoch from (v_now - ls.t)) / 86400)::int END AS days_since
    FROM public.products p
    LEFT JOIN last_sale ls ON ls.product_id = p.id
    WHERE p.business_id = p_business_id
      AND p.quantity > 0
  ),
  dead_stock AS (
    SELECT jsonb_build_object(
             'productId',         d.id,
             'productName',       d.name,
             'quantity',          d.quantity,
             'daysSinceLastSale', d.days_since,
             'estimatedValue',    CASE WHEN coalesce(pp.cost, 0) > 0
                                       THEN round(d.quantity * pp.cost, 2)
                                       ELSE 0 END
           ) AS j
    FROM dead d
    JOIN public.products pp ON pp.id = d.id
    WHERE d.days_since IS NULL OR d.days_since >= p_dead_stock_days
    ORDER BY (d.days_since IS NOT NULL), d.days_since DESC
    LIMIT 20
  ),
  -- ---- INSIGHT D: stockout risk ----
  sales_lookback AS (
    SELECT l.product_id, sum(abs(coalesce(l.quantity_changed, 0))) AS units
    FROM live l
    WHERE l.action_type IN ('remove', 'sale')
      AND l.sale_total_ils IS NOT NULL
      AND l."timestamp" >= v_sales_from
    GROUP BY l.product_id
  ),
  stockout AS (
    SELECT jsonb_build_object(
             'productId',       p.id,
             'productName',     p.name,
             'currentQuantity', p.quantity,
             'avgDailySales',   round(sl.units::numeric / p_lookback_sales_days, 2),
             'daysCover',       round(p.quantity / (sl.units::numeric / p_lookback_sales_days), 1)
           ) AS j,
           p.quantity / (sl.units::numeric / p_lookback_sales_days) AS dc
    FROM public.products p
    JOIN sales_lookback sl ON sl.product_id = p.id
    WHERE p.business_id = p_business_id
      AND sl.units > 0
      AND p.quantity / (sl.units::numeric / p_lookback_sales_days) < p_stockout_days_cover
    ORDER BY dc ASC
    LIMIT 20
  ),
  -- ---- INSIGHT E: cost spike ----
  pur AS (
    SELECT l.product_id,
           l."timestamp" AS ts,
           coalesce(l.purchase_unit_ils,
                    l.purchase_total_ils / nullif(abs(coalesce(l.quantity_changed, 0)), 0)) AS unit_cost
    FROM live l
    WHERE l.action_type IN ('add', 'purchase')
      AND (l.purchase_unit_ils IS NOT NULL OR l.purchase_total_ils IS NOT NULL)
      AND l."timestamp" >= v_pur_from
  ),
  pur_valid AS (
    SELECT * FROM pur WHERE unit_cost IS NOT NULL AND unit_cost > 0
  ),
  cost90 AS (SELECT product_id, avg(unit_cost) c FROM pur_valid GROUP BY product_id),
  cost30 AS (SELECT product_id, avg(unit_cost) c FROM pur_valid
             WHERE ts >= v_pur30_from GROUP BY product_id),
  cost_spike AS (
    SELECT jsonb_build_object(
             'productId',     c90.product_id,
             'productName',   p.name,
             'avgCost90Days', round(c90.c, 2),
             'avgCost30Days', round(c30.c, 2),
             'changePercent', round((c30.c - c90.c) / c90.c * 100, 2),
             'supplierName',  s.name
           ) AS j,
           (c30.c - c90.c) / c90.c * 100 AS chg
    FROM cost90 c90
    JOIN cost30 c30 ON c30.product_id = c90.product_id
    JOIN public.products p ON p.id = c90.product_id
    LEFT JOIN public.suppliers s ON s.id = p.supplier_id
    WHERE c90.c > 0
      AND (c30.c - c90.c) / c90.c * 100 >= p_cost_increase_percent
    ORDER BY chg DESC
    LIMIT 10
  ),
  -- ---- INSIGHT F: business health (12 zero-filled months, YTD) ----
  bh_raw AS (
    SELECT s.m,
           sum(s.sale_total_ils)                                                     AS revenue,
           sum(coalesce(s.discount_ils, 0))                                          AS discounts,
           sum(CASE WHEN public.sale_cost_known(s.cost_snapshot_ils, s.reference_type)
                    THEN s.sale_total_ils / v_vat ELSE 0 END)                          AS known_net,
           sum(CASE WHEN public.sale_cost_known(s.cost_snapshot_ils, s.reference_type)
                    THEN s.cost_snapshot_ils * abs(coalesce(s.quantity_changed, 0)) ELSE 0 END) AS known_cogs,
           sum(coalesce(s.discount_percent, 0))                                      AS disc_pct_sum,
           count(*)                                                                  AS n
    FROM ytd_sales s
    GROUP BY s.m
  ),
  bh AS (
    SELECT jsonb_agg(
             jsonb_build_object(
               'monthIndex',         g.m,
               'totalRevenue',       round(coalesce(b.revenue, 0), 2),
               'totalRevenueNet',    round(coalesce(b.revenue, 0) / v_vat, 2),
               'totalDiscounts',     round(coalesce(b.discounts, 0), 2),
               'grossProfit',        round(coalesce(b.known_net, 0) - coalesce(b.known_cogs, 0), 2),
               'netProfit',          round(coalesce(b.known_net, 0) - coalesce(b.known_cogs, 0), 2),
               'avgDiscountPercent', round(CASE WHEN coalesce(b.n, 0) > 0
                                                THEN b.disc_pct_sum / b.n ELSE 0 END, 2)
             ) ORDER BY g.m
           ) AS j
    FROM generate_series(0, 11) g(m)
    LEFT JOIN bh_raw b ON b.m = g.m
  )
  SELECT jsonb_build_object(
           'year',           v_year,
           'lowMargin',      coalesce((SELECT jsonb_agg(j) FROM low_margin),    '[]'::jsonb),
           'highDiscount',   coalesce((SELECT jsonb_agg(j) FROM high_discount), '[]'::jsonb),
           'deadStock',      coalesce((SELECT jsonb_agg(j) FROM dead_stock),    '[]'::jsonb),
           'stockoutRisk',   coalesce((SELECT jsonb_agg(j) FROM stockout),      '[]'::jsonb),
           'costSpike',      coalesce((SELECT jsonb_agg(j) FROM cost_spike),    '[]'::jsonb),
           'businessHealth', coalesce((SELECT j FROM bh),                       '[]'::jsonb)
         )
  INTO v_result;

  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.employee_sales_report(p_business_id uuid, p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

  IF auth.uid() IS NULL
     OR public.can_access_business_analytics(p_business_id, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_from IS NULL OR p_to IS NULL OR p_from > p_to THEN
    RAISE EXCEPTION 'invalid report range';
  END IF;

  WITH lines AS (
    SELECT t.salesperson_employee_id AS employee_id,
           t.id AS transaction_id,
           l.line_revenue_gross_ils AS gross,
           l.quantity AS units,
           l.unit_cost_ils AS unit_cost
    FROM public.sale_lines l
    JOIN public.sale_transactions t
      ON t.id = l.transaction_id AND t.business_id = l.business_id
    WHERE l.business_id = p_business_id
      AND t.status = 'completed'
      AND t.reversed_at IS NULL
      AND t.sold_at >= p_from
      AND t.sold_at < p_to
    UNION ALL
    SELECT ia.salesperson_employee_id,
           ia.id,
           ia.sale_total_ils,
           ABS(ia.quantity_changed),
           ia.cost_snapshot_ils
    FROM public.inventory_actions ia
    WHERE ia.business_id = p_business_id
      AND ia.reference_type IN ('legacy_sale_request', 'editor_operation')
      AND ia.action_type IN ('remove', 'sale')
      AND ia.sale_total_ils IS NOT NULL
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
      AND ia.timestamp >= p_from
      AND ia.timestamp < p_to
  ), priced AS (
    SELECT *,
           CASE WHEN unit_cost IS NULL THEN NULL
                ELSE round(gross / 1.18, 2) - round(unit_cost * units, 2) END AS profit,
           round(gross, 2) - round(gross / 1.18, 2) AS vat
    FROM lines
  ), employees AS (
    SELECT employee_id,
           round(COALESCE(SUM(gross), 0), 2) AS revenue_gross,
           CASE WHEN COUNT(profit) = 0 THEN NULL ELSE round(SUM(profit), 2) END AS gross_profit,
           COALESCE(SUM(units), 0)::integer AS units,
           COUNT(DISTINCT transaction_id)::integer AS transactions,
           round(COALESCE(SUM(gross) FILTER (WHERE unit_cost IS NULL), 0), 2) AS unknown_cost_revenue
    FROM priced
    WHERE employee_id IS NOT NULL
    GROUP BY employee_id
  ), unattributed AS (
    SELECT round(COALESCE(SUM(gross), 0), 2) AS revenue_gross,
           CASE WHEN COUNT(profit) = 0 THEN NULL ELSE round(SUM(profit), 2) END AS gross_profit,
           COALESCE(SUM(units), 0)::integer AS units,
           COUNT(DISTINCT transaction_id)::integer AS transactions,
           round(COALESCE(SUM(gross) FILTER (WHERE unit_cost IS NULL), 0), 2) AS unknown_cost_revenue
    FROM priced
    WHERE employee_id IS NULL
  ), totals AS (
    SELECT round(COALESCE(SUM(gross), 0), 2) AS revenue_gross,
           CASE WHEN COUNT(profit) = 0 THEN NULL ELSE round(SUM(profit), 2) END AS gross_profit,
           round(COALESCE(SUM(vat), 0), 2) AS vat,
           round(COALESCE(SUM(gross) FILTER (WHERE unit_cost IS NULL), 0), 2) AS unknown_cost_revenue,
           COALESCE(SUM(units), 0)::integer AS units,
           COUNT(DISTINCT transaction_id)::integer AS transactions
    FROM priced
  ), returns AS (
    SELECT COALESCE(SUM(COALESCE((reference_meta->>'units')::integer, 0)), 0)::integer AS units
    FROM public.inventory_actions
    WHERE business_id = p_business_id
      AND reference_type = 'customer_return'
      AND timestamp >= p_from
      AND timestamp < p_to
  )
  SELECT jsonb_build_object(
    'revenue_gross', totals.revenue_gross,
    'gross_profit', totals.gross_profit,
    'vat', totals.vat,
    'unknown_cost_revenue', totals.unknown_cost_revenue,
    'units', totals.units,
    'transactions', totals.transactions,
    'customer_return_units', returns.units,
    'unattributed', jsonb_build_object(
      'revenue_gross', unattributed.revenue_gross,
      'gross_profit', unattributed.gross_profit,
      'units', unattributed.units,
      'transactions', unattributed.transactions,
      'unknown_cost_revenue', unattributed.unknown_cost_revenue
    ),
    'employees', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'employee_id', employee_id,
        'revenue_gross', revenue_gross,
        'gross_profit', gross_profit,
        'units', units,
        'transactions', transactions,
        'unknown_cost_revenue', unknown_cost_revenue
      ) ORDER BY employee_id::text)
      FROM employees
    ), '[]'::jsonb)
  )
  INTO v_result
  FROM totals, returns, unattributed;
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.historical_inventory_evidence(p_business_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
#variable_conflict use_variable
DECLARE
  v_name text;
  v_products jsonb;
  v_movements jsonb;
  v_audits jsonb;
  v_costs jsonb;
  v_sales jsonb;
  v_purchases jsonb;
  v_imports jsonb;
  v_limitations jsonb := '[]'::jsonb;
  v_purchase_cost boolean;
  v_owner boolean := false;
  v_admin boolean := false;
  v_found boolean := false;
  v_ready boolean;
  v_restrictive boolean;
  v_covered boolean;
  v_manage_ok boolean;
  v_relation text;
  v_expr text;
  v_deparen text;
  v_optional jsonb := '{}'::jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'not_authenticated' USING ERRCODE = '28000';
  END IF;
  IF to_regprocedure('public.is_business_member(uuid,uuid)') IS NULL
     OR to_regprocedure('public.can_access_business_analytics(uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'authorization_unavailable' USING ERRCODE = '42501';
  END IF;
  IF public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'not_a_member' USING ERRCODE = '42501';
  END IF;

  IF to_regclass('public.business_users') IS NULL THEN
    RAISE EXCEPTION 'required_source_missing' USING ERRCODE = '42P01';
  END IF;
  SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
    INTO v_ready
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'business_users' AND c.relkind = 'r';
  SELECT EXISTS (
    SELECT 1
    FROM pg_policy pol
    JOIN pg_class c ON c.oid = pol.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'business_users'
      AND NOT pol.polpermissive
      AND pol.polcmd IN ('r', '*')
      AND EXISTS (
        SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
        WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
      )
  ) INTO v_restrictive;
  v_covered := false;
  IF COALESCE(v_ready, false) AND NOT COALESCE(v_restrictive, true) THEN
    FOR v_expr IN
      SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
      FROM pg_policy pol
      JOIN pg_class c ON c.oid = pol.polrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relname = 'business_users'
        AND pol.polpermissive
        AND pol.polcmd IN ('r', '*')
        AND EXISTS (
          SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
          WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
        )
    LOOP
      v_deparen := regexp_replace(v_expr, '[()]', '', 'g');
      IF position('user_id = auth.uid' IN v_deparen) > 0
         AND position('user_id = auth.uid and' IN v_deparen) = 0
         AND position('and user_id = auth.uid' IN v_deparen) = 0
         AND position(' not ' IN (' ' || v_deparen || ' ')) = 0
         AND position('status' IN v_deparen) = 0 THEN
        v_covered := true;
      END IF;
    END LOOP;
  END IF;
  IF NOT v_covered THEN
    RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = 'business_users';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.business_users
    WHERE business_id = p_business_id
      AND user_id = auth.uid()
      AND status IS DISTINCT FROM 'approved'
  ) THEN
    RAISE EXCEPTION 'revoked_membership' USING ERRCODE = '42501';
  END IF;
  IF public.can_access_business_analytics(p_business_id, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'analytics_required' USING ERRCODE = '42501';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_type t
    JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public' AND t.typname = 'user_role'
  ) THEN
    IF to_regprocedure('public.has_role_or_higher(user_role)') IS NOT NULL THEN
      BEGIN
        EXECUTE 'SELECT public.has_role_or_higher(''admin''::user_role)' INTO v_admin;
      EXCEPTION WHEN OTHERS THEN
        v_admin := false;
      END;
    END IF;
  END IF;
  v_admin := COALESCE(v_admin, false);

  IF to_regclass('public.businesses') IS NULL
     OR to_regclass('public.products') IS NULL
     OR to_regclass('public.inventory_actions') IS NULL
     OR to_regclass('public.audit_logs') IS NULL
     OR to_regclass('public.product_cost_events') IS NULL THEN
    RAISE EXCEPTION 'required_source_missing' USING ERRCODE = '42P01';
  END IF;

  SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
    INTO v_ready
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'businesses' AND c.relkind = 'r';
  SELECT EXISTS (
    SELECT 1
    FROM pg_policy pol
    JOIN pg_class c ON c.oid = pol.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'businesses'
      AND NOT pol.polpermissive
      AND pol.polcmd IN ('r', '*')
      AND EXISTS (
        SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
        WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
      )
  ) INTO v_restrictive;
  IF NOT COALESCE(v_ready, false) OR COALESCE(v_restrictive, true) THEN
    RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = 'businesses';
  END IF;
  SELECT b.name, b.owner_id = auth.uid()
    INTO v_name, v_owner
  FROM public.businesses b
  WHERE b.id = p_business_id;
  v_found := FOUND;
  v_owner := COALESCE(v_owner, false);
  v_covered := false;
  FOR v_expr IN
    SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
    FROM pg_policy pol
    JOIN pg_class c ON c.oid = pol.polrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'businesses'
      AND pol.polpermissive
      AND pol.polcmd IN ('r', '*')
      AND EXISTS (
        SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
        WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
      )
  LOOP
    IF v_found AND (
      v_expr = 'true'
      OR v_expr ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
      OR (v_owner AND v_expr ~ '^\(?owner_id = auth\.uid\(\)\)?$')
      OR (v_admin AND v_expr ~ '^has_role_or_higher\(''admin''::[a-z_]+\)$')
    ) THEN
      v_covered := true;
    END IF;
  END LOOP;
  IF NOT v_covered THEN
    RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = 'businesses';
  END IF;

  FOREACH v_relation IN ARRAY ARRAY['products', 'inventory_actions', 'product_cost_events', 'audit_logs']
  LOOP
    SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
      INTO v_ready
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = v_relation AND c.relkind = 'r';
    SELECT EXISTS (
      SELECT 1
      FROM pg_policy pol
      JOIN pg_class c ON c.oid = pol.polrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relname = v_relation
        AND NOT pol.polpermissive
        AND pol.polcmd IN ('r', '*')
        AND EXISTS (
          SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
          WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
        )
    ) INTO v_restrictive;
    v_covered := false;
    IF COALESCE(v_ready, false) AND NOT COALESCE(v_restrictive, true) THEN
      FOR v_expr IN
        SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
        FROM pg_policy pol
        JOIN pg_class c ON c.oid = pol.polrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relname = v_relation
          AND pol.polpermissive
          AND pol.polcmd IN ('r', '*')
          AND EXISTS (
            SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
            WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
          )
      LOOP
        IF v_expr = 'true'
           OR v_expr ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
           OR (v_owner AND v_expr ~ '^\(business_id in \( select (businesses\.)?id from businesses where \((businesses\.)?owner_id = auth\.uid\(\)\)\)\)$')
           OR (v_admin AND v_expr ~ '^has_role_or_higher\(''admin''::[a-z_]+\)$')
        THEN
          v_covered := true;
        END IF;
      END LOOP;
    END IF;
    IF NOT v_covered THEN
      RAISE EXCEPTION 'evidence_rls_incomplete' USING ERRCODE = '42501', DETAIL = v_relation;
    END IF;
  END LOOP;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', p.id,
    'businessId', p.business_id,
    'name', p.name,
    'barcode', p.barcode,
    'quantity', p.quantity,
    'cost', CASE WHEN p.cost IS NULL THEN NULL ELSE to_jsonb(p.cost::text) END,
    'createdAt', p.created_at,
    'archivedAt', p.archived_at
  )), '[]'::jsonb)
  INTO v_products
  FROM public.products p
  WHERE p.business_id = p_business_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', m.id,
    'businessId', m.business_id,
    'productId', m.product_id,
    'actionType', m.action_type,
    'quantityChanged', m.quantity_changed,
    'quantityBefore', m.quantity_before,
    'quantityAfter', m.quantity_after,
    'occurredAt', m.timestamp,
    'reversesActionId', m.reverses_action_id,
    'purchaseUnitIls', CASE WHEN m.purchase_unit_ils IS NULL THEN NULL ELSE to_jsonb(m.purchase_unit_ils::text) END,
    'costSnapshotIls', CASE WHEN m.cost_snapshot_ils IS NULL THEN NULL ELSE to_jsonb(m.cost_snapshot_ils::text) END
  )), '[]'::jsonb)
  INTO v_movements
  FROM public.inventory_actions m
  WHERE m.business_id = p_business_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', a.id,
    'businessId', a.business_id,
    'productId', a.target_id,
    'actionType', a.action_type,
    'occurredAt', a.timestamp,
    'recordedAt', a.created_at,
    'details', public.historical_inventory_audit_details(a.details)
  )), '[]'::jsonb)
  INTO v_audits
  FROM public.audit_logs a
  WHERE a.business_id = p_business_id
    AND a.target_type = 'product';

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', c.id,
    'businessId', c.business_id,
    'productId', c.product_id,
    'previousCost', CASE WHEN c.previous_cost IS NULL THEN NULL ELSE to_jsonb(c.previous_cost::text) END,
    'newCost', CASE WHEN c.new_cost IS NULL THEN NULL ELSE to_jsonb(c.new_cost::text) END,
    'recordedAt', c.recorded_at,
    'evidenceKind', c.evidence_kind,
    'source', c.source
  )), '[]'::jsonb)
  INTO v_costs
  FROM public.product_cost_events c
  WHERE c.business_id = p_business_id;

  FOREACH v_relation IN ARRAY ARRAY['sale_lines', 'purchase_receipt_lines', 'import_receipt_items']
  LOOP
    v_covered := false;
    IF to_regclass('public.' || v_relation) IS NOT NULL THEN
      SELECT c.relrowsecurity AND has_table_privilege(current_user, c.oid, 'SELECT')
        INTO v_ready
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relname = v_relation AND c.relkind = 'r';
      SELECT EXISTS (
        SELECT 1
        FROM pg_policy pol
        JOIN pg_class c ON c.oid = pol.polrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relname = v_relation
          AND NOT pol.polpermissive
          AND pol.polcmd IN ('r', '*')
          AND EXISTS (
            SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
            WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
          )
      ) INTO v_restrictive;
      IF COALESCE(v_ready, false) AND NOT COALESCE(v_restrictive, true) THEN
        FOR v_expr IN
          SELECT replace(lower(regexp_replace(COALESCE(pg_get_expr(pol.polqual, pol.polrelid), 'true'), '\s+', ' ', 'g')), 'public.', '')
          FROM pg_policy pol
          JOIN pg_class c ON c.oid = pol.polrelid
          JOIN pg_namespace n ON n.oid = c.relnamespace
          WHERE n.nspname = 'public' AND c.relname = v_relation
            AND pol.polpermissive
            AND pol.polcmd IN ('r', '*')
            AND EXISTS (
              SELECT 1 FROM unnest(pol.polroles) AS role_id(oid)
              WHERE CASE WHEN role_id.oid = 0 THEN true ELSE pg_has_role(current_user, role_id.oid, 'MEMBER') END
            )
        LOOP
          v_manage_ok := false;
          IF v_expr ~ '^can_manage_business_imports\(business_id, auth\.uid\(\)\)$'
             AND to_regprocedure('public.can_manage_business_imports(uuid,uuid)') IS NOT NULL THEN
            BEGIN
              EXECUTE 'SELECT public.can_manage_business_imports($1, auth.uid())' INTO v_manage_ok USING p_business_id;
            EXCEPTION WHEN OTHERS THEN
              v_manage_ok := false;
            END;
          END IF;
          IF v_expr = 'true'
             OR v_expr ~ '^is_business_member\(business_id(, auth\.uid\(\))?\)$'
             OR (v_owner AND v_expr ~ '^\(business_id in \( select (businesses\.)?id from businesses where \((businesses\.)?owner_id = auth\.uid\(\)\)\)\)$')
             OR (v_admin AND v_expr ~ '^has_role_or_higher\(''admin''::[a-z_]+\)$')
             OR COALESCE(v_manage_ok, false)
          THEN
            v_covered := true;
          END IF;
        END LOOP;
      END IF;
    END IF;
    v_optional := v_optional || jsonb_build_object(v_relation, v_covered);
  END LOOP;

  IF to_regclass('public.sale_lines') IS NULL THEN
    v_sales := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('saleLines is absent. This source was not extracted.');
  ELSIF (v_optional->>'sale_lines') IS DISTINCT FROM 'true' THEN
    v_sales := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('saleLines was not extracted because row security does not expose the full business set.');
  ELSE
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', s.id,
      'businessId', s.business_id,
      'productId', s.product_id,
      'inventoryActionId', s.inventory_action_id,
      'quantity', s.quantity,
      'unitCostIls', CASE WHEN s.unit_cost_ils IS NULL THEN NULL ELSE to_jsonb(s.unit_cost_ils::text) END
    )), '[]'::jsonb)
    INTO v_sales
    FROM public.sale_lines s
    WHERE s.business_id = p_business_id;
  END IF;

  IF to_regclass('public.purchase_receipt_lines') IS NULL THEN
    v_purchases := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('purchaseReceiptLines is absent. This source was not extracted.');
  ELSE
    SELECT EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'purchase_receipt_lines' AND column_name = 'actual_unit_cost'
    ) INTO v_purchase_cost;
    IF NOT v_purchase_cost THEN
      v_purchases := '[]'::jsonb;
      v_limitations := v_limitations || jsonb_build_array('purchaseReceiptLines is unavailable because required columns are missing: actual_unit_cost. This source was not extracted.');
    ELSIF (v_optional->>'purchase_receipt_lines') IS DISTINCT FROM 'true' THEN
      v_purchases := '[]'::jsonb;
      v_limitations := v_limitations || jsonb_build_array('purchaseReceiptLines was not extracted because row security does not expose the full business set.');
    ELSE
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', r.id,
        'businessId', r.business_id,
        'productId', r.product_id,
        'quantity', r.quantity,
        'unitCostIls', CASE WHEN r.actual_unit_cost IS NULL THEN NULL ELSE to_jsonb(r.actual_unit_cost::text) END
      )), '[]'::jsonb)
      INTO v_purchases
      FROM public.purchase_receipt_lines r
      WHERE r.business_id = p_business_id;
    END IF;
  END IF;

  IF to_regclass('public.import_receipt_items') IS NULL THEN
    v_imports := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('importReceiptLines is absent. This source was not extracted.');
  ELSIF (v_optional->>'import_receipt_items') IS DISTINCT FROM 'true' THEN
    v_imports := '[]'::jsonb;
    v_limitations := v_limitations || jsonb_build_array('importReceiptLines was not extracted because row security does not expose the full business set.');
  ELSE
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', i.id,
      'businessId', i.business_id,
      'productId', i.product_id,
      'inventoryActionId', i.inventory_action_id,
      'quantity', i.received_quantity
    )), '[]'::jsonb)
    INTO v_imports
    FROM public.import_receipt_items i
    WHERE i.business_id = p_business_id
      AND i.product_id IS NOT NULL;
    IF EXISTS (
      SELECT 1 FROM public.import_receipt_items i
      WHERE i.business_id = p_business_id AND i.product_id IS NULL
    ) THEN
      v_limitations := v_limitations || jsonb_build_array('importReceiptLines omitted rows with no product identity.');
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'businessId', p_business_id,
    'businessName', v_name,
    'snapshotTimestamp', transaction_timestamp(),
    'limitations', v_limitations,
    'products', v_products,
    'movements', v_movements,
    'audits', v_audits,
    'costEvents', v_costs,
    'saleLines', v_sales,
    'purchaseReceiptLines', v_purchases,
    'importReceiptLines', v_imports
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_product_with_opening_stock(p_operation_id uuid, p_business_id uuid, p_name text, p_barcode text DEFAULT NULL::text, p_price numeric DEFAULT NULL::numeric, p_cost numeric DEFAULT NULL::numeric, p_location text DEFAULT NULL::text, p_expiration_date date DEFAULT NULL::date, p_image text DEFAULT NULL::text, p_product_category_id uuid DEFAULT NULL::uuid, p_supplier_id uuid DEFAULT NULL::uuid, p_quantity integer DEFAULT 0, p_low_stock_threshold integer DEFAULT NULL::integer, p_enable_whatsapp_supplier_notification boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_product_id uuid;
  v_stock jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_caller IS NULL OR p_operation_id IS NULL OR p_business_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF NOT public.is_active_business_actor(p_business_id, v_caller) THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF p_name IS NULL OR btrim(p_name) = '' THEN
    RAISE EXCEPTION 'Product name is required';
  END IF;
  IF p_quantity IS NULL OR p_quantity < 0 OR p_quantity <> trunc(p_quantity) THEN
    RAISE EXCEPTION 'invalid quantity';
  END IF;

  SELECT id INTO v_product_id
  FROM public.products
  WHERE business_id = p_business_id AND opening_operation_id = p_operation_id
  FOR UPDATE;

  IF v_product_id IS NULL THEN
    INSERT INTO public.products (
      name, barcode, quantity, cost, price, location, expiration_date, image,
      business_id, created_by, supplier_id, product_category_id,
      enable_whatsapp_supplier_notification, opening_operation_id
    ) VALUES (
      btrim(p_name), NULLIF(btrim(p_barcode), ''), 0, p_cost, p_price, p_location,
      p_expiration_date, p_image, p_business_id, v_caller, p_supplier_id,
      p_product_category_id, COALESCE(p_enable_whatsapp_supplier_notification, false),
      p_operation_id
    )
    ON CONFLICT (business_id, opening_operation_id) WHERE opening_operation_id IS NOT NULL
    DO NOTHING
    RETURNING id INTO v_product_id;

    IF v_product_id IS NULL THEN
      SELECT id INTO v_product_id
      FROM public.products
      WHERE business_id = p_business_id AND opening_operation_id = p_operation_id;
    END IF;
  END IF;

  IF v_product_id IS NULL THEN
    RAISE EXCEPTION 'Product was not created';
  END IF;

  IF p_quantity > 0 THEN
    IF p_cost IS NULL THEN
      v_stock := public.execute_inventory_transaction(
        p_business_id, v_caller, v_product_id, 'adjust', p_quantity,
        NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
        'הוספת מוצר חדש עם ' || p_quantity || ' יחידות ראשוניות',
        'product_opening', 'editor_operation', p_operation_id, NULL
      );
    ELSE
      v_stock := public.execute_inventory_transaction(
        p_business_id, v_caller, v_product_id, 'add', p_quantity,
        NULL, NULL, NULL, NULL, NULL, NULL, p_cost, p_cost * p_quantity, p_supplier_id,
        'הוספת מוצר חדש עם ' || p_quantity || ' יחידות ראשוניות',
        'product_opening', 'editor_operation', p_operation_id, NULL
      );
    END IF;
  END IF;

  IF p_low_stock_threshold IS NOT NULL THEN
    INSERT INTO public.product_thresholds (product_id, business_id, low_stock_threshold)
    VALUES (v_product_id, p_business_id, p_low_stock_threshold)
    ON CONFLICT (product_id) DO UPDATE
      SET low_stock_threshold = EXCLUDED.low_stock_threshold,
          updated_at = now();
  END IF;

  RETURN jsonb_build_object(
    'product_id', v_product_id,
    'replayed', COALESCE(v_stock->>'replayed', 'false')::boolean
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.reverse_quick_sale(p_business_id uuid, p_transaction_id uuid, p_reactivate boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_status text;
  v_created_by uuid;
  v_allowed boolean;
  v_line record;
  v_before integer;
  v_archived timestamptz;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_transaction_id IS NULL THEN
    RAISE EXCEPTION 'invalid reversal';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = p_business_id
      AND bu.user_id = v_uid
      AND bu.status IS DISTINCT FROM 'approved'
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  SELECT status, created_by INTO v_status, v_created_by
  FROM public.sale_transactions
  WHERE id = p_transaction_id AND business_id = p_business_id
  FOR UPDATE;
  IF v_status IS NULL THEN
    RAISE EXCEPTION 'sale not found';
  END IF;

  v_allowed := v_created_by = v_uid
    OR EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = p_business_id AND b.owner_id = v_uid
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users bu
      WHERE bu.business_id = p_business_id
        AND bu.user_id = v_uid
        AND bu.status = 'approved'
        AND bu.role IN ('owner', 'admin')
    );
  IF v_allowed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF v_status = 'reversed' THEN
    RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', true);
  END IF;

  PERFORM a.id
  FROM public.inventory_actions a
  WHERE a.business_id = p_business_id
    AND a.id IN (
      SELECT l.inventory_action_id
      FROM public.sale_lines l
      WHERE l.transaction_id = p_transaction_id AND l.business_id = p_business_id
    )
  ORDER BY a.id
  FOR UPDATE;

  IF EXISTS (
    SELECT 1
    FROM public.inventory_actions r
    JOIN public.sale_lines l
      ON l.inventory_action_id::text = r.reference_meta->>'original_action_id'
     AND l.business_id = r.business_id
    WHERE r.business_id = p_business_id
      AND r.reference_type = 'customer_return'
      AND l.transaction_id = p_transaction_id
  ) THEN
    RAISE EXCEPTION 'full reversal is closed after a partial return' USING ERRCODE = '23514';
  END IF;

  PERFORM p.id
  FROM public.products p
  JOIN public.sale_lines l ON l.product_id = p.id AND l.business_id = p.business_id
  WHERE l.transaction_id = p_transaction_id AND l.business_id = p_business_id
  ORDER BY p.id
  FOR UPDATE;

  PERFORM set_config('mlaiko.quick_sale_reversal', 'on', true);

  FOR v_line IN
    SELECT product_id, quantity, inventory_action_id, unit_cost_ils
    FROM public.sale_lines
    WHERE transaction_id = p_transaction_id AND business_id = p_business_id
    ORDER BY position
  LOOP
    SELECT quantity, archived_at INTO v_before, v_archived
    FROM public.products
    WHERE id = v_line.product_id AND business_id = p_business_id
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'product missing; reversal aborted';
    END IF;
    IF v_archived IS NOT NULL AND v_line.quantity IS DISTINCT FROM 0 THEN
      IF NOT COALESCE(p_reactivate, false) THEN
        RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
          USING ERRCODE = 'P0001';
      END IF;
      PERFORM public.reactivate_product(v_line.product_id, 'החזרה לפעילות לצורך ביטול מכירה');
    END IF;

    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      cost_snapshot_ils, notes, timestamp, reference_type, reference_id, source,
      is_reversal, reverses_action_id, quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_line.product_id, 'sale', v_line.quantity, 'ILS',
      v_line.unit_cost_ils, 'quick sale reversal', now(),
      'sale_transaction', p_transaction_id, 'sale_transaction',
      true, v_line.inventory_action_id, v_before, v_before + v_line.quantity,
      jsonb_build_object('stock_before', v_before, 'stock_after', v_before + v_line.quantity)
    );

    UPDATE public.products
    SET quantity = v_before + v_line.quantity,
        updated_at = now()
    WHERE id = v_line.product_id AND business_id = p_business_id;

    UPDATE public.inventory_actions
    SET reversed_at = now(),
        reversed_by = v_uid
    WHERE id = v_line.inventory_action_id
      AND business_id = p_business_id
      AND reversed_at IS NULL
      AND reference_type = 'sale_transaction'
      AND reference_id = p_transaction_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'sale movement missing; reversal aborted';
    END IF;
  END LOOP;

  UPDATE public.sale_transactions
  SET status = 'reversed',
      reversed_at = now(),
      reversed_by = v_uid
  WHERE id = p_transaction_id
    AND business_id = p_business_id
    AND status = 'completed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'sale reversal was not recorded';
  END IF;

  RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_stock_adjustment(p_business_id uuid, p_product_id uuid, p_quantity_changed integer, p_idempotency_key uuid, p_reason text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_quantity integer;
  v_action_id uuid;
  v_reason text := btrim(p_reason);
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501'; END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid stock adjustment';
  END IF;
  IF p_quantity_changed IS NULL OR p_quantity_changed = 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
  IF v_reason IS NULL OR length(v_reason) < 1 OR length(v_reason) > 200 THEN RAISE EXCEPTION 'adjustment reason is required'; END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN RAISE EXCEPTION 'notes are too long'; END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':adjust:' || p_idempotency_key::text, 0));
  SELECT id INTO v_existing FROM public.inventory_actions
  WHERE business_id = p_business_id AND reference_type = 'stock_adjustment' AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT quantity INTO v_quantity FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END IF;

  SELECT quantity INTO v_quantity FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;
  IF COALESCE(v_quantity, 0) + p_quantity_changed < 0 THEN
    RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
  END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      notes, timestamp, source, reference_type, reference_id, is_reversal, reference_meta
    ) VALUES (
      p_business_id, v_uid, p_product_id, 'adjust', p_quantity_changed, 'ILS',
      v_reason || CASE WHEN NULLIF(btrim(COALESCE(p_notes, '')), '') IS NULL THEN '' ELSE ' · ' || btrim(p_notes) END,
      now(), 'stock_adjustment', 'stock_adjustment', p_idempotency_key, false,
      jsonb_build_object(
        'stock_before', COALESCE(v_quantity, 0),
        'stock_after', COALESCE(v_quantity, 0) + p_quantity_changed,
        'reason', v_reason
      )
    ) RETURNING id INTO v_action_id;

    UPDATE public.products
    SET quantity = COALESCE(quantity, 0) + p_quantity_changed, updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id
      AND COALESCE(quantity, 0) + p_quantity_changed >= 0;
    IF NOT FOUND THEN RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514'; END IF;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing FROM public.inventory_actions
    WHERE business_id = p_business_id AND reference_type = 'stock_adjustment' AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN RAISE; END IF;
    SELECT quantity INTO v_quantity FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END;

  RETURN jsonb_build_object('action_id', v_action_id, 'replayed', false, 'new_quantity', COALESCE(v_quantity, 0) + p_quantity_changed);
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_purchase_receipt(p_business_id uuid, p_product_id uuid, p_quantity integer, p_idempotency_key uuid, p_unit_cost numeric DEFAULT NULL::numeric, p_supplier_id uuid DEFAULT NULL::uuid, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_quantity integer;
  v_cost numeric;
  v_new_cost numeric;
  v_action_id uuid;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501'; END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid purchase receipt';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
  IF p_unit_cost IS NOT NULL AND p_unit_cost < 0 THEN RAISE EXCEPTION 'invalid purchase cost'; END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN RAISE EXCEPTION 'notes are too long'; END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_supplier_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.suppliers s WHERE s.id = p_supplier_id AND s.business_id = p_business_id
  ) THEN
    RAISE EXCEPTION 'supplier not found';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':purchase:' || p_idempotency_key::text, 0));
  SELECT id INTO v_existing FROM public.inventory_actions
  WHERE business_id = p_business_id AND reference_type = 'purchase_receipt' AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT quantity INTO v_quantity FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END IF;

  SELECT quantity, cost INTO v_quantity, v_cost
  FROM public.products WHERE id = p_product_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;

  -- Unknown receipt cost stays null. A known 0 stays 0.
  -- An unknown product cost is not blended with zero while older units remain.
  IF p_unit_cost IS NULL THEN
    v_new_cost := v_cost;
  ELSIF v_cost IS NULL AND COALESCE(v_quantity, 0) > 0 THEN
    v_new_cost := NULL;
  ELSE
    v_new_cost := ((COALESCE(v_quantity, 0) * COALESCE(v_cost, 0)) + (p_quantity * p_unit_cost))
      / (COALESCE(v_quantity, 0) + p_quantity);
  END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      purchase_unit_ils, purchase_total_ils, supplier_id, notes, timestamp,
      source, reference_type, reference_id, is_reversal, reference_meta
    ) VALUES (
      p_business_id, v_uid, p_product_id, 'purchase', p_quantity, 'ILS',
      p_unit_cost, CASE WHEN p_unit_cost IS NULL THEN NULL ELSE p_unit_cost * p_quantity END,
      p_supplier_id,
      COALESCE(NULLIF(btrim(p_notes), ''), 'קליטת רכש של ' || p_quantity::text || ' יחידות'),
      now(), 'purchase_receipt', 'purchase_receipt', p_idempotency_key, false,
      jsonb_build_object('stock_before', COALESCE(v_quantity, 0), 'stock_after', COALESCE(v_quantity, 0) + p_quantity)
    ) RETURNING id INTO v_action_id;

    UPDATE public.products
    SET quantity = COALESCE(quantity, 0) + p_quantity, cost = v_new_cost, updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing FROM public.inventory_actions
    WHERE business_id = p_business_id AND reference_type = 'purchase_receipt' AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN RAISE; END IF;
    SELECT quantity INTO v_quantity FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END;

  RETURN jsonb_build_object('action_id', v_action_id, 'replayed', false, 'new_quantity', COALESCE(v_quantity, 0) + p_quantity);
END;
$function$;

CREATE OR REPLACE FUNCTION public.post_purchase_receipt(p_business_id uuid, p_order_id uuid, p_idempotency_key uuid, p_receiving_employee_id uuid, p_lines jsonb, p_update_current_cost boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_existing uuid;
  v_status text;
  v_supplier uuid;
  v_receipt uuid;
  v_line jsonb;
  v_order_line record;
  v_qty integer;
  v_product uuid;
  v_receipt_line uuid;
  v_actual numeric;
  v_before integer;
  v_cost numeric;
  v_new_cost numeric;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.employees
    WHERE id = p_receiving_employee_id AND business_id = p_business_id AND is_active
  ) THEN RAISE EXCEPTION 'receiving employee not found'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':receipt:' || p_idempotency_key::text, 0));
  SELECT id INTO v_existing FROM public.purchase_receipts
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object('id', v_existing, 'replayed', true);
  END IF;
  SELECT status, supplier_id INTO v_status, v_supplier
  FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_status NOT IN ('awaiting_receipt', 'partially_received') THEN
    RAISE EXCEPTION 'order cannot be received';
  END IF;
  INSERT INTO public.purchase_receipts (business_id, purchase_order_id, receiving_employee_id, idempotency_key)
  VALUES (p_business_id, p_order_id, p_receiving_employee_id, p_idempotency_key)
  RETURNING id INTO v_receipt;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_qty := (v_line->>'quantity')::int;
    IF v_qty IS NULL OR v_qty <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
    SELECT * INTO v_order_line FROM public.purchase_order_lines
    WHERE id = (v_line->>'line_id')::uuid AND purchase_order_id = p_order_id FOR UPDATE;
    IF NOT FOUND OR v_order_line.received_qty + v_qty > v_order_line.ordered_qty THEN
      RAISE EXCEPTION 'quantity exceeds the open balance';
    END IF;
    v_actual := NULLIF(v_line->>'actual_unit_cost', '')::numeric;
    IF v_actual IS DISTINCT FROM v_order_line.agreed_unit_cost AND (v_line->>'cost_ack')::boolean IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'a cost difference requires acknowledgment';
    END IF;
    v_product := coalesce(v_order_line.product_id, NULLIF(v_line->>'product_id', '')::uuid);
    IF v_product IS NULL AND (v_line->>'create_product')::boolean IS TRUE THEN
      INSERT INTO public.products (business_id, name, created_by, quantity)
      VALUES (
        p_business_id,
        concat_ws(' ', v_order_line.brand, v_order_line.model, v_order_line.size_label, v_order_line.load_index, v_order_line.speed_rating),
        auth.uid(), 0
      ) RETURNING id INTO v_product;
      UPDATE public.purchase_order_lines SET product_id = v_product WHERE id = v_order_line.id;
    END IF;
    IF v_product IS NULL THEN RAISE EXCEPTION 'the line is not one catalog product'; END IF;
    IF v_order_line.supplier_sku IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.purchase_order_lines other
      WHERE other.business_id = p_business_id AND other.supplier_sku = v_order_line.supplier_sku
        AND other.product_id IS NOT NULL AND other.product_id <> v_product
    ) THEN RAISE EXCEPTION 'supplier sku belongs to another product'; END IF;
    SELECT quantity, cost INTO v_before, v_cost FROM public.products
    WHERE id = v_product AND business_id = p_business_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;
    INSERT INTO public.purchase_receipt_lines (
      business_id, receipt_id, purchase_order_line_id, product_id, quantity, agreed_unit_cost, actual_unit_cost,
      cost_ack_employee_id, cost_ack_at, cost_reason
    ) VALUES (
      p_business_id, v_receipt, v_order_line.id, v_product, v_qty, v_order_line.agreed_unit_cost, v_actual,
      CASE WHEN v_actual IS DISTINCT FROM v_order_line.agreed_unit_cost THEN p_receiving_employee_id ELSE NULL END,
      CASE WHEN v_actual IS DISTINCT FROM v_order_line.agreed_unit_cost THEN now() ELSE NULL END,
      NULLIF(v_line->>'cost_reason', '')
    ) RETURNING id INTO v_receipt_line;
    UPDATE public.purchase_order_lines SET received_qty = received_qty + v_qty, product_id = v_product WHERE id = v_order_line.id;
    v_new_cost := v_cost;
    IF p_update_current_cost AND v_actual IS NOT NULL THEN
      IF v_cost IS NULL AND coalesce(v_before, 0) > 0 THEN v_new_cost := NULL;
      ELSE v_new_cost := ((coalesce(v_before, 0) * coalesce(v_cost, 0)) + (v_qty * v_actual)) / (coalesce(v_before, 0) + v_qty);
      END IF;
    END IF;
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency, purchase_unit_ils, purchase_total_ils,
      supplier_id, notes, timestamp, source, reference_type, reference_id, is_reversal, reference_meta
    ) VALUES (
      p_business_id, auth.uid(), v_product, 'purchase', v_qty, 'ILS', v_actual,
      CASE WHEN v_actual IS NULL THEN NULL ELSE v_actual * v_qty END, v_supplier, 'קליטת הזמנת רכש', now(),
      'purchase_receipt', 'purchase_receipt', v_receipt_line, false,
      jsonb_build_object('stock_before', coalesce(v_before, 0), 'stock_after', coalesce(v_before, 0) + v_qty, 'order_id', p_order_id, 'receiving_employee_id', p_receiving_employee_id)
    );
    PERFORM set_config('mlaiko.cost_source', 'purchase_receipt', true);
    PERFORM set_config('mlaiko.cost_reference_type', 'purchase_receipt', true);
    PERFORM set_config('mlaiko.cost_reference_id', v_receipt_line::text, true);
    UPDATE public.products
    SET quantity = coalesce(quantity, 0) + v_qty, cost = v_new_cost, updated_at = now()
    WHERE id = v_product AND business_id = p_business_id;
    PERFORM set_config('mlaiko.cost_source', '', true);
    PERFORM set_config('mlaiko.cost_reference_type', '', true);
    PERFORM set_config('mlaiko.cost_reference_id', '', true);
    INSERT INTO public.inventory_lots (
      business_id, product_id, received_at, original_quantity, remaining_quantity, unit_cost_ils, supplier_id,
      source_type, receipt_reference_type, receipt_reference_id
    ) VALUES (
      p_business_id, v_product, now(), v_qty, v_qty, v_actual, v_supplier,
      'purchase_receipt', 'purchase_receipt', v_receipt
    );
  END LOOP;
  UPDATE public.purchase_orders o SET
    status = CASE
      WHEN NOT EXISTS (SELECT 1 FROM public.purchase_order_lines l WHERE l.purchase_order_id = o.id AND l.received_qty < l.ordered_qty) THEN 'completed'
      ELSE 'partially_received' END,
    completion = CASE
      WHEN NOT EXISTS (SELECT 1 FROM public.purchase_order_lines l WHERE l.purchase_order_id = o.id AND l.received_qty < l.ordered_qty) THEN 'fully_received'
      ELSE NULL END
  WHERE o.id = p_order_id;
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type, detail)
  VALUES (p_business_id, p_order_id, p_receiving_employee_id, 'received', jsonb_build_object('receipt_id', v_receipt));
  RETURN jsonb_build_object('id', v_receipt, 'replayed', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.save_purchase_order(p_business_id uuid, p_idempotency_key uuid, p_confirm boolean, p_supplier_id uuid, p_employee_id uuid, p_ordered_on date, p_lines jsonb, p_order_id uuid DEFAULT NULL::uuid, p_expected_version integer DEFAULT NULL::integer, p_expected_on date DEFAULT NULL::date, p_supplier_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_existing uuid;
  v_id uuid;
  v_status text;
  v_version integer;
  v_number text;
  v_creation uuid;
  v_last uuid;
  v_line jsonb;
  v_cost numeric;
  v_product uuid;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || coalesce(p_order_id::text, p_idempotency_key::text), 0));

  IF p_order_id IS NULL THEN
    SELECT id INTO v_existing FROM public.purchase_orders
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
    IF v_existing IS NOT NULL THEN
      RETURN jsonb_build_object('id', v_existing, 'replayed', true);
    END IF;
  ELSE
    SELECT id, status, version, order_number, idempotency_key, last_request_key
      INTO v_id, v_status, v_version, v_number, v_creation, v_last
    FROM public.purchase_orders
    WHERE id = p_order_id AND business_id = p_business_id
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
    IF v_last = p_idempotency_key OR v_creation = p_idempotency_key THEN
      RETURN jsonb_build_object('id', v_id, 'order_number', v_number, 'replayed', true);
    END IF;
    IF v_status IS DISTINCT FROM 'draft' THEN RAISE EXCEPTION 'order is not a draft'; END IF;
    IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
    IF EXISTS (
      SELECT 1 FROM public.purchase_order_lines
      WHERE purchase_order_id = v_id AND received_qty > 0
    ) THEN RAISE EXCEPTION 'order is not a draft'; END IF;
  END IF;

  IF p_supplier_id IS NULL OR p_employee_id IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = p_supplier_id AND business_id = p_business_id) THEN
    RAISE EXCEPTION 'supplier not found';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees WHERE id = p_employee_id AND business_id = p_business_id AND is_active) THEN
    RAISE EXCEPTION 'employee not found';
  END IF;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    IF coalesce((v_line->>'quantity')::int, 0) <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
    v_cost := NULLIF(v_line->>'agreed_unit_cost', '')::numeric;
    IF v_cost IS NOT NULL AND v_cost < 0 THEN RAISE EXCEPTION 'invalid cost'; END IF;
    IF p_confirm AND v_cost IS NULL THEN RAISE EXCEPTION 'unknown cost is not zero'; END IF;
    v_product := NULLIF(v_line->>'product_id', '')::uuid;
    IF v_product IS NOT NULL THEN
      IF NOT EXISTS (SELECT 1 FROM public.products WHERE id = v_product AND business_id = p_business_id) THEN
        RAISE EXCEPTION 'product not found';
      END IF;
    ELSIF coalesce(btrim(v_line->>'brand'), '') = ''
       OR coalesce(btrim(v_line->>'model'), '') = ''
       OR coalesce(btrim(v_line->>'size_label'), '') = ''
       OR coalesce(btrim(v_line->>'load_index'), '') = ''
       OR coalesce(btrim(v_line->>'speed_rating'), '') = '' THEN
      RAISE EXCEPTION 'new specification is incomplete';
    END IF;
  END LOOP;

  IF p_order_id IS NULL THEN
    IF p_confirm THEN
      PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    INSERT INTO public.purchase_orders (
      business_id, supplier_id, ordering_employee_id, ordered_on, expected_on, supplier_reference, notes,
      status, idempotency_key, last_request_key, version, confirmed_by, confirmed_at, order_number
    ) VALUES (
      p_business_id, p_supplier_id, p_employee_id, coalesce(p_ordered_on, CURRENT_DATE), p_expected_on,
      NULLIF(p_supplier_reference, ''), NULLIF(p_notes, ''),
      CASE WHEN p_confirm THEN 'awaiting_receipt' ELSE 'draft' END,
      p_idempotency_key, p_idempotency_key, 1,
      CASE WHEN p_confirm THEN auth.uid() ELSE NULL END,
      CASE WHEN p_confirm THEN now() ELSE NULL END, v_number
    ) RETURNING id INTO v_id;
  ELSE
    IF p_confirm AND v_number IS NULL THEN
      PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    UPDATE public.purchase_orders SET
      supplier_id = p_supplier_id,
      ordering_employee_id = p_employee_id,
      ordered_on = coalesce(p_ordered_on, ordered_on),
      expected_on = p_expected_on,
      supplier_reference = NULLIF(p_supplier_reference, ''),
      notes = NULLIF(p_notes, ''),
      status = CASE WHEN p_confirm THEN 'awaiting_receipt' ELSE 'draft' END,
      order_number = v_number,
      version = version + 1,
      last_request_key = p_idempotency_key,
      updated_at = now(),
      confirmed_by = CASE WHEN p_confirm THEN auth.uid() ELSE confirmed_by END,
      confirmed_at = CASE WHEN p_confirm THEN now() ELSE confirmed_at END
    WHERE id = v_id;
    DELETE FROM public.purchase_order_lines WHERE purchase_order_id = v_id AND business_id = p_business_id;
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    INSERT INTO public.purchase_order_lines (
      business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
      supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
    ) VALUES (
      p_business_id, v_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
      v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
      NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
      (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
    );
  END LOOP;
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type)
  VALUES (
    p_business_id, v_id, p_employee_id,
    CASE
      WHEN p_order_id IS NOT NULL AND p_confirm THEN 'draft_confirmed'
      WHEN p_order_id IS NOT NULL THEN 'draft_updated'
      WHEN p_confirm THEN 'confirmed'
      ELSE 'draft'
    END
  );
  RETURN jsonb_build_object('id', v_id, 'order_number', v_number, 'replayed', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.set_product_purchase_cost(p_business_id uuid, p_product_id uuid, p_cost numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_quantity integer;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL OR p_cost IS NULL OR p_cost < 0 THEN
    RAISE EXCEPTION 'explicit purchase cost is required';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  UPDATE public.products
  SET cost = p_cost, updated_at = now()
  WHERE id = p_product_id AND business_id = p_business_id
  RETURNING quantity INTO v_quantity;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found';
  END IF;
  RETURN jsonb_build_object('product_id', p_product_id, 'cost', p_cost, 'quantity', v_quantity);
END;
$function$;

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
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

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
$function$;

CREATE OR REPLACE FUNCTION public.archive_product(p_product_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.products%ROWTYPE;
  v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF v_reason IS NOT NULL AND length(v_reason) > 200 THEN
    RAISE EXCEPTION 'archive reason is too long' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row
  FROM public.products
  WHERE id = p_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;
  PERFORM public.manager_require_session(v_row.business_id);
  IF public.is_active_business_actor(v_row.business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(v_row.business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.archived_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'product_id', v_row.id,
      'business_id', v_row.business_id,
      'archived_at', v_row.archived_at,
      'quantity', v_row.quantity,
      'quantity_written_off', false,
      'replayed', true
    );
  END IF;

  IF v_row.quantity > 0 THEN
    RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם מלאי רשום. יש לאפס את הכמות דרך התאמת מלאי או החזרה לספק לפני הארכיון.'
      USING ERRCODE = '23514';
  END IF;
  IF v_row.quantity < 0 THEN
    RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם כמות שלילית. יש ליישב את הכמות דרך התאמת מלאי לפני הארכיון.'
      USING ERRCODE = '23514';
  END IF;

  IF to_regclass('public.purchase_order_lines') IS NOT NULL
     AND to_regclass('public.purchase_orders') IS NOT NULL THEN
    PERFORM l.id
    FROM public.purchase_order_lines l
    JOIN public.purchase_orders o
      ON o.id = l.purchase_order_id
     AND o.business_id = l.business_id
    WHERE l.business_id = v_row.business_id
      AND l.product_id = v_row.id
      AND o.status IN ('awaiting_receipt', 'partially_received')
    FOR UPDATE OF l;
    IF EXISTS (
      SELECT 1
      FROM public.purchase_order_lines l
      JOIN public.purchase_orders o
        ON o.id = l.purchase_order_id
       AND o.business_id = l.business_id
      WHERE l.business_id = v_row.business_id
        AND l.product_id = v_row.id
        AND l.received_qty < l.ordered_qty
        AND o.status IN ('awaiting_receipt', 'partially_received')
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם יתרת הזמנת רכש פתוחה. יש להשלים או לבטל את ההזמנה לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF to_regclass('public.import_order_items') IS NOT NULL THEN
    PERFORM i.id
    FROM public.import_order_items i
    WHERE i.business_id = v_row.business_id
      AND i.product_id = v_row.id
      AND i.item_status NOT IN ('cancelled', 'received')
    FOR UPDATE;
    IF EXISTS (
      SELECT 1
      FROM public.import_order_items i
      WHERE i.business_id = v_row.business_id
        AND i.product_id = v_row.id
        AND i.item_status NOT IN ('cancelled', 'received')
        AND i.ordered_quantity - i.received_quantity - COALESCE(i.not_arriving_quantity, 0) > 0
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם יתרת הזמנת יבוא פתוחה. יש להשלים או לבטל את ההזמנה לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF to_regclass('public.inventory_reservations') IS NOT NULL THEN
    IF (
      SELECT count(*) FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'inventory_reservations'
        AND (
          (column_name = 'business_id' AND data_type = 'uuid')
          OR (column_name = 'product_id' AND data_type = 'uuid')
          OR (column_name = 'remaining_quantity' AND data_type = 'integer')
        )
    ) IS DISTINCT FROM 3 THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר כי תשתית השריונים אינה שלמה.'
        USING ERRCODE = '55000';
    END IF;
    PERFORM r.ctid
    FROM public.inventory_reservations r
    WHERE r.business_id = v_row.business_id
      AND r.product_id = v_row.id
    FOR UPDATE;
    IF EXISTS (
      SELECT 1 FROM public.inventory_reservations r
      WHERE r.business_id = v_row.business_id
        AND r.product_id = v_row.id
        AND r.remaining_quantity > 0
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם שריון מלאי פתוח. יש לשחרר את השריון לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  UPDATE public.products
  SET archived_at = now(),
      archived_by = auth.uid(),
      archive_reason = v_reason,
      updated_at = now()
  WHERE id = v_row.id
    AND business_id = v_row.business_id
  RETURNING * INTO v_row;

  RETURN jsonb_build_object(
    'product_id', v_row.id,
    'business_id', v_row.business_id,
    'archived_at', v_row.archived_at,
    'quantity', v_row.quantity,
    'quantity_written_off', false,
    'replayed', false
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.reactivate_product(p_product_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.products%ROWTYPE;
  v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF v_reason IS NOT NULL AND length(v_reason) > 200 THEN
    RAISE EXCEPTION 'reactivation reason is too long' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row
  FROM public.products
  WHERE id = p_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;
  PERFORM public.manager_require_session(v_row.business_id);
  IF public.is_active_business_actor(v_row.business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(v_row.business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.archived_at IS NULL THEN
    RETURN jsonb_build_object(
      'product_id', v_row.id,
      'business_id', v_row.business_id,
      'quantity', v_row.quantity,
      'replayed', true
    );
  END IF;

  IF v_row.barcode IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.products other
    WHERE other.barcode = v_row.barcode
      AND other.id <> v_row.id
      AND other.archived_at IS NULL
  ) THEN
    RAISE EXCEPTION 'לא ניתן להחזיר לפעילות כי ברקוד זה כבר משויך למוצר פעיל. לא בוצע מיזוג ולא שונה הברקוד.'
      USING ERRCODE = '23505';
  END IF;

  PERFORM set_config('mlaiko.reactivation_reason', COALESCE(v_reason, ''), true);
  UPDATE public.products
  SET archived_at = NULL,
      archived_by = NULL,
      archive_reason = NULL,
      updated_at = now()
  WHERE id = v_row.id
    AND business_id = v_row.business_id
    AND archived_at IS NOT NULL
  RETURNING * INTO v_row;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'product_id', p_product_id,
      'replayed', true
    );
  END IF;

  RETURN jsonb_build_object(
    'product_id', v_row.id,
    'business_id', v_row.business_id,
    'quantity', v_row.quantity,
    'barcode', v_row.barcode,
    'cost', v_row.cost,
    'supplier_id', v_row.supplier_id,
    'replayed', false
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.reverse_inventory_action(p_action_id uuid, p_reactivate boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_action RECORD;
  v_user UUID := auth.uid();
  v_is_member BOOLEAN;
  v_is_admin BOOLEAN;
  v_before INTEGER;
  v_archived timestamptz;
  v_new_qty INTEGER;
  v_reversal_id UUID;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT * INTO v_action FROM public.inventory_actions WHERE id = p_action_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Action not found';
  END IF;
  PERFORM public.manager_require_session(v_action.business_id);

  IF v_action.is_reversal THEN
    RAISE EXCEPTION 'Cannot reverse a reversal';
  END IF;
  IF v_action.reversed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Action already reversed';
  END IF;
  IF v_action.action_type NOT IN ('remove','sale') THEN
    RAISE EXCEPTION 'Only sales/removals can be reversed via this action';
  END IF;
  IF now() - v_action.timestamp > interval '10 minutes' THEN
    RAISE EXCEPTION 'Undo window (10 minutes) has expired';
  END IF;

  -- Membership is the business boundary. A global has_role(admin) grant does
  -- not reverse another business. A revoked business_users row blocks the
  -- original actor as well. A user who is only in user_businesses, or an
  -- approved member, can still reverse their own action. An approved
  -- owner or admin of this business can reverse another member's action.
  SELECT (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = v_action.business_id AND b.owner_id = v_user
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users bu
      WHERE bu.business_id = v_action.business_id
        AND bu.user_id = v_user
        AND bu.status = 'approved'
    )
    OR (
      EXISTS (
        SELECT 1 FROM public.user_businesses ub
        WHERE ub.business_id = v_action.business_id AND ub.user_id = v_user
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.business_users bu
        WHERE bu.business_id = v_action.business_id
          AND bu.user_id = v_user
          AND bu.status IS DISTINCT FROM 'approved'
      )
    )
  ) INTO v_is_member;

  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = v_action.business_id AND b.owner_id = v_user
  ) OR EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = v_action.business_id
      AND bu.user_id = v_user
      AND bu.status = 'approved'
      AND bu.role IN ('owner', 'admin')
  ) INTO v_is_admin;

  IF v_is_member IS DISTINCT FROM true
     OR (v_action.user_id IS DISTINCT FROM v_user AND v_is_admin IS DISTINCT FROM true) THEN
    RAISE EXCEPTION 'Not authorized to reverse this action';
  END IF;

  SELECT quantity, archived_at INTO v_before, v_archived
  FROM public.products
  WHERE id = v_action.product_id AND business_id = v_action.business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found';
  END IF;
  IF v_archived IS NOT NULL AND (-v_action.quantity_changed) IS DISTINCT FROM 0 THEN
    IF NOT COALESCE(p_reactivate, false) THEN
      RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
        USING ERRCODE = 'P0001';
    END IF;
    PERFORM public.reactivate_product(v_action.product_id, 'החזרה לפעילות לצורך ביטול מכירה');
  END IF;
  v_new_qty := v_before - v_action.quantity_changed;

  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed,
    currency, sale_total_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent,
    cost_snapshot_ils, notes, timestamp,
    is_reversal, reverses_action_id, quantity_before, quantity_after, reference_meta
  ) VALUES (
    v_action.business_id, v_user, v_action.product_id, v_action.action_type,
    -v_action.quantity_changed,
    v_action.currency, v_action.sale_total_ils, v_action.sale_unit_ils, v_action.list_unit_ils,
    v_action.discount_ils, v_action.discount_percent, v_action.cost_snapshot_ils,
    'ביטול פעולה', now(),
    true, v_action.id, v_before, v_new_qty,
    jsonb_build_object('stock_before', v_before, 'stock_after', v_new_qty)
  )
  RETURNING id INTO v_reversal_id;

  UPDATE public.products
    SET quantity = v_new_qty,
        updated_at = now()
    WHERE id = v_action.product_id AND business_id = v_action.business_id;

  UPDATE public.inventory_actions
    SET reversed_at = now(), reversed_by = v_user
    WHERE id = v_action.id;

  RETURN jsonb_build_object(
    'success', true,
    'reversal_id', v_reversal_id,
    'action_id', v_action.id,
    'new_quantity', v_new_qty
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.import_receipt_confirm(p_receipt_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_receipt public.import_receipts;
  v_order public.import_orders;
  v_line record;
  v_unit_cost numeric;
  v_action jsonb;
  v_lines integer := 0;
  v_units integer := 0;
  v_shortages integer := 0;
  v_overages integer := 0;
  v_prod_bid uuid;
  v_open boolean;
  v_new_received integer;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  -- lock the receipt: serialises concurrent confirmations / double clicks
  SELECT * INTO v_receipt FROM public.import_receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Receipt not found';
  END IF;
  IF NOT public.can_manage_business_imports(v_receipt.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_receipt.business_id);
  IF v_receipt.status <> 'draft' THEN
    RAISE EXCEPTION 'הקליטה כבר אושרה או בוטלה (%) — לא ניתן לאשר פעמיים', v_receipt.status
      USING ERRCODE = '55000';
  END IF;

  SELECT * INTO v_order FROM public.import_orders
  WHERE id = v_receipt.import_order_id AND business_id = v_receipt.business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Import order does not match the receipt tenant';
  END IF;
  IF v_order.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Import order is closed';
  END IF;

  FOR v_line IN
    SELECT ri.id,
           ri.import_order_item_id,
           ri.received_quantity,
           oi.product_id AS item_product_id,
           oi.ordered_quantity,
           oi.received_quantity AS prev_received,
           oi.not_arriving_quantity,
           oi.expected_unit_cost_ils,
           oi.supplier_unit_cost,
           oi.product_description
    FROM public.import_receipt_items ri
    JOIN public.import_order_items oi ON oi.id = ri.import_order_item_id
    WHERE ri.import_receipt_id = p_receipt_id
      AND ri.received_quantity > 0
    ORDER BY ri.id
    FOR UPDATE OF ri, oi
  LOOP
    IF v_line.item_product_id IS NULL THEN
      RAISE EXCEPTION 'הפריט "%" אינו מקושר למוצר במלאי — יש לקשר או ליצור מוצר לפני אישור',
        v_line.product_description;
    END IF;

    SELECT business_id INTO v_prod_bid FROM public.products WHERE id = v_line.item_product_id;
    IF v_prod_bid IS DISTINCT FROM v_receipt.business_id THEN
      RAISE EXCEPTION 'Product belongs to a different business';
    END IF;

    -- Provisional GOODS cost only. Import overheads are NOT capitalised here;
    -- the final landed cost adjustment happens at Phase 3 order closure.
    v_unit_cost := COALESCE(
      v_line.expected_unit_cost_ils,
      v_line.supplier_unit_cost * COALESCE(v_order.working_exchange_rate_to_ils, 1)
    );

    v_action := public.execute_inventory_transaction(
      p_business_id      => v_receipt.business_id,
      p_user_id          => v_caller,
      p_product_id       => v_line.item_product_id,
      p_action_type      => 'add',
      p_quantity_changed => v_line.received_quantity,
      p_purchase_unit_ils  => v_unit_cost,
      p_purchase_total_ils => v_unit_cost * v_line.received_quantity,
      p_supplier_id      => v_order.supplier_id,
      p_notes            => 'קליטת יבוא ' || v_order.import_number || ' · ' || v_receipt.receipt_number,
      p_source           => 'import_receiving',
      p_reference_type   => 'import_receipt_item',
      p_reference_id     => v_line.id,
      p_reference_meta   => jsonb_build_object(
        'import_order_id', v_order.id,
        'import_number', v_order.import_number,
        'import_receipt_id', v_receipt.id,
        'receipt_number', v_receipt.receipt_number,
        'import_order_item_id', v_line.import_order_item_id
      )
    );

    UPDATE public.import_receipt_items
    SET inventory_action_id = (v_action->>'action_id')::uuid,
        product_id = v_line.item_product_id,
        applied_at = now(),
        updated_at = now()
    WHERE id = v_line.id;

    v_new_received := v_line.prev_received + v_line.received_quantity;

    UPDATE public.import_order_items
    SET received_quantity = v_new_received,
        item_status = CASE
          WHEN v_new_received + not_arriving_quantity >= ordered_quantity THEN 'received'
          ELSE 'partially_received' END,
        updated_at = now()
    WHERE id = v_line.import_order_item_id;

    v_lines := v_lines + 1;
    v_units := v_units + v_line.received_quantity;

    IF v_new_received > v_line.ordered_quantity THEN
      v_overages := v_overages + 1;
      INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
      VALUES (v_order.id, v_order.business_id, 'receipt_overage_recorded', v_caller,
              jsonb_build_object('receipt_id', v_receipt.id,
                                 'import_order_item_id', v_line.import_order_item_id,
                                 'ordered', v_line.ordered_quantity,
                                 'received_total', v_new_received,
                                 'overage', v_new_received - v_line.ordered_quantity));
    ELSIF v_new_received + v_line.not_arriving_quantity < v_line.ordered_quantity THEN
      v_shortages := v_shortages + 1;
      INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
      VALUES (v_order.id, v_order.business_id, 'receipt_shortage_recorded', v_caller,
              jsonb_build_object('receipt_id', v_receipt.id,
                                 'import_order_item_id', v_line.import_order_item_id,
                                 'ordered', v_line.ordered_quantity,
                                 'received_total', v_new_received,
                                 'shortage', v_line.ordered_quantity - v_new_received - v_line.not_arriving_quantity));
    END IF;
  END LOOP;

  IF v_lines = 0 THEN
    RAISE EXCEPTION 'אין כמויות לקליטה — יש להזין לפחות שורה אחת';
  END IF;

  UPDATE public.import_receipts
  SET status = 'confirmed', confirmed_at = now(), confirmed_by = v_caller, updated_at = now()
  WHERE id = p_receipt_id;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (v_order.id, v_order.business_id, 'receipt_confirmed', v_caller,
          jsonb_build_object('receipt_id', v_receipt.id,
                             'receipt_number', v_receipt.receipt_number,
                             'lines', v_lines, 'units', v_units,
                             'shortage_lines', v_shortages, 'overage_lines', v_overages));

  SELECT EXISTS (
    SELECT 1 FROM public.import_order_items
    WHERE import_order_id = v_order.id
      AND item_status <> 'cancelled'
      AND GREATEST(ordered_quantity - received_quantity - not_arriving_quantity, 0) > 0
  ) INTO v_open;

  UPDATE public.import_orders
  SET status = CASE WHEN v_open THEN 'receiving' ELSE 'received_pending_costs' END,
      updated_at = now()
  WHERE id = v_order.id AND status NOT IN ('completed', 'cancelled');

  RETURN jsonb_build_object('success', true, 'receipt_id', v_receipt.id,
                            'lines', v_lines, 'units', v_units,
                            'order_status', CASE WHEN v_open THEN 'receiving' ELSE 'received_pending_costs' END);
END;
$function$;

CREATE OR REPLACE FUNCTION public.import_receipt_correct(p_receipt_item_id uuid, p_quantity_delta integer, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_ri record;
  v_receipt public.import_receipts;
  v_order public.import_orders;
  v_unit_cost numeric;
  v_action jsonb;
  v_correction_id uuid;
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  IF p_quantity_delta = 0 THEN RAISE EXCEPTION 'Correction quantity must not be zero'; END IF;
  IF COALESCE(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'Correction reason is required'; END IF;

  SELECT ri.*, oi.product_id AS item_product_id, oi.ordered_quantity,
         oi.received_quantity AS item_received, oi.not_arriving_quantity,
         oi.expected_unit_cost_ils, oi.supplier_unit_cost
  INTO v_ri
  FROM public.import_receipt_items ri
  JOIN public.import_order_items oi ON oi.id = ri.import_order_item_id
  WHERE ri.id = p_receipt_item_id
  FOR UPDATE OF ri, oi;
  IF NOT FOUND THEN RAISE EXCEPTION 'Receipt line not found'; END IF;

  SELECT * INTO v_receipt FROM public.import_receipts WHERE id = v_ri.import_receipt_id FOR UPDATE;
  IF NOT public.can_manage_business_imports(v_receipt.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_receipt.business_id);
  IF v_receipt.status <> 'confirmed' THEN
    RAISE EXCEPTION 'Only confirmed receipts can be corrected';
  END IF;

  SELECT * INTO v_order FROM public.import_orders WHERE id = v_receipt.import_order_id FOR UPDATE;

  IF v_ri.item_product_id IS NULL THEN RAISE EXCEPTION 'Receipt line is not linked to a product'; END IF;
  IF v_ri.item_received + p_quantity_delta < 0 THEN
    RAISE EXCEPTION 'Correction would make the received quantity negative';
  END IF;

  v_unit_cost := COALESCE(
    v_ri.expected_unit_cost_ils,
    v_ri.supplier_unit_cost * COALESCE(v_order.working_exchange_rate_to_ils, 1)
  );

  IF p_quantity_delta > 0 THEN
    v_action := public.execute_inventory_transaction(
      p_business_id => v_receipt.business_id, p_user_id => v_caller,
      p_product_id => v_ri.item_product_id, p_action_type => 'add',
      p_quantity_changed => p_quantity_delta,
      p_purchase_unit_ils => v_unit_cost,
      p_purchase_total_ils => v_unit_cost * p_quantity_delta,
      p_supplier_id => v_order.supplier_id,
      p_notes => 'תיקון קליטת יבוא ' || v_receipt.receipt_number || ' · ' || p_reason,
      p_source => 'import_receiving_correction',
      p_reference_type => 'import_receipt_item',
      p_reference_id => v_ri.id,
      p_reference_meta => jsonb_build_object('import_order_id', v_order.id,
        'import_number', v_order.import_number, 'import_receipt_id', v_receipt.id,
        'receipt_number', v_receipt.receipt_number, 'reason', p_reason)
    );
  ELSE
    -- financially neutral reduction: never recorded as a sale
    v_action := public.execute_inventory_transaction(
      p_business_id => v_receipt.business_id, p_user_id => v_caller,
      p_product_id => v_ri.item_product_id, p_action_type => 'adjust',
      p_quantity_changed => p_quantity_delta,
      p_notes => 'תיקון קליטת יבוא ' || v_receipt.receipt_number || ' · ' || p_reason,
      p_source => 'import_receiving_correction',
      p_reference_type => 'import_receipt_item',
      p_reference_id => v_ri.id,
      p_reference_meta => jsonb_build_object('import_order_id', v_order.id,
        'import_number', v_order.import_number, 'import_receipt_id', v_receipt.id,
        'receipt_number', v_receipt.receipt_number, 'reason', p_reason)
    );
  END IF;

  INSERT INTO public.import_receipt_corrections
    (business_id, import_order_id, import_receipt_id, import_receipt_item_id,
     product_id, quantity_delta, reason, inventory_action_id, created_by)
  VALUES (v_receipt.business_id, v_order.id, v_receipt.id, v_ri.id,
          v_ri.item_product_id, p_quantity_delta, p_reason,
          (v_action->>'action_id')::uuid, v_caller)
  RETURNING id INTO v_correction_id;

  UPDATE public.import_order_items
  SET received_quantity = v_ri.item_received + p_quantity_delta,
      item_status = CASE
        WHEN v_ri.item_received + p_quantity_delta + not_arriving_quantity >= ordered_quantity THEN 'received'
        WHEN v_ri.item_received + p_quantity_delta > 0 THEN 'partially_received'
        ELSE 'pending' END,
      updated_at = now()
  WHERE id = v_ri.import_order_item_id;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (v_order.id, v_order.business_id, 'receipt_corrected', v_caller,
          jsonb_build_object('receipt_id', v_receipt.id, 'receipt_item_id', v_ri.id,
                             'delta', p_quantity_delta, 'reason', p_reason,
                             'correction_id', v_correction_id));

  RETURN jsonb_build_object('success', true, 'correction_id', v_correction_id,
                            'inventory_action_id', v_action->>'action_id');
END;
$function$;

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
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(v_business) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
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
$function$;

CREATE OR REPLACE FUNCTION public.import_order_cost_summary(p_import_order_id uuid)
 RETURNS TABLE(lines integer, finalized_lines integer, estimated_total_ils numeric, final_total_ils numeric, effective_total_ils numeric, variance_ils numeric, variance_percent numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_business uuid;
BEGIN
  SELECT o.business_id INTO v_business FROM public.import_orders o WHERE o.id = p_import_order_id;
  IF v_business IS NULL OR NOT public.can_manage_business_imports(v_business, auth.uid()) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(v_business) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH c AS (
    SELECT * FROM public.import_costs WHERE import_order_id = p_import_order_id
  ), t AS (
    SELECT count(*)::int AS lines,
           count(*) FILTER (WHERE final_amount IS NOT NULL)::int AS finalized_lines,
           COALESCE(sum(amount_ils), 0) AS est_total,
           COALESCE(sum(final_amount_ils), 0) AS fin_total,
           COALESCE(sum(effective_amount_ils), 0) AS eff_total
    FROM c
  )
  SELECT t.lines, t.finalized_lines, t.est_total, t.fin_total, t.eff_total,
         round(t.eff_total - t.est_total, 2),
         CASE WHEN t.est_total = 0 THEN NULL
              ELSE round((t.eff_total - t.est_total) / t.est_total * 100, 2) END
  FROM t;
END;
$function$;


-- Direct browser writes fail closed. SECURITY DEFINER owners continue to write.
CREATE OR REPLACE FUNCTION public.manager_reject_browser_write()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.manager_reject_browser_write() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS manager_products_browser_write ON public.products;
CREATE TRIGGER manager_products_browser_write
  BEFORE INSERT OR UPDATE OR DELETE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.manager_reject_browser_write();

DROP TRIGGER IF EXISTS manager_inventory_actions_browser_write ON public.inventory_actions;
CREATE TRIGGER manager_inventory_actions_browser_write
  BEFORE INSERT OR UPDATE OR DELETE ON public.inventory_actions
  FOR EACH ROW EXECUTE FUNCTION public.manager_reject_browser_write();

-- Cost and financial columns are not a browser SELECT contract.
-- Table-level SELECT is independent of column REVOKE, so browser roles lose
-- table SELECT and regain SELECT only on the remaining columns.
CREATE OR REPLACE FUNCTION pg_temp.restrict_browser_select(p_rel regclass, p_roles text[], p_hidden text[])
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_cols text;
  v_role text;
BEGIN
  SELECT string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum)
    INTO v_cols
  FROM pg_attribute a
  WHERE a.attrelid = p_rel
    AND a.attnum > 0
    AND NOT a.attisdropped
    AND NOT (a.attname = ANY (p_hidden));
  IF v_cols IS NULL THEN
    RAISE EXCEPTION 'no selectable columns remain on %', p_rel;
  END IF;
  FOREACH v_role IN ARRAY p_roles LOOP
    EXECUTE format('REVOKE SELECT ON TABLE %s FROM %I', p_rel, v_role);
    EXECUTE format('GRANT SELECT (%s) ON TABLE %s TO %I', v_cols, p_rel, v_role);
  END LOOP;
END;
$$;

SELECT pg_temp.restrict_browser_select('public.products', ARRAY['anon', 'authenticated'], ARRAY['cost']);
REVOKE UPDATE (cost, price, name, barcode) ON public.products FROM anon, authenticated;
SELECT pg_temp.restrict_browser_select('public.inventory_actions', ARRAY['anon', 'authenticated'], ARRAY['cost_snapshot_ils', 'purchase_unit_ils', 'purchase_total_ils']);
SELECT pg_temp.restrict_browser_select('public.sale_lines', ARRAY['authenticated'], ARRAY['unit_cost_ils', 'line_cost_ex_vat_ils']);
SELECT pg_temp.restrict_browser_select('public.sale_transactions', ARRAY['authenticated'], ARRAY['known_cost_ex_vat_ils']);
SELECT pg_temp.restrict_browser_select('public.sales_cycles', ARRAY['anon', 'authenticated'], ARRAY['total_cost', 'profit']);

DROP POLICY IF EXISTS product_cost_events_select_member ON public.product_cost_events;
CREATE POLICY product_cost_events_select_manager
  ON public.product_cost_events
  FOR SELECT
  TO authenticated
  USING (public.manager_session_is_valid(business_id));

DROP POLICY IF EXISTS purchase_orders_read ON public.purchase_orders;
CREATE POLICY purchase_orders_read_manager
  ON public.purchase_orders
  FOR SELECT
  TO authenticated
  USING (public.is_business_member(business_id, auth.uid()) AND public.manager_session_is_valid(business_id));

DROP POLICY IF EXISTS purchase_order_lines_read ON public.purchase_order_lines;
CREATE POLICY purchase_order_lines_read_manager
  ON public.purchase_order_lines
  FOR SELECT
  TO authenticated
  USING (public.is_business_member(business_id, auth.uid()) AND public.manager_session_is_valid(business_id));

DROP POLICY IF EXISTS purchase_receipts_read ON public.purchase_receipts;
CREATE POLICY purchase_receipts_read_manager
  ON public.purchase_receipts
  FOR SELECT
  TO authenticated
  USING (public.is_business_member(business_id, auth.uid()) AND public.manager_session_is_valid(business_id));

DROP POLICY IF EXISTS purchase_receipt_lines_read ON public.purchase_receipt_lines;
CREATE POLICY purchase_receipt_lines_read_manager
  ON public.purchase_receipt_lines
  FOR SELECT
  TO authenticated
  USING (public.is_business_member(business_id, auth.uid()) AND public.manager_session_is_valid(business_id));

DROP POLICY IF EXISTS "Business owners can view their api keys" ON public.api_keys;
DROP POLICY IF EXISTS "Business owners can create api keys" ON public.api_keys;
DROP POLICY IF EXISTS "Business owners can update (revoke) their api keys" ON public.api_keys;
DROP POLICY IF EXISTS "Business owners can delete their api keys" ON public.api_keys;
CREATE POLICY api_keys_select_manager
  ON public.api_keys FOR SELECT TO authenticated
  USING (
    (
      EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = api_keys.business_id AND b.owner_id = auth.uid())
      OR public.has_role_or_higher('admin'::user_role)
    )
    AND (
      public.has_role_or_higher('admin'::user_role)
      OR public.manager_session_is_valid(business_id)
    )
  );
CREATE POLICY api_keys_insert_manager
  ON public.api_keys FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = api_keys.business_id AND b.owner_id = auth.uid())
    AND public.manager_session_is_valid(business_id)
  );
CREATE POLICY api_keys_update_manager
  ON public.api_keys FOR UPDATE TO authenticated
  USING (
    (
      EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = api_keys.business_id AND b.owner_id = auth.uid())
      OR public.has_role_or_higher('admin'::user_role)
    )
    AND (
      public.has_role_or_higher('admin'::user_role)
      OR public.manager_session_is_valid(business_id)
    )
  );
CREATE POLICY api_keys_delete_manager
  ON public.api_keys FOR DELETE TO authenticated
  USING (
    (
      EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = api_keys.business_id AND b.owner_id = auth.uid())
      OR public.has_role_or_higher('admin'::user_role)
    )
    AND (
      public.has_role_or_higher('admin'::user_role)
      OR public.manager_session_is_valid(business_id)
    )
  );

CREATE OR REPLACE FUNCTION public.save_purchase_order_batch(p_business_id uuid, p_idempotency_key uuid, p_confirm boolean, p_employee_id uuid, p_ordered_on date, p_expected_on date, p_notes text, p_supplier_reference text, p_groups jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_group jsonb;
  v_line jsonb;
  v_supplier uuid;
  v_key uuid;
  v_found int;
  v_expected int;
  v_id uuid;
  v_number text;
  v_ids jsonb := '[]'::jsonb;
  v_cost numeric;
  v_product uuid;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_employee_id IS NULL OR jsonb_typeof(p_groups) IS DISTINCT FROM 'array' OR jsonb_array_length(p_groups) = 0 THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees WHERE id = p_employee_id AND business_id = p_business_id AND is_active) THEN
    RAISE EXCEPTION 'employee not found';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-batch:' || p_idempotency_key::text, 0));
  SELECT count(*) INTO v_expected FROM jsonb_array_elements(p_groups);
  SELECT count(*) INTO v_found
  FROM jsonb_array_elements(p_groups) AS grp
  JOIN public.purchase_orders po
    ON po.business_id = p_business_id
   AND po.idempotency_key = public.purchase_order_batch_key(p_idempotency_key, (grp.value->>'supplier_id')::uuid);
  IF v_found = v_expected THEN
    RETURN jsonb_build_object('replayed', true, 'idempotency_key', p_idempotency_key);
  END IF;
  IF v_found > 0 THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF p_confirm THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    v_supplier := (v_group->>'supplier_id')::uuid;
    IF v_supplier IS NULL OR NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = v_supplier AND business_id = p_business_id) THEN
      RAISE EXCEPTION 'supplier not found';
    END IF;
    IF jsonb_typeof(v_group->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(v_group->'lines') = 0 THEN
      RAISE EXCEPTION 'order is incomplete';
    END IF;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      IF coalesce((v_line->>'quantity')::int, 0) <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
      v_cost := NULLIF(v_line->>'agreed_unit_cost', '')::numeric;
      IF v_cost IS NOT NULL AND v_cost < 0 THEN RAISE EXCEPTION 'invalid cost'; END IF;
      IF p_confirm AND v_cost IS NULL THEN RAISE EXCEPTION 'unknown cost is not zero'; END IF;
      IF nullif(v_line->>'supplier_id', '') IS NOT NULL AND (v_line->>'supplier_id')::uuid IS DISTINCT FROM v_supplier THEN
        RAISE EXCEPTION 'line supplier mismatch';
      END IF;
      v_product := NULLIF(v_line->>'product_id', '')::uuid;
      IF v_product IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.products WHERE id = v_product AND business_id = p_business_id) THEN
        RAISE EXCEPTION 'product not found';
      END IF;
    END LOOP;
    v_number := NULL;
    IF p_confirm THEN
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    v_key := public.purchase_order_batch_key(p_idempotency_key, v_supplier);
    INSERT INTO public.purchase_orders (
      business_id, supplier_id, ordering_employee_id, ordered_on, expected_on, supplier_reference, notes,
      status, idempotency_key, last_request_key, version, confirmed_by, confirmed_at, order_number
    ) VALUES (
      p_business_id, v_supplier, p_employee_id, coalesce(p_ordered_on, CURRENT_DATE), p_expected_on,
      NULLIF(p_supplier_reference, ''), NULLIF(p_notes, ''),
      CASE WHEN p_confirm THEN 'awaiting_receipt' ELSE 'draft' END,
      v_key, p_idempotency_key, 1,
      CASE WHEN p_confirm THEN auth.uid() ELSE NULL END,
      CASE WHEN p_confirm THEN now() ELSE NULL END, v_number
    ) RETURNING id INTO v_id;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      INSERT INTO public.purchase_order_lines (
        business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
        supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
      ) VALUES (
        p_business_id, v_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
        v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
        NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
        (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
      );
    END LOOP;
    INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
    VALUES (p_business_id, v_id, v_number, v_key, 'batch', auth.uid(), NULL, jsonb_build_object('supplier_id', v_supplier, 'group', v_group));
    INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type, detail)
    VALUES (p_business_id, v_id, p_employee_id, CASE WHEN p_confirm THEN 'confirmed' ELSE 'draft' END, jsonb_build_object('batch', p_idempotency_key));
    v_ids := v_ids || jsonb_build_array(jsonb_build_object('id', v_id, 'order_number', v_number, 'supplier_id', v_supplier));
  END LOOP;
  RETURN jsonb_build_object('replayed', false, 'orders', v_ids);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.revise_purchase_order(p_business_id uuid, p_order_id uuid, p_expected_version integer, p_idempotency_key uuid, p_employee_id uuid, p_expected_on date, p_notes text, p_reason text, p_groups jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_version integer;
  v_supplier uuid;
  v_number text;
  v_last uuid;
  v_group jsonb;
  v_line jsonb;
  v_kept jsonb;
  v_id uuid;
  v_line_id uuid;
  v_received integer;
  v_cost numeric;
  v_product uuid;
  v_reserved integer;
  v_physical integer;
  v_incoming integer;
  v_payload_incoming integer;
  v_current_incoming integer;
  v_any_received boolean;
  v_still_open boolean;
  v_new_number text;
  v_reservation_state text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'reason required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || p_order_id::text, 0));
  SELECT status, version, supplier_id, order_number, last_request_key
    INTO v_status, v_version, v_supplier, v_number, v_last
  FROM public.purchase_orders
  WHERE id = p_order_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_last = p_idempotency_key THEN
    RETURN jsonb_build_object('replayed', true, 'id', p_order_id, 'order_number', v_number);
  END IF;
  IF v_status NOT IN ('draft', 'awaiting_receipt', 'partially_received') THEN
    RAISE EXCEPTION 'order cannot be edited';
  END IF;
  IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF jsonb_typeof(p_groups) IS DISTINCT FROM 'array' OR jsonb_array_length(p_groups) = 0 THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF (
    SELECT count(*) FROM jsonb_array_elements(p_groups)
  ) IS DISTINCT FROM (
    SELECT count(DISTINCT value->>'supplier_id') FROM jsonb_array_elements(p_groups)
  ) THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF p_employee_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.employees
    WHERE id = p_employee_id AND business_id = p_business_id AND is_active
  ) THEN
    RAISE EXCEPTION 'employee not found';
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    IF NULLIF(v_group->>'supplier_id', '') IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.suppliers
      WHERE id = (v_group->>'supplier_id')::uuid AND business_id = p_business_id
    ) THEN
      RAISE EXCEPTION 'supplier not found';
    END IF;
    IF jsonb_typeof(v_group->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(v_group->'lines') = 0 THEN
      RAISE EXCEPTION 'order is incomplete';
    END IF;
  END LOOP;
  IF (
    SELECT count(*)
    FROM jsonb_array_elements(p_groups) AS grp,
         jsonb_array_elements(grp.value->'lines') AS line_item(value)
    WHERE NULLIF(line_item.value->>'line_id', '') IS NOT NULL
  ) IS DISTINCT FROM (
    SELECT count(DISTINCT NULLIF(line_item.value->>'line_id', ''))
    FROM jsonb_array_elements(p_groups) AS grp,
         jsonb_array_elements(grp.value->'lines') AS line_item(value)
    WHERE NULLIF(line_item.value->>'line_id', '') IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      v_line_id := NULLIF(v_line->>'line_id', '')::uuid;
      IF coalesce((v_line->>'quantity')::int, 0) <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
      v_cost := NULLIF(v_line->>'agreed_unit_cost', '')::numeric;
      IF v_cost IS NOT NULL AND v_cost < 0 THEN RAISE EXCEPTION 'invalid cost'; END IF;
      IF NULLIF(v_line->>'supplier_id', '') IS NOT NULL
         AND (v_line->>'supplier_id')::uuid IS DISTINCT FROM (v_group->>'supplier_id')::uuid THEN
        RAISE EXCEPTION 'line supplier mismatch';
      END IF;
      v_product := NULLIF(v_line->>'product_id', '')::uuid;
      IF v_product IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.products WHERE id = v_product AND business_id = p_business_id
      ) THEN
        RAISE EXCEPTION 'product not found';
      END IF;
      IF v_line_id IS NOT NULL THEN
        SELECT received_qty, agreed_unit_cost INTO v_received, v_cost
        FROM public.purchase_order_lines
        WHERE id = v_line_id AND purchase_order_id = p_order_id
        FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
        IF v_received IS DISTINCT FROM coalesce((v_line->>'received_qty')::int, 0) THEN
          RAISE EXCEPTION 'version conflict';
        END IF;
        IF coalesce((v_line->>'quantity')::int, 0) < v_received THEN
          RAISE EXCEPTION 'quantity below received';
        END IF;
        IF v_received > 0 AND (
          (v_group->>'supplier_id')::uuid IS DISTINCT FROM v_supplier
          OR (v_line->>'supplier_id')::uuid IS DISTINCT FROM v_supplier
        ) THEN
          RAISE EXCEPTION 'received line cannot move';
        END IF;
        IF v_received > 0 AND NULLIF(v_line->>'agreed_unit_cost', '')::numeric IS DISTINCT FROM v_cost THEN
          RAISE EXCEPTION 'received cost is fixed';
        END IF;
      ELSIF coalesce((v_line->>'received_qty')::int, 0) <> 0 THEN
        RAISE EXCEPTION 'received line cannot move';
      END IF;
    END LOOP;
  END LOOP;
  v_reservation_state := public.purchase_order_reservation_state();
  IF v_reservation_state = 'incomplete' THEN
    RAISE EXCEPTION 'reservation infrastructure is incomplete';
  END IF;
  IF v_reservation_state = 'ready' THEN
    FOR v_product IN
      SELECT DISTINCT pid FROM (
        SELECT product_id AS pid FROM public.purchase_order_lines
        WHERE purchase_order_id = p_order_id AND product_id IS NOT NULL
        UNION
        SELECT NULLIF(line.line_item->>'product_id', '')::uuid
        FROM jsonb_array_elements(p_groups) AS grp(group_item),
             jsonb_array_elements(grp.group_item->'lines') AS line(line_item)
        WHERE NULLIF(line.line_item->>'product_id', '') IS NOT NULL
      ) products
    LOOP
      v_reserved := public.purchase_order_reserved_quantity(p_business_id, v_product);
      SELECT coalesce(quantity, 0) INTO v_physical FROM public.products WHERE id = v_product AND business_id = p_business_id;
      SELECT coalesce(sum(greatest(l.ordered_qty - l.received_qty, 0)), 0) INTO v_incoming
      FROM public.purchase_order_lines l
      JOIN public.purchase_orders o ON o.id = l.purchase_order_id
      WHERE l.business_id = p_business_id AND l.product_id = v_product
        AND o.status IN ('awaiting_receipt', 'partially_received') AND o.id <> p_order_id;
      SELECT coalesce(sum(greatest(coalesce((line.line_item->>'quantity')::int, 0) - coalesce((line.line_item->>'received_qty')::int, 0), 0)), 0)
        INTO v_payload_incoming
      FROM jsonb_array_elements(p_groups) AS grp(group_item),
           jsonb_array_elements(grp.group_item->'lines') AS line(line_item)
      WHERE NULLIF(line.line_item->>'product_id', '')::uuid = v_product;
      SELECT coalesce(sum(greatest(ordered_qty - received_qty, 0)), 0) INTO v_current_incoming
      FROM public.purchase_order_lines
      WHERE purchase_order_id = p_order_id AND product_id = v_product;
      IF v_status NOT IN ('awaiting_receipt', 'partially_received') THEN
        v_payload_incoming := 0;
        v_current_incoming := 0;
      END IF;
      IF coalesce(v_physical, 0) + coalesce(v_incoming, 0) + coalesce(v_payload_incoming, 0) < coalesce(v_reserved, 0)
         AND coalesce(v_payload_incoming, 0) < coalesce(v_current_incoming, 0) THEN
        RAISE EXCEPTION 'reservation would be invalidated';
      END IF;
    END LOOP;
  END IF;
  SELECT value INTO v_kept FROM jsonb_array_elements(p_groups)
  WHERE (value->>'supplier_id')::uuid = v_supplier LIMIT 1;
  IF v_kept IS NULL AND EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty > 0) THEN
    RAISE EXCEPTION 'received line cannot move';
  END IF;
  IF jsonb_array_length(p_groups) = 1 THEN
    v_supplier := (p_groups->0->>'supplier_id')::uuid;
    IF EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty > 0)
       AND v_supplier IS DISTINCT FROM (SELECT supplier_id FROM public.purchase_orders WHERE id = p_order_id) THEN
      RAISE EXCEPTION 'received line cannot move';
    END IF;
    UPDATE public.purchase_orders SET supplier_id = v_supplier WHERE id = p_order_id;
    v_kept := p_groups->0;
  END IF;
  IF v_kept IS NOT NULL THEN
    IF EXISTS (
      SELECT 1 FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.received_qty = 0
        AND l.id NOT IN (
          SELECT NULLIF(value->>'line_id', '')::uuid FROM jsonb_array_elements(v_kept->'lines')
          WHERE NULLIF(value->>'line_id', '') IS NOT NULL
        )
        AND public.purchase_order_goods_receipt_count(p_order_id, l.id) > 0
    ) THEN
      RAISE EXCEPTION 'order has goods receipts';
    END IF;
    DELETE FROM public.purchase_order_lines
    WHERE purchase_order_id = p_order_id AND received_qty = 0
      AND id NOT IN (
        SELECT NULLIF(value->>'line_id', '')::uuid FROM jsonb_array_elements(v_kept->'lines')
        WHERE NULLIF(value->>'line_id', '') IS NOT NULL
      );
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_kept->'lines') LOOP
      v_line_id := NULLIF(v_line->>'line_id', '')::uuid;
      IF v_line_id IS NULL THEN
        INSERT INTO public.purchase_order_lines (
          business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
          supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
        ) VALUES (
          p_business_id, p_order_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
          v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
          NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
          (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
        );
      ELSE
        UPDATE public.purchase_order_lines
        SET ordered_qty = (v_line->>'quantity')::int
        WHERE id = v_line_id AND purchase_order_id = p_order_id AND received_qty > 0;
        UPDATE public.purchase_order_lines
        SET ordered_qty = (v_line->>'quantity')::int,
            agreed_unit_cost = NULLIF(v_line->>'agreed_unit_cost', '')::numeric,
            brand = v_line->>'brand', model = v_line->>'model', size_label = v_line->>'size_label'
        WHERE id = v_line_id AND purchase_order_id = p_order_id AND received_qty = 0;
      END IF;
    END LOOP;
  ELSE
    UPDATE public.purchase_orders SET status = 'cancelled', close_reason = p_reason WHERE id = p_order_id AND business_id = p_business_id;
    IF EXISTS (
      SELECT 1 FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.received_qty = 0
        AND public.purchase_order_goods_receipt_count(p_order_id, l.id) > 0
    ) THEN
      RAISE EXCEPTION 'order has goods receipts';
    END IF;
    DELETE FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty = 0;
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    IF (v_group->>'supplier_id')::uuid = (SELECT supplier_id FROM public.purchase_orders WHERE id = p_order_id) AND v_kept IS NOT NULL THEN
      CONTINUE;
    END IF;
    IF jsonb_array_length(p_groups) = 1 THEN CONTINUE; END IF;
    v_new_number := NULL;
    IF v_status <> 'draft' THEN
      PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_new_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    INSERT INTO public.purchase_orders (
      business_id, supplier_id, ordering_employee_id, ordered_on, expected_on, notes, status,
      idempotency_key, last_request_key, version, order_number, split_from_order_id, split_from_order_number,
      confirmed_by, confirmed_at
    ) VALUES (
      p_business_id, (v_group->>'supplier_id')::uuid, p_employee_id, CURRENT_DATE, p_expected_on, NULLIF(p_notes, ''),
      CASE WHEN v_status = 'draft' THEN 'draft' ELSE 'awaiting_receipt' END,
      public.purchase_order_batch_key(p_idempotency_key, (v_group->>'supplier_id')::uuid), p_idempotency_key, 1, v_new_number,
      p_order_id, v_number,
      CASE WHEN v_status = 'draft' THEN NULL ELSE auth.uid() END,
      CASE WHEN v_status = 'draft' THEN NULL ELSE now() END
    ) RETURNING id INTO v_id;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      INSERT INTO public.purchase_order_lines (
        business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
        supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
      ) VALUES (
        p_business_id, v_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
        v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
        NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
        (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
      );
    END LOOP;
  END LOOP;
  IF v_status <> 'draft' AND (SELECT status FROM public.purchase_orders WHERE id = p_order_id) IS DISTINCT FROM 'cancelled' THEN
    SELECT coalesce(bool_or(received_qty > 0), false), coalesce(bool_or(ordered_qty > received_qty), false)
      INTO v_any_received, v_still_open
    FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id;
    v_status := CASE
      WHEN v_any_received AND NOT v_still_open THEN 'completed'
      WHEN v_any_received THEN 'partially_received'
      ELSE 'awaiting_receipt'
    END;
  END IF;
  UPDATE public.purchase_orders
  SET expected_on = p_expected_on, notes = NULLIF(p_notes, ''), version = version + 1,
      last_request_key = p_idempotency_key, updated_at = now(),
      status = CASE WHEN status = 'cancelled' THEN status ELSE v_status END
  WHERE id = p_order_id;
  INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
  VALUES (p_business_id, p_order_id, v_number, p_idempotency_key, 'revise', auth.uid(), p_reason, p_groups);
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type, detail)
  VALUES (p_business_id, p_order_id, p_employee_id, 'revised', jsonb_build_object('reason', p_reason, 'actor', auth.uid()));
  RETURN jsonb_build_object('replayed', false, 'id', p_order_id, 'order_number', v_number);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.cancel_purchase_order(p_business_id uuid, p_order_id uuid, p_expected_version integer, p_idempotency_key uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_version integer;
  v_number text;
  v_last uuid;
  v_product uuid;
  v_reserved integer;
  v_physical integer;
  v_incoming integer;
  v_reservation_state text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'reason required'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || p_order_id::text, 0));
  SELECT status, version, order_number, last_request_key INTO v_status, v_version, v_number, v_last
  FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_last = p_idempotency_key THEN
    RETURN jsonb_build_object('replayed', true, 'id', p_order_id);
  END IF;
  IF v_status = 'completed' THEN RAISE EXCEPTION 'order cannot be edited'; END IF;
  IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
  v_reservation_state := public.purchase_order_reservation_state();
  IF v_reservation_state = 'incomplete' THEN
    RAISE EXCEPTION 'reservation infrastructure is incomplete';
  END IF;
  IF v_reservation_state = 'ready' THEN
    FOR v_product IN
      SELECT DISTINCT l.product_id FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.product_id IS NOT NULL
        AND l.ordered_qty > l.received_qty
        AND v_status IN ('awaiting_receipt', 'partially_received')
    LOOP
      SELECT coalesce(quantity, 0) INTO v_physical
      FROM public.products WHERE id = v_product AND business_id = p_business_id;
      SELECT coalesce(sum(greatest(ol.ordered_qty - ol.received_qty, 0)), 0) INTO v_incoming
      FROM public.purchase_order_lines ol
      JOIN public.purchase_orders o ON o.id = ol.purchase_order_id
      WHERE ol.business_id = p_business_id AND ol.product_id = v_product
        AND o.status IN ('awaiting_receipt', 'partially_received') AND o.id <> p_order_id;
      v_reserved := public.purchase_order_reserved_quantity(p_business_id, v_product);
      IF coalesce(v_physical, 0) + coalesce(v_incoming, 0) < coalesce(v_reserved, 0) THEN
        RAISE EXCEPTION 'reservation would be invalidated';
      END IF;
    END LOOP;
  END IF;
  UPDATE public.purchase_orders
  SET status = 'cancelled', close_reason = p_reason, version = version + 1, last_request_key = p_idempotency_key, updated_at = now()
  WHERE id = p_order_id;
  INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
  VALUES (p_business_id, p_order_id, v_number, p_idempotency_key, 'cancel', auth.uid(), p_reason, jsonb_build_object('status', v_status));
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, event_type, detail)
  VALUES (p_business_id, p_order_id, 'cancelled', jsonb_build_object('reason', p_reason, 'actor', auth.uid()));
  RETURN jsonb_build_object('replayed', false, 'id', p_order_id);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.delete_purchase_order(p_business_id uuid, p_order_id uuid, p_expected_version integer, p_idempotency_key uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_version integer;
  v_number text;
  v_snapshot jsonb;
  v_product uuid;
  v_reserved integer;
  v_physical integer;
  v_incoming integer;
  v_reservation_state text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF coalesce(btrim(p_reason), '') = '' THEN RAISE EXCEPTION 'reason required'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.purchase_order_audit
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key AND action = 'deleted'
  ) THEN
    RETURN jsonb_build_object('replayed', true, 'id', p_order_id);
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || p_order_id::text, 0));
  SELECT status, version, order_number INTO v_status, v_version, v_number
  FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF v_status NOT IN ('draft', 'awaiting_receipt') THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty > 0) THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.purchase_receipts WHERE purchase_order_id = p_order_id) THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.inventory_actions
    WHERE business_id = p_business_id
      AND (reference_meta->>'order_id' = p_order_id::text OR (reference_type = 'purchase_order' AND reference_id = p_order_id))
  ) THEN
    RAISE EXCEPTION 'order has inventory movements';
  END IF;
  IF public.purchase_order_goods_receipt_count(p_order_id, NULL) > 0
     OR EXISTS (
       SELECT 1 FROM public.purchase_order_lines l
       WHERE l.purchase_order_id = p_order_id
         AND public.purchase_order_goods_receipt_count(p_order_id, l.id) > 0
     ) THEN
    RAISE EXCEPTION 'order has goods receipts';
  END IF;
  v_reservation_state := public.purchase_order_reservation_state();
  IF v_reservation_state = 'incomplete' THEN
    RAISE EXCEPTION 'reservation infrastructure is incomplete';
  END IF;
  IF v_reservation_state = 'ready' THEN
    FOR v_product IN
      SELECT DISTINCT l.product_id FROM public.purchase_order_lines l
      WHERE l.purchase_order_id = p_order_id AND l.product_id IS NOT NULL
        AND l.ordered_qty > l.received_qty
        AND v_status IN ('awaiting_receipt', 'partially_received')
    LOOP
      SELECT coalesce(quantity, 0) INTO v_physical
      FROM public.products WHERE id = v_product AND business_id = p_business_id;
      SELECT coalesce(sum(greatest(ol.ordered_qty - ol.received_qty, 0)), 0) INTO v_incoming
      FROM public.purchase_order_lines ol
      JOIN public.purchase_orders o ON o.id = ol.purchase_order_id
      WHERE ol.business_id = p_business_id AND ol.product_id = v_product
        AND o.status IN ('awaiting_receipt', 'partially_received') AND o.id <> p_order_id;
      v_reserved := public.purchase_order_reserved_quantity(p_business_id, v_product);
      IF coalesce(v_physical, 0) + coalesce(v_incoming, 0) < coalesce(v_reserved, 0) THEN
        RAISE EXCEPTION 'reservation would be invalidated';
      END IF;
    END LOOP;
  END IF;
  SELECT jsonb_build_object(
    'supplier_id', supplier_id, 'notes', notes, 'expected_on', expected_on, 'order_number', order_number
  ) INTO v_snapshot FROM public.purchase_orders WHERE id = p_order_id;
  INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
  VALUES (p_business_id, p_order_id, v_number, p_idempotency_key, 'deleted', auth.uid(), p_reason, v_snapshot);
  DELETE FROM public.purchase_order_events WHERE purchase_order_id = p_order_id;
  DELETE FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id;
  DELETE FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id;
  RETURN jsonb_build_object('replayed', false, 'id', p_order_id);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.record_customer_return(p_business_id uuid, p_original_action_id uuid, p_quantity integer, p_idempotency_key uuid, p_disposition text, p_notes text DEFAULT NULL::text, p_reactivate boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_original record;
  v_returned integer;
  v_quantity integer;
  v_archived timestamptz;
  v_delta integer;
  v_sold integer;
  v_action_id uuid;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501'; END IF;
  IF p_business_id IS NULL OR p_original_action_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid customer return';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
  IF p_disposition NOT IN ('restock', 'damaged') THEN RAISE EXCEPTION 'invalid return disposition'; END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN RAISE EXCEPTION 'notes are too long'; END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = p_business_id
      AND bu.user_id = v_uid
      AND bu.status IS DISTINCT FROM 'approved'
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':customer-return:' || p_idempotency_key::text, 0));
  SELECT id INTO v_existing FROM public.inventory_actions
  WHERE business_id = p_business_id AND reference_type = 'customer_return' AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT p.quantity INTO v_quantity
    FROM public.products p
    JOIN public.inventory_actions a ON a.product_id = p.id AND a.business_id = p.business_id
    WHERE a.id = v_existing;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END IF;

  SELECT id, product_id, quantity_changed, sale_total_ils, reference_type, is_reversal, reversed_at
    INTO v_original
  FROM public.inventory_actions
  WHERE id = p_original_action_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'sale movement not found'; END IF;
  IF COALESCE(v_original.is_reversal, false) OR v_original.reversed_at IS NOT NULL THEN
    RAISE EXCEPTION 'sale movement is already reversed';
  END IF;
  IF NOT (
    v_original.sale_total_ils IS NOT NULL
    OR v_original.reference_type = 'sale_transaction'
  ) THEN
    RAISE EXCEPTION 'original movement is not a sale';
  END IF;

  SELECT COALESCE(SUM(COALESCE((reference_meta->>'units')::integer, 0)), 0) INTO v_returned
  FROM public.inventory_actions
  WHERE business_id = p_business_id
    AND reference_type = 'customer_return'
    AND reference_meta->>'original_action_id' = p_original_action_id::text;
  v_sold := v_original.quantity_changed;
  IF v_sold < 0 THEN
    v_sold := 0 - v_sold;
  END IF;
  IF v_returned + p_quantity > v_sold THEN
    RAISE EXCEPTION 'return exceeds the sold quantity';
  END IF;

  SELECT quantity, archived_at INTO v_quantity, v_archived FROM public.products
  WHERE id = v_original.product_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;
  v_delta := CASE WHEN p_disposition = 'restock' THEN p_quantity ELSE 0 END;
  IF v_delta <> 0 AND v_archived IS NOT NULL THEN
    IF NOT COALESCE(p_reactivate, false) THEN
      RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
        USING ERRCODE = 'P0001';
    END IF;
    PERFORM public.reactivate_product(v_original.product_id, 'החזרה לפעילות לצורך החזרת לקוח');
  END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      notes, timestamp, source, reference_type, reference_id, is_reversal, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_original.product_id, 'return', v_delta, 'ILS',
      CASE WHEN p_disposition = 'restock' THEN 'החזרת לקוח למלאי' ELSE 'החזרת לקוח ללא החזרה למלאי' END
        || CASE WHEN NULLIF(btrim(COALESCE(p_notes, '')), '') IS NULL THEN '' ELSE ' · ' || btrim(p_notes) END,
      now(), 'customer_return', 'customer_return', p_idempotency_key, false,
      jsonb_build_object(
        'stock_before', COALESCE(v_quantity, 0),
        'stock_after', COALESCE(v_quantity, 0) + v_delta,
        'original_action_id', p_original_action_id,
        'disposition', p_disposition,
        'units', p_quantity,
        'financial_refund', false
      )
    ) RETURNING id INTO v_action_id;

    IF v_delta <> 0 THEN
      UPDATE public.products
      SET quantity = COALESCE(quantity, 0) + v_delta, updated_at = now()
      WHERE id = v_original.product_id AND business_id = p_business_id;
    END IF;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing FROM public.inventory_actions
    WHERE business_id = p_business_id AND reference_type = 'customer_return' AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN RAISE; END IF;
    SELECT quantity INTO v_quantity FROM public.products
    WHERE id = v_original.product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END;

  RETURN jsonb_build_object('action_id', v_action_id, 'replayed', false, 'new_quantity', COALESCE(v_quantity, 0) + v_delta);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.record_supplier_return(p_business_id uuid, p_product_id uuid, p_supplier_id uuid, p_quantity integer, p_idempotency_key uuid, p_reason text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_quantity integer;
  v_action_id uuid;
  v_reason text := btrim(p_reason);
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501'; END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL OR p_supplier_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid supplier return';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
  IF v_reason IS NULL OR length(v_reason) < 1 OR length(v_reason) > 200 THEN RAISE EXCEPTION 'return reason is required'; END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN RAISE EXCEPTION 'notes are too long'; END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.suppliers s WHERE s.id = p_supplier_id AND s.business_id = p_business_id
  ) THEN
    RAISE EXCEPTION 'supplier not found';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':supplier-return:' || p_idempotency_key::text, 0));
  SELECT id INTO v_existing FROM public.inventory_actions
  WHERE business_id = p_business_id AND reference_type = 'supplier_return' AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT quantity INTO v_quantity FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END IF;

  SELECT quantity INTO v_quantity FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'product not found'; END IF;
  IF COALESCE(v_quantity, 0) < p_quantity THEN RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514'; END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      supplier_id, notes, timestamp, source, reference_type, reference_id, is_reversal, reference_meta
    ) VALUES (
      p_business_id, v_uid, p_product_id, 'return', -p_quantity, 'ILS',
      p_supplier_id,
      v_reason || CASE WHEN NULLIF(btrim(COALESCE(p_notes, '')), '') IS NULL THEN '' ELSE ' · ' || btrim(p_notes) END,
      now(), 'supplier_return', 'supplier_return', p_idempotency_key, false,
      jsonb_build_object(
        'stock_before', COALESCE(v_quantity, 0),
        'stock_after', COALESCE(v_quantity, 0) - p_quantity,
        'reason', v_reason,
        'units', p_quantity,
        'financial_credit', false
      )
    ) RETURNING id INTO v_action_id;

    UPDATE public.products
    SET quantity = COALESCE(quantity, 0) - p_quantity, updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id AND COALESCE(quantity, 0) >= p_quantity;
    IF NOT FOUND THEN RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514'; END IF;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing FROM public.inventory_actions
    WHERE business_id = p_business_id AND reference_type = 'supplier_return' AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN RAISE; END IF;
    SELECT quantity INTO v_quantity FROM public.products WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object('action_id', v_existing, 'replayed', true, 'new_quantity', v_quantity);
  END;

  RETURN jsonb_build_object('action_id', v_action_id, 'replayed', false, 'new_quantity', COALESCE(v_quantity, 0) - p_quantity);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.confirm_supplier_return_dispatch(p_business_id uuid, p_supplier_id uuid, p_reason text, p_notes text, p_lines jsonb, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_reason text := btrim(p_reason);
  v_notes text := NULLIF(btrim(COALESCE(p_notes, '')), '');
  v_raw jsonb;
  v_product uuid;
  v_quantity integer;
  v_cost numeric(14,2);
  v_cost_text text;
  v_sorted jsonb := '[]'::jsonb;
  v_payload jsonb;
  v_existing jsonb;
  v_return_id uuid;
  v_number text;
  v_seq integer;
  v_before integer;
  v_after integer;
  v_action_id uuid;
  v_line_id uuid;
  v_expected numeric(14,2) := 0;
  v_expected_known boolean := true;
  v_movements jsonb := '[]'::jsonb;
  v_count integer;
  v_distinct integer;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    PERFORM public.manager_require_session(p_business_id);
  END IF;

  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501'; END IF;
  IF p_business_id IS NULL OR p_supplier_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid supplier return';
  END IF;
  IF v_reason IS NULL OR v_reason NOT IN ('defect', 'wrong_product', 'agreement', 'other') THEN
    RAISE EXCEPTION 'return reason is required';
  END IF;
  IF v_notes IS NOT NULL AND length(v_notes) > 2000 THEN RAISE EXCEPTION 'notes are too long'; END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) < 1 OR jsonb_array_length(p_lines) > 100 THEN
    RAISE EXCEPTION 'invalid supplier return';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.suppliers s WHERE s.id = p_supplier_id AND s.business_id = p_business_id
  ) THEN
    RAISE EXCEPTION 'supplier not found';
  END IF;

  FOR v_raw IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    BEGIN
      v_product := (v_raw->>'product_id')::uuid;
    EXCEPTION WHEN invalid_text_representation THEN
      RAISE EXCEPTION 'invalid supplier return';
    END;
    v_cost_text := v_raw->>'quantity';
    IF v_product IS NULL OR v_cost_text IS NULL OR v_cost_text !~ '^[1-9][0-9]*$' THEN
      RAISE EXCEPTION 'invalid quantity';
    END IF;
    v_quantity := v_cost_text::integer;
    IF v_quantity > 100000 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
    IF jsonb_typeof(v_raw->'unit_cost') IS NULL OR jsonb_typeof(v_raw->'unit_cost') = 'null' THEN
      v_cost := NULL;
    ELSIF jsonb_typeof(v_raw->'unit_cost') <> 'number' THEN
      RAISE EXCEPTION 'invalid unit cost';
    ELSE
      v_cost := (v_raw->>'unit_cost')::numeric;
      IF v_cost < 0 OR v_cost <> round(v_cost, 2) THEN RAISE EXCEPTION 'invalid unit cost'; END IF;
    END IF;
    v_sorted := v_sorted || jsonb_build_array(jsonb_build_object(
      'product_id', v_product, 'quantity', v_quantity, 'unit_cost', v_cost
    ));
  END LOOP;

  SELECT COUNT(*), COUNT(DISTINCT elem->>'product_id') INTO v_count, v_distinct
  FROM jsonb_array_elements(v_sorted) elem;
  IF v_count <> v_distinct THEN RAISE EXCEPTION 'duplicate product on supplier return'; END IF;

  SELECT COALESCE(jsonb_agg(elem ORDER BY elem->>'product_id'), '[]'::jsonb) INTO v_sorted
  FROM jsonb_array_elements(v_sorted) elem;
  v_payload := jsonb_build_object(
    'business_id', p_business_id,
    'supplier_id', p_supplier_id,
    'reason', v_reason,
    'notes', COALESCE(v_notes, ''),
    'lines', v_sorted
  );

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':supplier-return-dispatch:' || p_idempotency_key::text, 0));
  SELECT payload INTO v_existing FROM public.supplier_returns
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF FOUND THEN
    IF v_existing IS DISTINCT FROM v_payload THEN
      RAISE EXCEPTION 'idempotency key reused with a different supplier return';
    END IF;
    RETURN (
      SELECT jsonb_build_object(
        'return_id', r.id,
        'return_number', r.return_number,
        'replayed', true,
        'credit_status', r.credit_status,
        'expected_credit_ils', r.expected_credit_ils,
        'movement_ids', COALESCE(jsonb_agg(l.inventory_action_id), '[]'::jsonb)
      )
      FROM public.supplier_returns r
      JOIN public.supplier_return_lines l ON l.return_id = r.id
      WHERE r.business_id = p_business_id AND r.idempotency_key = p_idempotency_key
      GROUP BY r.id, r.return_number, r.credit_status, r.expected_credit_ils
    );
  END IF;

  PERFORM p.id FROM public.products p
  WHERE p.business_id = p_business_id
    AND p.id IN (SELECT (elem->>'product_id')::uuid FROM jsonb_array_elements(v_sorted) elem)
  ORDER BY p.id
  FOR UPDATE;
  IF (
    SELECT COUNT(*) FROM public.products p
    WHERE p.business_id = p_business_id
      AND p.id IN (SELECT (elem->>'product_id')::uuid FROM jsonb_array_elements(v_sorted) elem)
  ) <> v_count THEN
    RAISE EXCEPTION 'product not found';
  END IF;

  SELECT COUNT(*) + 1 INTO v_seq FROM public.supplier_returns WHERE business_id = p_business_id;
  v_number := 'SR-' || to_char(now() AT TIME ZONE 'Asia/Jerusalem', 'YYYY') || '-' || lpad(v_seq::text, 4, '0');
  INSERT INTO public.supplier_returns (
    business_id, supplier_id, return_number, reason, notes, created_by, confirmed_by,
    idempotency_key, payload, expected_credit_ils, credit_status
  ) VALUES (
    p_business_id, p_supplier_id, v_number, v_reason, v_notes, v_uid, v_uid,
    p_idempotency_key, v_payload, NULL, 'not_recorded'
  ) RETURNING id INTO v_return_id;

  FOR v_raw IN SELECT value FROM jsonb_array_elements(v_sorted) LOOP
    v_product := (v_raw->>'product_id')::uuid;
    v_quantity := (v_raw->>'quantity')::integer;
    v_cost := CASE WHEN jsonb_typeof(v_raw->'unit_cost') = 'null' THEN NULL ELSE (v_raw->>'unit_cost')::numeric END;
    SELECT quantity INTO v_before FROM public.products
    WHERE id = v_product AND business_id = p_business_id;
    IF v_before IS NULL OR v_before < v_quantity THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;
    v_line_id := gen_random_uuid();
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      supplier_id, cost_snapshot_ils, sale_total_ils, sale_unit_ils, salesperson_employee_id,
      purchase_unit_ils, purchase_total_ils, notes, timestamp, source, reference_type, reference_id,
      is_reversal, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_product, 'return', -v_quantity, 'ILS',
      p_supplier_id, v_cost, NULL, NULL, NULL,
      NULL, NULL,
      v_reason || CASE WHEN v_notes IS NULL THEN '' ELSE ' · ' || v_notes END,
      now(), 'supplier_return_dispatch', 'supplier_return', v_line_id,
      false,
      jsonb_build_object(
        'return_id', v_return_id,
        'return_number', v_number,
        'stock_before', v_before,
        'stock_after', v_before - v_quantity,
        'units', v_quantity,
        'unit_cost', v_cost,
        'financial_credit', false,
        'credit_status', 'not_recorded'
      )
    ) RETURNING id INTO v_action_id;

    UPDATE public.products
    SET quantity = quantity - v_quantity, updated_at = now()
    WHERE id = v_product AND business_id = p_business_id AND quantity >= v_quantity
    RETURNING quantity INTO v_after;
    IF NOT FOUND THEN RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514'; END IF;

    INSERT INTO public.supplier_return_lines (
      id, return_id, business_id, product_id, quantity, unit_cost_ils, line_total_ils,
      stock_before, stock_after, inventory_action_id
    ) VALUES (
      v_line_id, v_return_id, p_business_id, v_product, v_quantity, v_cost,
      CASE WHEN v_cost IS NULL THEN NULL ELSE round(v_cost * v_quantity, 2) END,
      v_before, v_after, v_action_id
    );
    IF v_cost IS NULL THEN
      v_expected_known := false;
    ELSE
      v_expected := v_expected + round(v_cost * v_quantity, 2);
    END IF;
    v_movements := v_movements || jsonb_build_array(v_action_id);
  END LOOP;

  UPDATE public.supplier_returns
  SET expected_credit_ils = CASE WHEN v_expected_known THEN v_expected ELSE NULL END
  WHERE id = v_return_id;

  RETURN jsonb_build_object(
    'return_id', v_return_id,
    'return_number', v_number,
    'replayed', false,
    'credit_status', 'not_recorded',
    'expected_credit_ils', CASE WHEN v_expected_known THEN v_expected ELSE NULL END,
    'movement_ids', v_movements
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION public.get_top_sales_by_dimension(p_business_id uuid, p_date_from timestamp with time zone, p_date_to timestamp with time zone, p_dimension text DEFAULT 'product'::text, p_limit integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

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
CREATE OR REPLACE FUNCTION public.supplier_purchases_by_period(p_business_id uuid, p_date_from timestamp with time zone, p_date_to timestamp with time zone, p_limit integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_result jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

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
CREATE OR REPLACE FUNCTION public.bi_analytics_yearly(p_business_id uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tz            text    := 'Asia/Jerusalem';
  v_vat           numeric := 1.18;
  v_start         timestamptz;
  v_end           timestamptz;
  v_sales_data    jsonb;
  v_top_products  jsonb;
  v_supplier_data jsonb;
  v_monthly_pur   jsonb;
  v_metrics       jsonb;
  v_avg_disc      numeric;
  v_has_sale      boolean;
  v_has_purchase  boolean;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(p_business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;

  -- === Phase A2.S1 authorization guard (tenant isolation) ===
  IF NOT public.can_access_business_analytics(p_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'access denied for this business' USING ERRCODE = '42501';
  END IF;
  -- === end guard ===

  IF p_year IS NULL OR p_year < 2000 OR p_year > 2200 THEN
    RAISE EXCEPTION 'invalid year' USING ERRCODE = '22023';
  END IF;

  v_start := (make_timestamp(p_year, 1, 1, 0, 0, 0) AT TIME ZONE v_tz);
  v_end   := ((make_timestamp(p_year, 12, 31, 23, 59, 59) + interval '0.999 second') AT TIME ZONE v_tz);

  ---------------------------------------------------------------------------
  -- 1) Monthly sales / purchases series (12 zero-filled months)
  ---------------------------------------------------------------------------
  WITH grid AS (
    SELECT generate_series(0, 11) AS m
  ),
  act AS (
    SELECT
      EXTRACT(MONTH FROM (ia.timestamp AT TIME ZONE v_tz))::int - 1 AS m,
      (ia.action_type IN ('remove', 'sale') AND ia.sale_total_ils IS NOT NULL)     AS is_sale,
      (ia.action_type IN ('add', 'purchase') AND ia.purchase_total_ils IS NOT NULL) AS is_pur,
      COALESCE(ia.sale_total_ils, 0)     AS st,
      COALESCE(ia.purchase_total_ils, 0) AS pt,
      COALESCE(ia.discount_ils, 0)       AS d,
      CASE WHEN ia.action_type IN ('remove', 'sale') AND ia.sale_total_ils IS NOT NULL
            AND public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
           THEN ia.cost_snapshot_ils * ABS(COALESCE(ia.quantity_changed, 0)) ELSE 0 END AS cg,
      CASE WHEN ia.action_type IN ('remove', 'sale') AND ia.sale_total_ils IS NOT NULL
            AND public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
           THEN COALESCE(ia.sale_total_ils, 0) / v_vat ELSE 0 END AS known_net
    FROM public.inventory_actions ia
    WHERE ia.business_id = p_business_id
      AND ia.timestamp >= v_start
      AND ia.timestamp <= v_end
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
  ),
  cells AS (
    SELECT
      g.m,
      COALESCE(SUM(a.st) FILTER (WHERE a.is_sale), 0) AS rev,
      COALESCE(SUM(a.pt) FILTER (WHERE a.is_pur),  0) AS pur,
      COALESCE(SUM(a.d)  FILTER (WHERE a.is_sale), 0) AS dis,
      COALESCE(SUM(a.cg) FILTER (WHERE a.is_sale), 0) AS cogs,
      COALESCE(SUM(a.known_net) FILTER (WHERE a.is_sale), 0) AS known_net
    FROM grid g
    LEFT JOIN act a ON a.m = g.m
    GROUP BY g.m
  )
  SELECT jsonb_agg(
           jsonb_build_object(
             'monthIndex',  m,
             'revenue',     ROUND(rev, 2),
             'revenueNet',  ROUND(rev / v_vat, 2),
             'purchases',   ROUND(pur, 2),
             'grossProfit', ROUND(known_net - cogs, 2),
             'netProfit',   ROUND(known_net - cogs, 2),
             'discounts',   ROUND(dis, 2)
           ) ORDER BY m
         )
  INTO v_sales_data
  FROM cells;

  ---------------------------------------------------------------------------
  -- 2) Average discount percent (sales rows carrying a positive percent)
  ---------------------------------------------------------------------------
  SELECT COALESCE(AVG(ia.discount_percent), 0)
  INTO v_avg_disc
  FROM public.inventory_actions ia
  WHERE ia.business_id = p_business_id
    AND ia.timestamp >= v_start
    AND ia.timestamp <= v_end
    AND ia.is_reversal = false
    AND ia.reversed_at IS NULL
    AND ia.action_type IN ('remove', 'sale')
    AND ia.discount_percent IS NOT NULL
    AND ia.discount_percent > 0;

  ---------------------------------------------------------------------------
  -- 3) Yearly metrics = sum of the rounded monthly cells (matches prior hook)
  ---------------------------------------------------------------------------
  SELECT jsonb_build_object(
           'totalRevenue',       ROUND(SUM((e ->> 'revenue')::numeric), 2),
           'totalRevenueNet',    ROUND(SUM((e ->> 'revenueNet')::numeric), 2),
           'totalPurchases',     ROUND(SUM((e ->> 'purchases')::numeric), 2),
           'grossProfit',        ROUND(SUM((e ->> 'grossProfit')::numeric), 2),
           'netProfit',          ROUND(SUM((e ->> 'netProfit')::numeric), 2),
           'totalDiscounts',     ROUND(SUM((e ->> 'discounts')::numeric), 2),
           'avgDiscountPercent', ROUND(v_avg_disc, 2)
         )
  INTO v_metrics
  FROM jsonb_array_elements(v_sales_data) AS e;

  ---------------------------------------------------------------------------
  -- 4) Top 5 products by gross sales revenue
  ---------------------------------------------------------------------------
  WITH s AS (
    SELECT
      ia.product_id,
      pr.name AS pname,
      ABS(COALESCE(ia.quantity_changed, 0)) AS q,
      COALESCE(ia.sale_total_ils, 0)        AS st,
      CASE WHEN public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
           THEN ia.cost_snapshot_ils * ABS(COALESCE(ia.quantity_changed, 0)) ELSE 0 END AS cg,
      CASE WHEN public.sale_cost_known(ia.cost_snapshot_ils, ia.reference_type)
           THEN COALESCE(ia.sale_total_ils, 0) / v_vat ELSE 0 END AS known_net
    FROM public.inventory_actions ia
    JOIN public.products pr ON pr.id = ia.product_id
    WHERE ia.business_id = p_business_id
      AND ia.timestamp >= v_start
      AND ia.timestamp <= v_end
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
      AND ia.action_type IN ('remove', 'sale')
      AND ia.sale_total_ils IS NOT NULL
  ),
  g AS (
    SELECT
      s.product_id,
      MIN(s.pname) AS pname,
      SUM(s.q)     AS qty,
      SUM(s.st)    AS rev,
      SUM(s.cg)    AS cogs,
      SUM(s.known_net) AS known_net
    FROM s
    GROUP BY s.product_id
    ORDER BY SUM(s.st) DESC
    LIMIT 5
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'productId',   g.product_id,
               'productName', g.pname,
               'quantity',    g.qty,
               'revenue',     ROUND(g.rev, 2),
               'revenueNet',  ROUND(g.rev / v_vat, 2),
               'profit',      ROUND(g.known_net - g.cogs, 2),
               'profitNet',   ROUND(g.known_net - g.cogs, 2)
             ) ORDER BY g.rev DESC
           ),
           '[]'::jsonb
         )
  INTO v_top_products
  FROM g;

  ---------------------------------------------------------------------------
  -- 5) Supplier purchase split
  --    Supplier resolution mirrors the previous hook: the product's supplier
  --    first, falling back to the supplier recorded on the action itself.
  ---------------------------------------------------------------------------
  WITH pu AS (
    SELECT
      COALESCE(pr.supplier_id, ia.supplier_id) AS sid,
      COALESCE(ia.quantity_changed, 0)         AS vol,
      COALESCE(ia.purchase_total_ils, 0)       AS tot
    FROM public.inventory_actions ia
    JOIN public.products pr ON pr.id = ia.product_id
    WHERE ia.business_id = p_business_id
      AND ia.timestamp >= v_start
      AND ia.timestamp <= v_end
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
      AND ia.action_type IN ('add', 'purchase')
      AND ia.purchase_total_ils IS NOT NULL
  ),
  g AS (
    SELECT pu.sid, SUM(pu.vol) AS vol, SUM(pu.tot) AS tot
    FROM pu
    WHERE pu.sid IS NOT NULL
    GROUP BY pu.sid
  ),
  t AS (
    SELECT COALESCE(SUM(g.vol), 0) AS total_vol FROM g
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'supplierId',     g.sid,
               'supplierName',   sup.name,
               'purchaseVolume', g.vol,
               'purchaseTotal',  ROUND(g.tot, 2),
               'percentage',     CASE WHEN t.total_vol > 0
                                      THEN ROUND(100.0 * g.vol / t.total_vol)
                                      ELSE 0 END
             ) ORDER BY g.tot DESC
           ),
           '[]'::jsonb
         )
  INTO v_supplier_data
  FROM g
  CROSS JOIN t
  LEFT JOIN public.suppliers sup ON sup.id = g.sid;

  ---------------------------------------------------------------------------
  -- 6) Leading purchased product per month (12 zero-filled months)
  ---------------------------------------------------------------------------
  WITH grid AS (
    SELECT generate_series(0, 11) AS m
  ),
  pu AS (
    SELECT
      EXTRACT(MONTH FROM (ia.timestamp AT TIME ZONE v_tz))::int - 1 AS m,
      ia.product_id,
      pr.name AS pname,
      COALESCE(ia.quantity_changed, 0)   AS q,
      COALESCE(ia.purchase_total_ils, 0) AS t
    FROM public.inventory_actions ia
    JOIN public.products pr ON pr.id = ia.product_id
    WHERE ia.business_id = p_business_id
      AND ia.timestamp >= v_start
      AND ia.timestamp <= v_end
      AND ia.is_reversal = false
      AND ia.reversed_at IS NULL
      AND ia.action_type IN ('add', 'purchase')
      AND ia.purchase_total_ils IS NOT NULL
      AND COALESCE(ia.quantity_changed, 0) <> 0
  ),
  g AS (
    SELECT pu.m, pu.product_id, MIN(pu.pname) AS pname, SUM(pu.q) AS qty, SUM(pu.t) AS tot
    FROM pu
    GROUP BY pu.m, pu.product_id
  ),
  r AS (
    SELECT g.*, ROW_NUMBER() OVER (PARTITION BY g.m ORDER BY g.tot DESC) AS rn
    FROM g
  )
  SELECT jsonb_agg(
           jsonb_build_object(
             'monthIndex',  grid.m,
             'productName', r.pname,
             'quantity',    COALESCE(r.qty, 0),
             'totalCost',   COALESCE(ROUND(r.tot, 2), 0)
           ) ORDER BY grid.m
         )
  INTO v_monthly_pur
  FROM grid
  LEFT JOIN r ON r.m = grid.m AND r.rn = 1;

  ---------------------------------------------------------------------------
  -- 7) Data-presence flags
  ---------------------------------------------------------------------------
  SELECT
    EXISTS (
      SELECT 1 FROM public.inventory_actions ia
      WHERE ia.business_id = p_business_id
        AND ia.timestamp >= v_start AND ia.timestamp <= v_end
        AND ia.is_reversal = false AND ia.reversed_at IS NULL
        AND ia.action_type IN ('remove', 'sale')
        AND ia.sale_total_ils IS NOT NULL
    ),
    EXISTS (
      SELECT 1 FROM public.inventory_actions ia
      WHERE ia.business_id = p_business_id
        AND ia.timestamp >= v_start AND ia.timestamp <= v_end
        AND ia.is_reversal = false AND ia.reversed_at IS NULL
        AND ia.action_type IN ('add', 'purchase')
        AND ia.purchase_total_ils IS NOT NULL
    )
  INTO v_has_sale, v_has_purchase;

  RETURN jsonb_build_object(
    'year',             p_year,
    'salesData',        COALESCE(v_sales_data, '[]'::jsonb),
    'topProducts',      COALESCE(v_top_products, '[]'::jsonb),
    'supplierData',     COALESCE(v_supplier_data, '[]'::jsonb),
    'monthlyPurchases', COALESCE(v_monthly_pur, '[]'::jsonb),
    'metrics',          COALESCE(v_metrics, '{}'::jsonb),
    'hasSaleData',      COALESCE(v_has_sale, false),
    'hasPurchaseData',  COALESCE(v_has_purchase, false)
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION public.import_receipt_start(p_import_order_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_order public.import_orders;
  v_receipt_id uuid;
  v_seq integer;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_order FROM public.import_orders WHERE id = p_import_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Import order not found';
  END IF;
  IF NOT public.can_manage_business_imports(v_order.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_order.business_id);
  IF v_order.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Import order is closed';
  END IF;

  SELECT id INTO v_receipt_id
  FROM public.import_receipts
  WHERE import_order_id = p_import_order_id AND status = 'draft'
  LIMIT 1;

  IF v_receipt_id IS NOT NULL THEN
    RETURN v_receipt_id;
  END IF;

  SELECT COUNT(*) + 1 INTO v_seq
  FROM public.import_receipts WHERE import_order_id = p_import_order_id;

  INSERT INTO public.import_receipts (business_id, import_order_id, receipt_number, created_by)
  VALUES (v_order.business_id, p_import_order_id,
          v_order.import_number || '-R' || lpad(v_seq::text, 2, '0'), v_caller)
  RETURNING id INTO v_receipt_id;

  IF v_order.status NOT IN ('receiving', 'received_pending_costs') THEN
    UPDATE public.import_orders SET status = 'receiving', updated_at = now()
    WHERE id = p_import_order_id;
  END IF;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (p_import_order_id, v_order.business_id, 'receiving_started', v_caller,
          jsonb_build_object('receipt_id', v_receipt_id));

  RETURN v_receipt_id;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.import_receipt_save_draft(p_receipt_id uuid, p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_receipt public.import_receipts;
  v_line jsonb;
  v_item_id uuid;
  v_qty integer;
  v_saved integer := 0;
  v_keep uuid[] := ARRAY[]::uuid[];
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_receipt FROM public.import_receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Receipt not found';
  END IF;
  IF NOT public.can_manage_business_imports(v_receipt.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_receipt.business_id);
  IF v_receipt.status <> 'draft' THEN
    RAISE EXCEPTION 'Only draft receipts can be edited';
  END IF;

  FOR v_line IN SELECT * FROM jsonb_array_elements(COALESCE(p_lines, '[]'::jsonb))
  LOOP
    v_item_id := (v_line->>'import_order_item_id')::uuid;
    v_qty := GREATEST(COALESCE((v_line->>'received_quantity')::integer, 0), 0);

    PERFORM 1 FROM public.import_order_items
    WHERE id = v_item_id
      AND import_order_id = v_receipt.import_order_id
      AND business_id = v_receipt.business_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Item does not belong to this import order';
    END IF;

    IF v_qty = 0 THEN
      CONTINUE;  -- zero lines are never persisted
    END IF;

    INSERT INTO public.import_receipt_items
      (business_id, import_receipt_id, import_order_item_id, received_quantity, notes)
    VALUES (v_receipt.business_id, p_receipt_id, v_item_id, v_qty, NULLIF(v_line->>'notes', ''))
    ON CONFLICT (import_receipt_id, import_order_item_id)
    DO UPDATE SET received_quantity = EXCLUDED.received_quantity,
                  notes = EXCLUDED.notes,
                  updated_at = now();
    v_keep := v_keep || v_item_id;
    v_saved := v_saved + 1;
  END LOOP;

  -- authoritative replace: any previously saved line no longer present is removed
  DELETE FROM public.import_receipt_items
  WHERE import_receipt_id = p_receipt_id
    AND applied_at IS NULL
    AND NOT (import_order_item_id = ANY (v_keep));

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (v_receipt.import_order_id, v_receipt.business_id, 'receipt_draft_saved', v_caller,
          jsonb_build_object('receipt_id', p_receipt_id, 'lines', v_saved));

  RETURN jsonb_build_object('success', true, 'lines', v_saved);
END;
$function$
;
CREATE OR REPLACE FUNCTION public.import_receipt_cancel_draft(p_receipt_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_receipt public.import_receipts; v_caller uuid := auth.uid();
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_receipt FROM public.import_receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Receipt not found'; END IF;
  IF NOT public.can_manage_business_imports(v_receipt.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_receipt.business_id);
  IF v_receipt.status <> 'draft' THEN RAISE EXCEPTION 'Only drafts can be cancelled'; END IF;
  UPDATE public.import_receipts SET status = 'cancelled', updated_at = now() WHERE id = p_receipt_id;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.import_item_resolve_shortage(p_item_id uuid, p_resolution text, p_quantity integer DEFAULT NULL::integer, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_item public.import_order_items;
  v_outstanding integer;
  v_qty integer;
BEGIN
  IF v_caller IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  IF p_resolution NOT IN ('still_expected','supplier_shortage','cancelled','credited','other') THEN
    RAISE EXCEPTION 'Invalid resolution';
  END IF;

  SELECT * INTO v_item FROM public.import_order_items WHERE id = p_item_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Item not found'; END IF;
  IF NOT public.can_manage_business_imports(v_item.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_item.business_id);

  v_outstanding := GREATEST(v_item.ordered_quantity - v_item.received_quantity, 0);

  IF p_resolution = 'still_expected' THEN
    v_qty := 0;                                  -- keeps counting as in transit
  ELSE
    v_qty := LEAST(GREATEST(COALESCE(p_quantity, v_outstanding), 0), v_outstanding);
  END IF;

  UPDATE public.import_order_items
  SET not_arriving_quantity = v_qty,
      shortage_resolution = p_resolution,
      shortage_notes = NULLIF(btrim(COALESCE(p_notes, '')), ''),
      shortage_resolved_at = now(),
      shortage_resolved_by = v_caller,
      item_status = CASE
        WHEN received_quantity + v_qty >= ordered_quantity THEN 'received'
        WHEN received_quantity > 0 THEN 'partially_received'
        ELSE 'pending' END,
      updated_at = now()
  WHERE id = p_item_id;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (v_item.import_order_id, v_item.business_id, 'receipt_shortage_recorded', v_caller,
          jsonb_build_object('import_order_item_id', p_item_id,
                             'resolution', p_resolution,
                             'not_arriving_quantity', v_qty));

  RETURN jsonb_build_object('success', true, 'not_arriving_quantity', v_qty);
END;
$function$
;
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
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(v_order.business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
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
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(v_order.business_id) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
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
CREATE OR REPLACE FUNCTION public.import_order_close(p_import_order_id uuid, p_pin_token uuid DEFAULT NULL::uuid, p_price_updates jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_order public.import_orders;
  v_rate numeric;
  v_overhead numeric;
  v_units numeric;
  v_per_unit numeric;
  v_line record;
  v_prov numeric;
  v_final numeric;
  v_onhand integer;
  v_cost_before numeric;
  v_cost_after numeric;
  v_applied integer;
  v_applied_amt numeric;
  v_unabsorbed numeric;
  v_pin_ok boolean;
  v_pin_configured boolean;
  v_lines integer := 0;
  v_total_variance numeric := 0;
  v_total_applied numeric := 0;
  v_total_unabsorbed numeric := 0;
  v_price jsonb;
  v_price_updates integer := 0;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_order FROM public.import_orders WHERE id = p_import_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Import order not found';
  END IF;
  IF NOT public.can_manage_business_imports(v_order.business_id, v_caller) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_order.business_id);

  -- step-up PIN, when the business configured one
  SELECT is_configured INTO v_pin_configured FROM public.import_pin_status(v_order.business_id);
  IF COALESCE(v_pin_configured, false) THEN
    IF p_pin_token IS NULL THEN
      RAISE EXCEPTION 'נדרש שחרור קוד יבוא לפני סגירת ההזמנה' USING ERRCODE = '42501';
    END IF;
    SELECT valid INTO v_pin_ok
    FROM public.import_pin_session_touch(v_order.business_id, p_pin_token);
    IF NOT COALESCE(v_pin_ok, false) THEN
      RAISE EXCEPTION 'נדרש שחרור קוד יבוא לפני סגירת ההזמנה' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_order.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'ההזמנה כבר נסגרה (%) — לא ניתן לסגור פעמיים', v_order.status
      USING ERRCODE = '55000';
  END IF;

  IF EXISTS (SELECT 1 FROM public.import_cost_adjustments WHERE import_order_id = p_import_order_id) THEN
    RAISE EXCEPTION 'עלות סופית כבר נרשמה עבור הזמנה זו' USING ERRCODE = '55000';
  END IF;

  -- readiness preconditions (server side, not only UI)
  IF NOT EXISTS (SELECT 1 FROM public.import_receipts
                 WHERE import_order_id = p_import_order_id AND status = 'confirmed') THEN
    RAISE EXCEPTION 'לא ניתן לסגור הזמנה ללא קליטה מאושרת אחת לפחות';
  END IF;
  IF EXISTS (SELECT 1 FROM public.import_receipts
             WHERE import_order_id = p_import_order_id AND status = 'draft') THEN
    RAISE EXCEPTION 'קיימת טיוטת קליטה פתוחה — יש לאשר או לבטל אותה';
  END IF;
  IF EXISTS (SELECT 1 FROM public.import_order_items
             WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'
               AND GREATEST(ordered_quantity - received_quantity - not_arriving_quantity, 0) > 0) THEN
    RAISE EXCEPTION 'קיימות כמויות פתוחות שלא נקלטו ולא נסגרו כחוסר';
  END IF;
  IF EXISTS (SELECT 1 FROM public.import_order_items
             WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled'
               AND received_quantity > 0 AND product_id IS NULL) THEN
    RAISE EXCEPTION 'קיימים פריטים שנקלטו ואינם מקושרים למוצר';
  END IF;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (p_import_order_id, v_order.business_id, 'closure_started', v_caller, '{}'::jsonb);

  v_rate := COALESCE(v_order.working_exchange_rate_to_ils, 1);

  SELECT COALESCE(sum(effective_amount_ils), 0) INTO v_overhead
  FROM public.import_costs WHERE import_order_id = p_import_order_id;

  SELECT COALESCE(sum(received_quantity), 0) INTO v_units
  FROM public.import_order_items
  WHERE import_order_id = p_import_order_id AND item_status <> 'cancelled';

  v_per_unit := CASE WHEN v_units > 0 THEN round(v_overhead / v_units, 4) ELSE 0 END;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (p_import_order_id, v_order.business_id, 'final_cost_calculated', v_caller,
          jsonb_build_object('overhead_total_ils', round(v_overhead, 2),
                             'received_units', v_units,
                             'overhead_per_unit_ils', v_per_unit));

  FOR v_line IN
    SELECT i.id, i.product_id, i.received_quantity, i.expected_unit_cost_ils,
           i.supplier_unit_cost, i.product_description
    FROM public.import_order_items i
    WHERE i.import_order_id = p_import_order_id
      AND i.item_status <> 'cancelled'
      AND i.received_quantity > 0
    ORDER BY i.id
    FOR UPDATE OF i
  LOOP
    v_prov := round(COALESCE(v_line.expected_unit_cost_ils, v_line.supplier_unit_cost * v_rate), 4);
    v_final := round(v_prov + v_per_unit, 4);

    SELECT quantity, COALESCE(cost, 0) INTO v_onhand, v_cost_before
    FROM public.products
    WHERE id = v_line.product_id AND business_id = v_order.business_id
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'המוצר המקושר לפריט "%" אינו שייך לעסק', v_line.product_description;
    END IF;

    -- Weighted-average revaluation: the variance can only be capitalised into
    -- units still on hand. Variance on units already sold stays unabsorbed and
    -- is recorded in the ledger — historical COGS snapshots are never rewritten.
    v_applied := LEAST(v_line.received_quantity, GREATEST(v_onhand, 0));
    v_applied_amt := round(v_per_unit * v_applied, 4);
    v_unabsorbed := round(v_per_unit * (v_line.received_quantity - v_applied), 4);

    IF v_onhand > 0 AND v_applied_amt <> 0 THEN
      v_cost_after := GREATEST(round(v_cost_before + (v_applied_amt / v_onhand), 4), 0);
      UPDATE public.products
      SET cost = v_cost_after, updated_at = now()
      WHERE id = v_line.product_id AND business_id = v_order.business_id;
    ELSE
      v_cost_after := v_cost_before;
    END IF;

    INSERT INTO public.import_cost_adjustments (
      business_id, import_order_id, import_order_item_id, product_id,
      received_quantity, provisional_unit_cost_ils, final_unit_cost_ils,
      unit_variance_ils, total_variance_ils, quantity_on_hand_at_close,
      quantity_applied, applied_amount_ils, unabsorbed_amount_ils,
      product_cost_before_ils, product_cost_after_ils, actor_user_id
    ) VALUES (
      v_order.business_id, p_import_order_id, v_line.id, v_line.product_id,
      v_line.received_quantity, v_prov, v_final,
      v_per_unit, round(v_per_unit * v_line.received_quantity, 4), v_onhand,
      v_applied, v_applied_amt, v_unabsorbed,
      v_cost_before, v_cost_after, v_caller
    );

    v_lines := v_lines + 1;
    v_total_variance := v_total_variance + round(v_per_unit * v_line.received_quantity, 4);
    v_total_applied := v_total_applied + v_applied_amt;
    v_total_unabsorbed := v_total_unabsorbed + v_unabsorbed;
  END LOOP;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (p_import_order_id, v_order.business_id, 'cost_adjustment_posted', v_caller,
          jsonb_build_object('lines', v_lines,
                             'total_variance_ils', round(v_total_variance, 2),
                             'applied_to_inventory_ils', round(v_total_applied, 2),
                             'unabsorbed_sold_units_ils', round(v_total_unabsorbed, 2)));

  -- explicit, opt-in sale price updates
  FOR v_price IN SELECT * FROM jsonb_array_elements(COALESCE(p_price_updates, '[]'::jsonb))
  LOOP
    UPDATE public.products p
    SET price = (v_price->>'price')::numeric, updated_at = now()
    FROM public.import_order_items i
    WHERE i.id = (v_price->>'item_id')::uuid
      AND i.import_order_id = p_import_order_id
      AND p.id = i.product_id
      AND p.business_id = v_order.business_id;
    IF FOUND THEN
      v_price_updates := v_price_updates + 1;
      INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
      VALUES (p_import_order_id, v_order.business_id, 'sale_price_updated', v_caller,
              jsonb_build_object('import_order_item_id', (v_price->>'item_id')::uuid,
                                 'price', (v_price->>'price')::numeric));
    END IF;
  END LOOP;

  UPDATE public.import_orders
  SET status = 'completed', closed_at = now(), updated_at = now()
  WHERE id = p_import_order_id;

  INSERT INTO public.import_events (import_order_id, business_id, event_type, actor_user_id, metadata)
  VALUES (p_import_order_id, v_order.business_id, 'import_closed', v_caller,
          jsonb_build_object('lines', v_lines, 'price_updates', v_price_updates));

  RETURN jsonb_build_object(
    'success', true,
    'lines', v_lines,
    'overhead_per_unit_ils', v_per_unit,
    'total_variance_ils', round(v_total_variance, 2),
    'applied_to_inventory_ils', round(v_total_applied, 2),
    'unabsorbed_sold_units_ils', round(v_total_unabsorbed, 2),
    'price_updates', v_price_updates
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION public.import_order_delete(p_order_id uuid, p_pin text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_business_id uuid;
  v_row public.import_pin_settings%ROWTYPE;
  v_confirmed int;
BEGIN
  SELECT business_id INTO v_business_id FROM public.import_orders WHERE id = p_order_id;
  IF v_business_id IS NULL THEN
    RAISE EXCEPTION 'Import order not found';
  END IF;

  IF NOT public.can_manage_business_imports(v_business_id, auth.uid()) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM public.manager_require_session(v_business_id);

  SELECT * INTO v_row FROM public.import_pin_settings WHERE business_id = v_business_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No PIN configured for this business';
  END IF;

  IF v_row.locked_until IS NOT NULL AND v_row.locked_until > now() THEN
    RAISE EXCEPTION 'Import module temporarily locked';
  END IF;

  IF p_pin IS NULL OR p_pin !~ '^\d{4}$' OR extensions.crypt(p_pin, v_row.pin_hash) <> v_row.pin_hash THEN
    UPDATE public.import_pin_settings
      SET failed_attempts = failed_attempts + 1,
          locked_until = CASE WHEN failed_attempts + 1 >= 5 THEN now() + interval '15 minutes' ELSE NULL END,
          updated_at = now()
      WHERE business_id = v_business_id;
    RAISE EXCEPTION 'Invalid PIN' USING ERRCODE = '28000';
  END IF;

  UPDATE public.import_pin_settings
    SET failed_attempts = 0, locked_until = NULL, updated_at = now()
    WHERE business_id = v_business_id;

  SELECT count(*) INTO v_confirmed
  FROM public.import_receipts
  WHERE import_order_id = p_order_id AND status = 'confirmed';

  IF v_confirmed > 0 THEN
    RAISE EXCEPTION 'Order has confirmed receipts and cannot be deleted';
  END IF;

  DELETE FROM public.import_receipt_corrections WHERE import_order_id = p_order_id;
  DELETE FROM public.import_receipt_items
    WHERE import_receipt_id IN (SELECT id FROM public.import_receipts WHERE import_order_id = p_order_id);
  DELETE FROM public.import_receipts WHERE import_order_id = p_order_id;
  DELETE FROM public.import_cost_adjustments WHERE import_order_id = p_order_id;
  DELETE FROM public.import_costs WHERE import_order_id = p_order_id;
  DELETE FROM public.import_payments WHERE import_order_id = p_order_id;
  DELETE FROM public.import_documents WHERE import_order_id = p_order_id;
  DELETE FROM public.import_order_items WHERE import_order_id = p_order_id;
  DELETE FROM public.import_events WHERE import_order_id = p_order_id;
  DELETE FROM public.import_orders WHERE id = p_order_id;

  RETURN true;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.import_supplier_balance(p_import_order_id uuid)
 RETURNS TABLE(business_id uuid, import_order_id uuid, currency_code text, goods_amount numeric, paid_amount numeric, balance_amount numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_business uuid;
  v_currency text;
  v_commercial text;
BEGIN
  SELECT o.business_id, o.currency_code, o.commercial_status
    INTO v_business, v_currency, v_commercial
  FROM public.import_orders o
  WHERE o.id = p_import_order_id;

  IF v_business IS NULL
     OR auth.uid() IS NULL
     OR public.is_business_member(v_business, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  IF auth.role() IS DISTINCT FROM 'service_role'
     AND NOT public.manager_session_is_valid(v_business) THEN
    RAISE EXCEPTION 'manager elevation required' USING ERRCODE = '42501';
  END IF;
  END IF;

  business_id := v_business;
  import_order_id := p_import_order_id;
  currency_code := v_currency;

  IF v_commercial = 'confirmed' THEN
    SELECT COALESCE(SUM(i.supplier_unit_cost * i.ordered_quantity), 0)
      INTO goods_amount
    FROM public.import_order_items i
    WHERE i.import_order_id = p_import_order_id
      AND i.business_id = v_business
      AND i.currency_code = v_currency;
  ELSE
    goods_amount := 0;
  END IF;

  SELECT COALESCE(SUM(p.amount), 0)
    INTO paid_amount
  FROM public.import_payments p
  WHERE p.import_order_id = p_import_order_id
    AND p.business_id = v_business
    AND p.payment_status = 'paid'
    AND p.import_cost_id IS NULL
    AND p.currency_code = v_currency
    AND p.payment_type IN ('deposit', 'balance', 'partial', 'supplier_payment');

  balance_amount := goods_amount - paid_amount;
  RETURN NEXT;
END;
$function$
;
-- Restrictive manager gates keep existing tenant policies and restore manager reads.

DROP POLICY IF EXISTS manager_mode_restrict ON public.product_cost_events;
CREATE POLICY manager_mode_restrict
  ON public.product_cost_events
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.purchase_orders;
CREATE POLICY manager_mode_restrict
  ON public.purchase_orders
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.purchase_order_lines;
CREATE POLICY manager_mode_restrict
  ON public.purchase_order_lines
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.purchase_receipts;
CREATE POLICY manager_mode_restrict
  ON public.purchase_receipts
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.purchase_receipt_lines;
CREATE POLICY manager_mode_restrict
  ON public.purchase_receipt_lines
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.purchase_order_events;
CREATE POLICY manager_mode_restrict
  ON public.purchase_order_events
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.purchase_order_audit;
CREATE POLICY manager_mode_restrict
  ON public.purchase_order_audit
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_orders;
CREATE POLICY manager_mode_restrict
  ON public.import_orders
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_order_items;
CREATE POLICY manager_mode_restrict
  ON public.import_order_items
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_payments;
CREATE POLICY manager_mode_restrict
  ON public.import_payments
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_costs;
CREATE POLICY manager_mode_restrict
  ON public.import_costs
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_documents;
CREATE POLICY manager_mode_restrict
  ON public.import_documents
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_events;
CREATE POLICY manager_mode_restrict
  ON public.import_events
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_order_term_snapshots;
CREATE POLICY manager_mode_restrict
  ON public.import_order_term_snapshots
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_commercial_events;
CREATE POLICY manager_mode_restrict
  ON public.import_commercial_events
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_receipts;
CREATE POLICY manager_mode_restrict
  ON public.import_receipts
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_receipt_items;
CREATE POLICY manager_mode_restrict
  ON public.import_receipt_items
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_receipt_corrections;
CREATE POLICY manager_mode_restrict
  ON public.import_receipt_corrections
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_shipments;
CREATE POLICY manager_mode_restrict
  ON public.import_shipments
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_containers;
CREATE POLICY manager_mode_restrict
  ON public.import_containers
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_shipment_orders;
CREATE POLICY manager_mode_restrict
  ON public.import_shipment_orders
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_cost_adjustments;
CREATE POLICY manager_mode_restrict
  ON public.import_cost_adjustments
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_container_orders;
CREATE POLICY manager_mode_restrict
  ON public.import_container_orders
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_shipment_lines;
CREATE POLICY manager_mode_restrict
  ON public.import_shipment_lines
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_shipment_events;
CREATE POLICY manager_mode_restrict
  ON public.import_shipment_events
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_shared_expenses;
CREATE POLICY manager_mode_restrict
  ON public.import_shared_expenses
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_cost_allocations;
CREATE POLICY manager_mode_restrict
  ON public.import_cost_allocations
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_cost_allocation_lines;
CREATE POLICY manager_mode_restrict
  ON public.import_cost_allocation_lines
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.import_landed_adjustments;
CREATE POLICY manager_mode_restrict
  ON public.import_landed_adjustments
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.supplier_returns;
CREATE POLICY manager_mode_restrict
  ON public.supplier_returns
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.supplier_return_lines;
CREATE POLICY manager_mode_restrict
  ON public.supplier_return_lines
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.product_supplier_skus;
CREATE POLICY manager_mode_restrict
  ON public.product_supplier_skus
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.supplier_invoices;
CREATE POLICY manager_mode_restrict
  ON public.supplier_invoices
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.procurement_settings;
CREATE POLICY manager_mode_restrict
  ON public.procurement_settings
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.supplier_preferences;
CREATE POLICY manager_mode_restrict
  ON public.supplier_preferences
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.supplier_brands;
CREATE POLICY manager_mode_restrict
  ON public.supplier_brands
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.category_supplier_preferences;
CREATE POLICY manager_mode_restrict
  ON public.category_supplier_preferences
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.procurement_conversations;
CREATE POLICY manager_mode_restrict
  ON public.procurement_conversations
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.procurement_supplier_pairs;
CREATE POLICY manager_mode_restrict
  ON public.procurement_supplier_pairs
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.procurement_requests;
CREATE POLICY manager_mode_restrict
  ON public.procurement_requests
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.api_key_usage_log;
CREATE POLICY manager_mode_restrict
  ON public.api_key_usage_log
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.goods_receipts;
CREATE POLICY manager_mode_restrict
  ON public.goods_receipts
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.goods_receipt_lines;
CREATE POLICY manager_mode_restrict
  ON public.goods_receipt_lines
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.inventory_lots;
CREATE POLICY manager_mode_restrict
  ON public.inventory_lots
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR public.manager_session_is_valid(business_id)
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.supplier_quotes;
CREATE POLICY manager_mode_restrict
  ON public.supplier_quotes
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR EXISTS (
      SELECT 1 FROM public.procurement_requests r
      WHERE r.id = supplier_quotes.procurement_request_id
        AND public.manager_session_is_valid(r.business_id)
    )
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR EXISTS (
      SELECT 1 FROM public.procurement_requests r
      WHERE r.id = supplier_quotes.procurement_request_id
        AND public.manager_session_is_valid(r.business_id)
    )
  );

DROP POLICY IF EXISTS manager_mode_restrict ON public.procurement_messages;
CREATE POLICY manager_mode_restrict
  ON public.procurement_messages
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (
    public.has_role_or_higher('admin'::user_role)
    OR EXISTS (
      SELECT 1 FROM public.procurement_conversations c
      WHERE c.id = procurement_messages.conversation_id
        AND public.manager_session_is_valid(c.business_id)
    )
  )
  WITH CHECK (
    public.has_role_or_higher('admin'::user_role)
    OR EXISTS (
      SELECT 1 FROM public.procurement_conversations c
      WHERE c.id = procurement_messages.conversation_id
        AND public.manager_session_is_valid(c.business_id)
    )
  );

SELECT pg_temp.restrict_browser_select('public.inventory_lots', ARRAY['authenticated'], ARRAY['unit_cost_ils']);
SELECT pg_temp.restrict_browser_select('public.import_order_items', ARRAY['authenticated'], ARRAY['supplier_unit_cost', 'expected_unit_cost_ils', 'local_alternative_unit_cost_ils']);
SELECT pg_temp.restrict_browser_select('public.supplier_quotes', ARRAY['authenticated'], ARRAY['price_per_unit']);

REVOKE EXECUTE ON FUNCTION public.import_order_delete(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.import_order_delete(uuid, text) TO authenticated, service_role;


DO $storage$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'import_docs_select'
  ) THEN
    DROP POLICY IF EXISTS import_docs_select ON storage.objects;
    CREATE POLICY import_docs_select ON storage.objects
      FOR SELECT TO authenticated
      USING (
        bucket_id = 'import-documents'
        AND public.can_manage_business_imports(NULLIF(split_part(name, '/', 1), '')::uuid)
        AND public.manager_session_is_valid(NULLIF(split_part(name, '/', 1), '')::uuid)
      );
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'import_docs_insert'
  ) THEN
    DROP POLICY IF EXISTS import_docs_insert ON storage.objects;
    CREATE POLICY import_docs_insert ON storage.objects
      FOR INSERT TO authenticated
      WITH CHECK (
        bucket_id = 'import-documents'
        AND public.can_manage_business_imports(NULLIF(split_part(name, '/', 1), '')::uuid)
        AND public.manager_session_is_valid(NULLIF(split_part(name, '/', 1), '')::uuid)
      );
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'import_docs_update'
  ) THEN
    DROP POLICY IF EXISTS import_docs_update ON storage.objects;
    CREATE POLICY import_docs_update ON storage.objects
      FOR UPDATE TO authenticated
      USING (
        bucket_id = 'import-documents'
        AND public.can_manage_business_imports(NULLIF(split_part(name, '/', 1), '')::uuid)
        AND public.manager_session_is_valid(NULLIF(split_part(name, '/', 1), '')::uuid)
      )
      WITH CHECK (
        bucket_id = 'import-documents'
        AND public.can_manage_business_imports(NULLIF(split_part(name, '/', 1), '')::uuid)
        AND public.manager_session_is_valid(NULLIF(split_part(name, '/', 1), '')::uuid)
      );
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'import_docs_delete'
  ) THEN
    DROP POLICY IF EXISTS import_docs_delete ON storage.objects;
    CREATE POLICY import_docs_delete ON storage.objects
      FOR DELETE TO authenticated
      USING (
        bucket_id = 'import-documents'
        AND public.can_manage_business_imports(NULLIF(split_part(name, '/', 1), '')::uuid)
        AND public.manager_session_is_valid(NULLIF(split_part(name, '/', 1), '')::uuid)
      );
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'storage' AND tablename = 'objects' AND policyname = 'Members can read own business invoices'
  ) THEN
    DROP POLICY IF EXISTS "Members can read own business invoices" ON storage.objects;
    CREATE POLICY "Members can read own business invoices"
      ON storage.objects FOR SELECT TO authenticated
      USING (
        bucket_id = 'supplier-invoices'
        AND public.manager_session_is_valid(NULLIF((storage.foldername(name))[1], '')::uuid)
      );
  END IF;
END;
$storage$;

COMMIT;
