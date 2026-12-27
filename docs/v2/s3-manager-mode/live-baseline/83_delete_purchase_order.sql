CREATE OR REPLACE FUNCTION public.delete_purchase_order(p_business_id uuid, p_order_id uuid, p_expected_version integer, p_idempotency_key uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_status text;
  v_version integer;
  v_number text;
  v_snapshot jsonb;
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
  IF EXISTS (
    SELECT 1 FROM public.purchase_order_audit
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key AND action = 'deleted'
  ) THEN
    RETURN jsonb_build_object('replayed', true, 'id', p_order_id);
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || p_order_id::text, 0));
  SELECT status, version, order_number INTO v_status, v_version, v_number
  FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
  IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF v_status NOT IN ('draft', 'awaiting_receipt') THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id AND received_qty > 0) THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (SELECT 1 FROM public.purchase_receipts WHERE purchase_order_id = p_order_id) THEN
    RAISE EXCEPTION 'order has receipts';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.inventory_actions
    WHERE business_id = p_business_id
      AND (reference_meta->>'order_id' = p_order_id::text OR (reference_type = 'purchase_order' AND reference_id = p_order_id))
  ) THEN
    RAISE EXCEPTION 'order has inventory movements';
  END IF;
  IF public.purchase_order_goods_receipt_count(p_order_id, NULL) > 0
     OR EXISTS (
       SELECT 1 FROM public.purchase_order_lines l
       WHERE l.purchase_order_id = p_order_id
         AND public.purchase_order_goods_receipt_count(p_order_id, l.id) > 0
     ) THEN
    RAISE EXCEPTION 'order has goods receipts';
  END IF;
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
  SELECT jsonb_build_object(
    'supplier_id', supplier_id, 'notes', notes, 'expected_on', expected_on, 'order_number', order_number
  ) INTO v_snapshot FROM public.purchase_orders WHERE id = p_order_id;
  INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
  VALUES (p_business_id, p_order_id, v_number, p_idempotency_key, 'deleted', auth.uid(), p_reason, v_snapshot);
  DELETE FROM public.purchase_order_events WHERE purchase_order_id = p_order_id;
  DELETE FROM public.purchase_order_lines WHERE purchase_order_id = p_order_id;
  DELETE FROM public.purchase_orders WHERE id = p_order_id AND business_id = p_business_id;
  RETURN jsonb_build_object('replayed', false, 'id', p_order_id);
END;
$function$
;
