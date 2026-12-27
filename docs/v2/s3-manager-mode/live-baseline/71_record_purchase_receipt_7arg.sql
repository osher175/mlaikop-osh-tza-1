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
$function$
