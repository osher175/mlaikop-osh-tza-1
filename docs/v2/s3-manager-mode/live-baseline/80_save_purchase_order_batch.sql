CREATE OR REPLACE FUNCTION public.save_purchase_order_batch(p_business_id uuid, p_idempotency_key uuid, p_confirm boolean, p_employee_id uuid, p_ordered_on date, p_expected_on date, p_notes text, p_supplier_reference text, p_groups jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_group jsonb;
  v_line jsonb;
  v_supplier uuid;
  v_key uuid;
  v_found int;
  v_expected int;
  v_id uuid;
  v_number text;
  v_ids jsonb := '[]'::jsonb;
  v_cost numeric;
  v_product uuid;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_employee_id IS NULL OR jsonb_typeof(p_groups) IS DISTINCT FROM 'array' OR jsonb_array_length(p_groups) = 0 THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees WHERE id = p_employee_id AND business_id = p_business_id AND is_active) THEN
    RAISE EXCEPTION 'employee not found';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-batch:' || p_idempotency_key::text, 0));
  SELECT count(*) INTO v_expected FROM jsonb_array_elements(p_groups);
  SELECT count(*) INTO v_found
  FROM jsonb_array_elements(p_groups) AS grp
  JOIN public.purchase_orders po
    ON po.business_id = p_business_id
   AND po.idempotency_key = public.purchase_order_batch_key(p_idempotency_key, (grp.value->>'supplier_id')::uuid);
  IF v_found = v_expected THEN
    RETURN jsonb_build_object('replayed', true, 'idempotency_key', p_idempotency_key);
  END IF;
  IF v_found > 0 THEN RAISE EXCEPTION 'version conflict'; END IF;
  IF p_confirm THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
  END IF;
  FOR v_group IN SELECT value FROM jsonb_array_elements(p_groups) LOOP
    v_supplier := (v_group->>'supplier_id')::uuid;
    IF v_supplier IS NULL OR NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = v_supplier AND business_id = p_business_id) THEN
      RAISE EXCEPTION 'supplier not found';
    END IF;
    IF jsonb_typeof(v_group->'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(v_group->'lines') = 0 THEN
      RAISE EXCEPTION 'order is incomplete';
    END IF;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      IF coalesce((v_line->>'quantity')::int, 0) <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
      v_cost := NULLIF(v_line->>'agreed_unit_cost', '')::numeric;
      IF v_cost IS NOT NULL AND v_cost < 0 THEN RAISE EXCEPTION 'invalid cost'; END IF;
      IF p_confirm AND v_cost IS NULL THEN RAISE EXCEPTION 'unknown cost is not zero'; END IF;
      IF nullif(v_line->>'supplier_id', '') IS NOT NULL AND (v_line->>'supplier_id')::uuid IS DISTINCT FROM v_supplier THEN
        RAISE EXCEPTION 'line supplier mismatch';
      END IF;
      v_product := NULLIF(v_line->>'product_id', '')::uuid;
      IF v_product IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.products WHERE id = v_product AND business_id = p_business_id) THEN
        RAISE EXCEPTION 'product not found';
      END IF;
    END LOOP;
    v_number := NULL;
    IF p_confirm THEN
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    v_key := public.purchase_order_batch_key(p_idempotency_key, v_supplier);
    INSERT INTO public.purchase_orders (
      business_id, supplier_id, ordering_employee_id, ordered_on, expected_on, supplier_reference, notes,
      status, idempotency_key, last_request_key, version, confirmed_by, confirmed_at, order_number
    ) VALUES (
      p_business_id, v_supplier, p_employee_id, coalesce(p_ordered_on, CURRENT_DATE), p_expected_on,
      NULLIF(p_supplier_reference, ''), NULLIF(p_notes, ''),
      CASE WHEN p_confirm THEN 'awaiting_receipt' ELSE 'draft' END,
      v_key, p_idempotency_key, 1,
      CASE WHEN p_confirm THEN auth.uid() ELSE NULL END,
      CASE WHEN p_confirm THEN now() ELSE NULL END, v_number
    ) RETURNING id INTO v_id;
    FOR v_line IN SELECT value FROM jsonb_array_elements(v_group->'lines') LOOP
      INSERT INTO public.purchase_order_lines (
        business_id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating,
        supplier_sku, barcode, description, ordered_qty, agreed_unit_cost
      ) VALUES (
        p_business_id, v_id, NULLIF(v_line->>'product_id', '')::uuid, v_line->>'brand', v_line->>'model',
        v_line->>'size_label', v_line->>'load_index', v_line->>'speed_rating', NULLIF(v_line->>'supplier_sku', ''),
        NULLIF(v_line->>'barcode', ''), NULLIF(v_line->>'description', ''),
        (v_line->>'quantity')::int, NULLIF(v_line->>'agreed_unit_cost', '')::numeric
      );
    END LOOP;
    INSERT INTO public.purchase_order_audit (business_id, purchase_order_id, order_number, idempotency_key, action, actor_user_id, reason, snapshot)
    VALUES (p_business_id, v_id, v_number, v_key, 'batch', auth.uid(), NULL, jsonb_build_object('supplier_id', v_supplier, 'group', v_group));
    INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type, detail)
    VALUES (p_business_id, v_id, p_employee_id, CASE WHEN p_confirm THEN 'confirmed' ELSE 'draft' END, jsonb_build_object('batch', p_idempotency_key));
    v_ids := v_ids || jsonb_build_array(jsonb_build_object('id', v_id, 'order_number', v_number, 'supplier_id', v_supplier));
  END LOOP;
  RETURN jsonb_build_object('replayed', false, 'orders', v_ids);
END;
$function$
;
