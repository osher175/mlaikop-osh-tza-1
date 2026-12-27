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
$function$
