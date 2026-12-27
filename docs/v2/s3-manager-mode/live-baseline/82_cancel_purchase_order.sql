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
