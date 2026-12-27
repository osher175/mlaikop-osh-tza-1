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

      to_jsonb(pg.*) - 'eff_threshold'
      || jsonb_build_object(

        'product_categories',
        CASE
          WHEN pc.id IS NULL THEN NULL
          ELSE jsonb_build_object('name', pc.name)
        END,

        'suppliers',
        CASE
          WHEN s.id IS NULL THEN NULL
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
$function$
