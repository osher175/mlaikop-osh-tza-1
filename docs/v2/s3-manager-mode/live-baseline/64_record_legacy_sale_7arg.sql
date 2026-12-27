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
  IF p_sale_total_ils IS NULL OR p_sale_total_ils <= 0 THEN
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

  IF v_price IS NULL THEN
    v_list_total := NULL;
    v_discount := NULL;
    v_discount_percent := NULL;
  ELSE
    v_list_total := v_price * p_quantity;
    v_discount := v_list_total - p_sale_total_ils;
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
      p_sale_total_ils, p_sale_total_ils / p_quantity, v_price, v_cost,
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
$function$
