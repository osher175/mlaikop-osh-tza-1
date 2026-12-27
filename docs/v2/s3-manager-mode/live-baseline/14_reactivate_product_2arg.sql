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
$function$
