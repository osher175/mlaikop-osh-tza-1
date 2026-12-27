CREATE OR REPLACE FUNCTION public.save_purchase_order(p_business_id uuid, p_idempotency_key uuid, p_confirm boolean, p_supplier_id uuid, p_employee_id uuid, p_ordered_on date, p_lines jsonb, p_order_id uuid DEFAULT NULL::uuid, p_expected_version integer DEFAULT NULL::integer, p_expected_on date DEFAULT NULL::date, p_supplier_reference text DEFAULT NULL::text, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_existing uuid;
  v_id uuid;
  v_status text;
  v_version integer;
  v_number text;
  v_creation uuid;
  v_last uuid;
  v_line jsonb;
  v_cost numeric;
  v_product uuid;
BEGIN
  IF auth.uid() IS NULL
     OR public.is_business_member(p_business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po:' || coalesce(p_order_id::text, p_idempotency_key::text), 0));

  IF p_order_id IS NULL THEN
    SELECT id INTO v_existing FROM public.purchase_orders
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
    IF v_existing IS NOT NULL THEN
      RETURN jsonb_build_object('id', v_existing, 'replayed', true);
    END IF;
  ELSE
    SELECT id, status, version, order_number, idempotency_key, last_request_key
      INTO v_id, v_status, v_version, v_number, v_creation, v_last
    FROM public.purchase_orders
    WHERE id = p_order_id AND business_id = p_business_id
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'order not found'; END IF;
    IF v_last = p_idempotency_key OR v_creation = p_idempotency_key THEN
      RETURN jsonb_build_object('id', v_id, 'order_number', v_number, 'replayed', true);
    END IF;
    IF v_status IS DISTINCT FROM 'draft' THEN RAISE EXCEPTION 'order is not a draft'; END IF;
    IF v_version IS DISTINCT FROM p_expected_version THEN RAISE EXCEPTION 'version conflict'; END IF;
    IF EXISTS (
      SELECT 1 FROM public.purchase_order_lines
      WHERE purchase_order_id = v_id AND received_qty > 0
    ) THEN RAISE EXCEPTION 'order is not a draft'; END IF;
  END IF;

  IF p_supplier_id IS NULL OR p_employee_id IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) = 0 THEN
    RAISE EXCEPTION 'order is incomplete';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = p_supplier_id AND business_id = p_business_id) THEN
    RAISE EXCEPTION 'supplier not found';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.employees WHERE id = p_employee_id AND business_id = p_business_id AND is_active) THEN
    RAISE EXCEPTION 'employee not found';
  END IF;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    IF coalesce((v_line->>'quantity')::int, 0) <= 0 THEN RAISE EXCEPTION 'invalid quantity'; END IF;
    v_cost := NULLIF(v_line->>'agreed_unit_cost', '')::numeric;
    IF v_cost IS NOT NULL AND v_cost < 0 THEN RAISE EXCEPTION 'invalid cost'; END IF;
    IF p_confirm AND v_cost IS NULL THEN RAISE EXCEPTION 'unknown cost is not zero'; END IF;
    v_product := NULLIF(v_line->>'product_id', '')::uuid;
    IF v_product IS NOT NULL THEN
      IF NOT EXISTS (SELECT 1 FROM public.products WHERE id = v_product AND business_id = p_business_id) THEN
        RAISE EXCEPTION 'product not found';
      END IF;
    ELSIF coalesce(btrim(v_line->>'brand'), '') = ''
       OR coalesce(btrim(v_line->>'model'), '') = ''
       OR coalesce(btrim(v_line->>'size_label'), '') = ''
       OR coalesce(btrim(v_line->>'load_index'), '') = ''
       OR coalesce(btrim(v_line->>'speed_rating'), '') = '' THEN
      RAISE EXCEPTION 'new specification is incomplete';
    END IF;
  END LOOP;

  IF p_order_id IS NULL THEN
    IF p_confirm THEN
      PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    INSERT INTO public.purchase_orders (
      business_id, supplier_id, ordering_employee_id, ordered_on, expected_on, supplier_reference, notes,
      status, idempotency_key, last_request_key, version, confirmed_by, confirmed_at, order_number
    ) VALUES (
      p_business_id, p_supplier_id, p_employee_id, coalesce(p_ordered_on, CURRENT_DATE), p_expected_on,
      NULLIF(p_supplier_reference, ''), NULLIF(p_notes, ''),
      CASE WHEN p_confirm THEN 'awaiting_receipt' ELSE 'draft' END,
      p_idempotency_key, p_idempotency_key, 1,
      CASE WHEN p_confirm THEN auth.uid() ELSE NULL END,
      CASE WHEN p_confirm THEN now() ELSE NULL END, v_number
    ) RETURNING id INTO v_id;
  ELSE
    IF p_confirm AND v_number IS NULL THEN
      PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':po-number', 0));
      SELECT 'PO-' || (coalesce(max(substring(order_number from '^PO-([0-9]+)$')::int), 0) + 1)
        INTO v_number FROM public.purchase_orders WHERE business_id = p_business_id;
    END IF;
    UPDATE public.purchase_orders SET
      supplier_id = p_supplier_id,
      ordering_employee_id = p_employee_id,
      ordered_on = coalesce(p_ordered_on, ordered_on),
      expected_on = p_expected_on,
      supplier_reference = NULLIF(p_supplier_reference, ''),
      notes = NULLIF(p_notes, ''),
      status = CASE WHEN p_confirm THEN 'awaiting_receipt' ELSE 'draft' END,
      order_number = v_number,
      version = version + 1,
      last_request_key = p_idempotency_key,
      updated_at = now(),
      confirmed_by = CASE WHEN p_confirm THEN auth.uid() ELSE confirmed_by END,
      confirmed_at = CASE WHEN p_confirm THEN now() ELSE confirmed_at END
    WHERE id = v_id;
    DELETE FROM public.purchase_order_lines WHERE purchase_order_id = v_id AND business_id = p_business_id;
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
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
  INSERT INTO public.purchase_order_events (business_id, purchase_order_id, employee_id, event_type)
  VALUES (
    p_business_id, v_id, p_employee_id,
    CASE
      WHEN p_order_id IS NOT NULL AND p_confirm THEN 'draft_confirmed'
      WHEN p_order_id IS NOT NULL THEN 'draft_updated'
      WHEN p_confirm THEN 'confirmed'
      ELSE 'draft'
    END
  );
  RETURN jsonb_build_object('id', v_id, 'order_number', v_number, 'replayed', false);
END;
$function$
