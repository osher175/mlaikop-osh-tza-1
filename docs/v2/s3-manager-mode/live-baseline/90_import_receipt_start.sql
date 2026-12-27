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
