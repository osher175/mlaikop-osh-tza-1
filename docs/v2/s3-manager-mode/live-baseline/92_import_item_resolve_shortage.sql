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
