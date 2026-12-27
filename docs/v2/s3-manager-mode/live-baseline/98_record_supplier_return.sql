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
