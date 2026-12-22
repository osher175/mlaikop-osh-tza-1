-- S1-B.3 inventory search terms.
-- Production migration already applied manually through the Supabase SQL Editor.
-- Do not execute this installation SQL again.
-- Do not copy this file into supabase/migrations until migration-history
-- reconciliation is explicitly approved. The SQL body below is the exact
-- approved installation text.
--
-- Adds a required six-argument overload of inventory_products_page.
-- The existing five-argument function is not replaced.
-- New callers must supply every argument, including p_search_terms.
-- Matching is equivalent substring matching, not exact dimension matching.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
DECLARE
  v_overloads integer;
BEGIN
  IF to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'inventory_products_page 5-argument function is missing';
  END IF;
  IF to_regprocedure('public.is_business_member(uuid,uuid)') IS NULL
     OR to_regprocedure('public.has_role_or_higher(user_role,uuid)') IS NULL THEN
    RAISE EXCEPTION 'inventory authorization helpers are missing';
  END IF;
  SELECT COUNT(*) INTO v_overloads
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public'
    AND p.proname = 'inventory_products_page';
  IF v_overloads <> 1 THEN
    RAISE EXCEPTION 'inventory_products_page has unexpected overloads: %', v_overloads;
  END IF;
  IF to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer,text[])') IS NOT NULL THEN
    RAISE EXCEPTION 'inventory_products_page search-terms overload is already installed';
  END IF;
  IF position(
       'p.archived_at IS NULL'
       IN pg_get_functiondef('public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure)
     ) = 0 THEN
    RAISE EXCEPTION 'existing inventory_products_page does not exclude archived products';
  END IF;
END;
$guard$;

CREATE FUNCTION public.inventory_products_page(
  p_business_id uuid,
  p_search text,
  p_stock_filter text,
  p_limit integer,
  p_offset integer,
  p_search_terms text[]
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_total bigint;
  v_items jsonb;
  v_term text;
  v_candidate text;
  v_terms text[] := ARRAY[]::text[];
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

  IF p_search_terms IS NULL THEN
    RAISE EXCEPTION 'search terms are required';
  END IF;

  IF COALESCE(cardinality(p_search_terms), 0) > 8 THEN
    RAISE EXCEPTION 'too many search terms';
  END IF;

  FOREACH v_candidate IN ARRAY p_search_terms LOOP
    v_candidate := NULLIF(btrim(COALESCE(v_candidate, '')), '');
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
    SELECT ROW_NUMBER() OVER (ORDER BY pg.created_at DESC NULLS LAST, pg.id DESC) AS ord,
      to_jsonb(pg.*) - 'eff_threshold'
      || jsonb_build_object(
           'product_categories',
           CASE WHEN pc.id IS NULL THEN NULL ELSE jsonb_build_object('name', pc.name) END,
           'suppliers',
           CASE WHEN s.id IS NULL THEN NULL ELSE jsonb_build_object('name', s.name) END,
           'product_thresholds',
           jsonb_build_object('low_stock_threshold', pg.eff_threshold)
         ) AS row_json
    FROM page pg
    LEFT JOIN public.product_categories pc ON pc.id = pg.product_category_id
    LEFT JOIN public.suppliers s ON s.id = pg.supplier_id
  ) x;

  RETURN jsonb_build_object('items', v_items, 'total', v_total);
END;
$$;

REVOKE ALL ON FUNCTION public.inventory_products_page(uuid, text, text, integer, integer, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.inventory_products_page(uuid, text, text, integer, integer, text[]) TO authenticated, service_role;

DO $owner$
DECLARE
  v_owner name;
BEGIN
  SELECT pg_get_userbyid(p.proowner) INTO v_owner
  FROM pg_proc p
  WHERE p.oid = 'public.inventory_products_page(uuid,text,text,integer,integer)'::regprocedure;
  EXECUTE format(
    'ALTER FUNCTION public.inventory_products_page(uuid, text, text, integer, integer, text[]) OWNER TO %I',
    v_owner
  );
END;
$owner$;

COMMIT;
