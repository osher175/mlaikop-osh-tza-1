-- UNAPPLIED. Isolated rollback for S8 sale price flexibility.
-- Restores the live complete_quick_sale and record_legacy_sale bodies that
-- reject employee price overrides.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
CREATE OR REPLACE FUNCTION public.complete_quick_sale(p_business_id uuid, p_idempotency_key uuid, p_salesperson_employee_id uuid, p_notes text, p_lines jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_txn uuid;
  v_active boolean;
  v_rec record;
  v_item jsonb;
  v_index integer := 0;
  v_product uuid;
  v_qty integer;
  v_price numeric;
  v_line_total numeric;
  v_list numeric;
  v_client_list jsonb;
  v_discount numeric;
  v_discount_percent numeric;
  v_axle text;
  v_stock integer;
  v_cost numeric;
  v_action uuid;
  v_needed integer;
  v_line_gross numeric(16, 2);
  v_line_net numeric(16, 2);
  v_line_vat numeric(16, 2);
  v_line_cost numeric(16, 2);
  v_units integer := 0;
  v_gross numeric(16, 2) := 0;
  v_known_cost numeric(16, 2) := 0;
  v_known_lines integer := 0;
  v_net numeric(16, 2);
  v_vat_amount numeric(16, 2);
  v_prepared jsonb := '[]'::jsonb;
  v_vat numeric(6, 4) := 0.1800;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_idempotency_key IS NULL OR jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'invalid quick sale';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF jsonb_array_length(p_lines) < 1 OR jsonb_array_length(p_lines) > 50 THEN
    RAISE EXCEPTION 'a sale needs between 1 and 50 lines';
  END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 500 THEN
    RAISE EXCEPTION 'notes are too long';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':' || p_idempotency_key::text, 0));

  SELECT id INTO v_existing
  FROM public.sale_transactions
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object('transaction_id', v_existing, 'replayed', true);
  END IF;

  IF p_salesperson_employee_id IS NULL THEN
    RAISE EXCEPTION 'salesperson is required' USING ERRCODE = '23502';
  END IF;
  SELECT e.is_active INTO v_active
  FROM public.employees e
  WHERE e.id = p_salesperson_employee_id AND e.business_id = p_business_id;
  IF v_active IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'salesperson must be an active employee of this business' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id
  FROM public.products p
  WHERE p.business_id = p_business_id
    AND p.id IN (SELECT DISTINCT (line->>'product_id')::uuid FROM jsonb_array_elements(p_lines) line)
  ORDER BY p.id
  FOR UPDATE;

  FOR v_product, v_needed IN
    SELECT (line->>'product_id')::uuid, SUM((line->>'quantity')::integer)::integer
    FROM jsonb_array_elements(p_lines) line
    GROUP BY 1
  LOOP
    IF v_product IS NULL OR v_needed IS NULL OR v_needed < 1 OR v_needed > 100000 THEN
      RAISE EXCEPTION 'invalid quantity';
    END IF;
    SELECT quantity INTO v_stock
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id;
    IF v_stock IS NULL THEN
      RAISE EXCEPTION 'product is not in this business';
    END IF;
    IF v_stock < v_needed THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;
  END LOOP;

  FOR v_rec IN
    SELECT line.value AS item, line.ordinality::integer AS line_position
    FROM jsonb_array_elements(p_lines) WITH ORDINALITY AS line(value, ordinality)
  LOOP
    v_index := v_rec.line_position;
    v_item := v_rec.item;
    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_axle := COALESCE(v_item->>'axle', 'single');
    IF v_product IS NULL
       OR v_qty IS NULL OR v_qty < 1 OR v_qty > 10000
       OR v_axle NOT IN ('single', 'front', 'rear') THEN
      RAISE EXCEPTION 'invalid sale line';
    END IF;
    BEGIN
      v_line_total := NULLIF(v_item->>'line_total_gross', '')::numeric;
    EXCEPTION
      WHEN invalid_text_representation OR numeric_value_out_of_range THEN
        RAISE EXCEPTION 'invalid sale line total';
    END;
    IF v_line_total IS NOT NULL THEN
      IF v_line_total <> v_line_total
         OR v_line_total < 0
         OR v_line_total <> round(v_line_total, 2)
         OR v_line_total > round(9999999.99 * v_qty, 2) THEN
        RAISE EXCEPTION 'invalid sale line total';
      END IF;
      v_line_gross := v_line_total;
      v_price := round(v_line_total / v_qty, 2);
      IF v_price <> v_price OR v_price < 0 OR v_price > 9999999.99 THEN
        RAISE EXCEPTION 'invalid sale line total';
      END IF;
    ELSE
      BEGIN
        v_price := NULLIF(v_item->>'unit_price_gross', '')::numeric;
      EXCEPTION
        WHEN invalid_text_representation OR numeric_value_out_of_range THEN
          RAISE EXCEPTION 'invalid sale line';
      END;
      IF v_price IS NULL AND NOT public.manager_session_is_valid(p_business_id) THEN
        v_line_gross := 0;
      ELSIF v_price IS NULL OR v_price <> v_price OR v_price < 0 OR v_price > 9999999.99
         OR v_price <> round(v_price, 2) THEN
        RAISE EXCEPTION 'invalid sale line';
      ELSE
        v_line_gross := round(v_price * v_qty, 2);
      END IF;
    END IF;

    SELECT cost, price INTO v_cost, v_list
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id;
    IF v_cost IS NOT NULL AND v_cost < 0 THEN
      RAISE EXCEPTION 'product cost is invalid';
    END IF;
    IF v_list IS NULL OR v_list <= 0 THEN
      RAISE EXCEPTION 'catalog price required' USING ERRCODE = '23514';
    END IF;
    IF NOT public.manager_session_is_valid(p_business_id) THEN
      IF v_item ? 'line_total_gross'
         AND NULLIF(v_item->>'line_total_gross', '') IS NOT NULL
         AND (v_item->>'line_total_gross')::numeric IS DISTINCT FROM round(v_list * v_qty, 2) THEN
        RAISE EXCEPTION 'price override rejected' USING ERRCODE = '42501';
      END IF;
      IF v_item ? 'unit_price_gross'
         AND NULLIF(v_item->>'unit_price_gross', '') IS NOT NULL
         AND (v_item->>'unit_price_gross')::numeric IS DISTINCT FROM v_list THEN
        RAISE EXCEPTION 'price override rejected' USING ERRCODE = '42501';
      END IF;
      v_price := v_list;
      v_line_gross := round(v_list * v_qty, 2);
    END IF;

    v_client_list := v_item->'list_unit_gross';
    IF v_item ? 'list_unit_gross' THEN
      IF v_client_list = 'null'::jsonb THEN
        IF v_list IS NOT NULL THEN
          RAISE EXCEPTION 'list price does not match the catalog' USING ERRCODE = '23514';
        END IF;
      ELSIF v_list IS NULL OR (v_client_list #>> '{}')::numeric IS DISTINCT FROM v_list THEN
        RAISE EXCEPTION 'list price does not match the catalog' USING ERRCODE = '23514';
      END IF;
    END IF;

    v_line_net := round(v_line_gross / (1 + v_vat), 2);
    v_line_vat := v_line_gross - v_line_net;
    v_line_cost := CASE WHEN v_cost IS NULL THEN NULL ELSE round(v_cost * v_qty, 2) END;
    IF v_list IS NULL THEN
      v_discount := NULL;
      v_discount_percent := NULL;
    ELSE
      v_discount := round(v_list * v_qty, 2) - v_line_gross;
      IF v_discount > 0 THEN
        v_discount_percent := round((v_discount / round(v_list * v_qty, 2)) * 100, 4);
      ELSE
        v_discount := 0;
        v_discount_percent := 0;
      END IF;
    END IF;
    v_units := v_units + v_qty;
    v_gross := v_gross + v_line_gross;
    IF v_cost IS NULL THEN
      NULL;
    ELSE
      v_known_lines := v_known_lines + 1;
      v_known_cost := v_known_cost + v_line_cost;
    END IF;

    v_prepared := v_prepared || jsonb_build_array(jsonb_build_object(
      'position', v_index,
      'product_id', v_product,
      'quantity', v_qty,
      'unit_price_gross', v_price,
      'list_unit', v_list,
      'discount_ils', v_discount,
      'discount_percent', v_discount_percent,
      'axle', v_axle,
      'unit_cost', v_cost,
      'line_gross', v_line_gross,
      'line_net', v_line_net,
      'line_vat', v_line_vat,
      'line_cost', v_line_cost
    ));
  END LOOP;

  IF v_index <> jsonb_array_length(p_lines) THEN
    RAISE EXCEPTION 'invalid quick sale';
  END IF;

  v_net := round(v_gross / (1 + v_vat), 2);
  v_vat_amount := v_gross - v_net;

  INSERT INTO public.sale_transactions (
    business_id, idempotency_key, salesperson_employee_id, notes, vat_rate, created_by,
    line_count, units_total, revenue_gross_ils, revenue_net_ils, vat_amount_ils,
    known_cost_ex_vat_ils, cost_known_lines
  ) VALUES (
    p_business_id, p_idempotency_key, p_salesperson_employee_id,
    NULLIF(btrim(p_notes), ''), v_vat, v_uid,
    v_index, v_units, v_gross, v_net, v_vat_amount,
    CASE WHEN v_known_lines = 0 THEN NULL ELSE v_known_cost END,
    v_known_lines
  )
  ON CONFLICT (business_id, idempotency_key) DO NOTHING
  RETURNING id INTO v_txn;

  IF v_txn IS NULL THEN
    SELECT id INTO v_existing
    FROM public.sale_transactions
    WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
    RETURN jsonb_build_object('transaction_id', v_existing, 'replayed', true);
  END IF;

  FOR v_rec IN
    SELECT value AS item FROM jsonb_array_elements(v_prepared)
  LOOP
    v_item := v_rec.item;
    v_product := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    v_price := (v_item->>'unit_price_gross')::numeric;
    v_list := (v_item->>'list_unit')::numeric;
    v_discount := (v_item->>'discount_ils')::numeric;
    v_discount_percent := (v_item->>'discount_percent')::numeric;
    v_cost := (v_item->>'unit_cost')::numeric;
    v_index := (v_item->>'position')::integer;
    v_axle := v_item->>'axle';
    v_line_gross := (v_item->>'line_gross')::numeric;
    v_line_net := (v_item->>'line_net')::numeric;
    v_line_vat := (v_item->>'line_vat')::numeric;
    v_line_cost := (v_item->>'line_cost')::numeric;

    SELECT quantity INTO v_stock
    FROM public.products
    WHERE id = v_product AND business_id = p_business_id
    FOR UPDATE;
    IF v_stock IS NULL OR v_stock < v_qty THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;

    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      cost_snapshot_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent,
      notes, timestamp, reference_type, reference_id, source, is_reversal,
      quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_product, 'sale', -v_qty, 'ILS',
      v_cost, v_price, v_list, v_discount, v_discount_percent,
      'quick sale', now(), 'sale_transaction', v_txn, 'sale_transaction', false,
      v_stock, v_stock - v_qty,
      jsonb_build_object('stock_before', v_stock, 'stock_after', v_stock - v_qty)
    )
    RETURNING id INTO v_action;

    UPDATE public.products
    SET quantity = v_stock - v_qty, updated_at = now()
    WHERE id = v_product AND business_id = p_business_id;

    INSERT INTO public.sale_lines (
      business_id, transaction_id, product_id, position, quantity,
      unit_price_gross_ils, list_unit_gross_ils, discount_ils, discount_percent,
      vat_rate, unit_cost_ils,
      line_revenue_gross_ils, line_revenue_net_ils, line_vat_ils, line_cost_ex_vat_ils,
      inventory_action_id, axle
    ) VALUES (
      p_business_id, v_txn, v_product, v_index, v_qty,
      v_price, v_list, v_discount, v_discount_percent,
      v_vat, v_cost,
      v_line_gross, v_line_net, v_line_vat, v_line_cost,
      v_action, v_axle
    );
  END LOOP;

  RETURN jsonb_build_object('transaction_id', v_txn, 'replayed', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_legacy_sale(p_business_id uuid, p_product_id uuid, p_quantity integer, p_sale_total_ils numeric, p_idempotency_key uuid, p_notes text DEFAULT NULL::text, p_salesperson_employee_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_existing uuid;
  v_quantity integer;
  v_price numeric;
  v_cost numeric;
  v_list_total numeric;
  v_discount numeric;
  v_discount_percent numeric;
  v_active boolean;
  v_action_id uuid;
  v_sale_total numeric;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL OR p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'invalid legacy sale';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'invalid quantity';
  END IF;
  IF p_sale_total_ils IS NOT NULL AND p_sale_total_ils <= 0 THEN
    RAISE EXCEPTION 'invalid sale total';
  END IF;
  IF p_notes IS NOT NULL AND length(p_notes) > 2000 THEN
    RAISE EXCEPTION 'notes are too long';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  -- Same key is the same sale. A changed quantity or product needs a new key.
  PERFORM pg_advisory_xact_lock(
    hashtextextended(p_business_id::text || ':legacy-sale:' || p_idempotency_key::text, 0)
  );

  SELECT id INTO v_existing
  FROM public.inventory_actions
  WHERE business_id = p_business_id
    AND reference_type = 'legacy_sale_request'
    AND reference_id = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    SELECT quantity INTO v_quantity
    FROM public.products
    WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object(
      'action_id', v_existing,
      'replayed', true,
      'product_id', p_product_id,
      'new_quantity', v_quantity
    );
  END IF;

  -- An id is checked whenever the client sends one. Null stays allowed until
  -- migration B. The signed-in user is never stored as the salesperson.
  IF p_salesperson_employee_id IS NOT NULL THEN
    SELECT e.is_active INTO v_active
    FROM public.employees e
    WHERE e.id = p_salesperson_employee_id
      AND e.business_id = p_business_id;
    IF v_active IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'salesperson must be an active employee of this business'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- A missing catalog price stays null. It is not stored as 0 and it does
  -- not create a discount. Cost is not coerced: null stays unknown, and 0
  -- stays a real zero.
  SELECT quantity, price, cost
  INTO v_quantity, v_price, v_cost
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found';
  END IF;
  IF COALESCE(v_quantity, 0) < p_quantity THEN
    RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
  END IF;

  v_sale_total := p_sale_total_ils;
  IF NOT public.manager_session_is_valid(p_business_id) THEN
    IF v_price IS NULL OR v_price <= 0 THEN
      RAISE EXCEPTION 'catalog price required' USING ERRCODE = '23514';
    END IF;
    IF p_sale_total_ils IS NOT NULL
       AND p_sale_total_ils IS DISTINCT FROM round(v_price * p_quantity, 2) THEN
      RAISE EXCEPTION 'price override rejected' USING ERRCODE = '42501';
    END IF;
    v_sale_total := round(v_price * p_quantity, 2);
  END IF;
  IF v_sale_total IS NULL OR v_sale_total <= 0 THEN
    RAISE EXCEPTION 'invalid sale total';
  END IF;

  IF v_price IS NULL THEN
    v_list_total := NULL;
    v_discount := NULL;
    v_discount_percent := NULL;
  ELSE
    v_list_total := v_price * p_quantity;
    v_discount := v_list_total - v_sale_total;
    IF v_discount > 0 AND v_list_total > 0 THEN
      v_discount_percent := (v_discount / v_list_total) * 100;
    ELSE
      v_discount := 0;
      v_discount_percent := 0;
    END IF;
  END IF;

  BEGIN
    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      sale_total_ils, sale_unit_ils, list_unit_ils, cost_snapshot_ils,
      discount_ils, discount_percent, notes, timestamp,
      salesperson_employee_id, source, reference_type, reference_id, is_reversal,
      quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, p_product_id, 'sale', -p_quantity, 'ILS',
      v_sale_total, v_sale_total / p_quantity, v_price, v_cost,
      v_discount, v_discount_percent,
      COALESCE(NULLIF(btrim(p_notes), ''), 'מכירה של ' || p_quantity::text || ' יחידות'),
      now(),
      p_salesperson_employee_id, 'legacy_sale', 'legacy_sale_request', p_idempotency_key, false,
      v_quantity, v_quantity - p_quantity,
      jsonb_build_object('stock_before', v_quantity, 'stock_after', v_quantity - p_quantity)
    )
    RETURNING id INTO v_action_id;

    UPDATE public.products
    SET quantity = COALESCE(quantity, 0) - p_quantity,
        updated_at = now()
    WHERE id = p_product_id
      AND business_id = p_business_id
      AND COALESCE(quantity, 0) >= p_quantity;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
    END IF;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_existing
    FROM public.inventory_actions
    WHERE business_id = p_business_id
      AND reference_type = 'legacy_sale_request'
      AND reference_id = p_idempotency_key;
    IF v_existing IS NULL THEN
      RAISE;
    END IF;
    SELECT quantity INTO v_quantity
    FROM public.products
    WHERE id = p_product_id AND business_id = p_business_id;
    RETURN jsonb_build_object(
      'action_id', v_existing,
      'replayed', true,
      'product_id', p_product_id,
      'new_quantity', v_quantity
    );
  END;

  RETURN jsonb_build_object(
    'action_id', v_action_id,
    'replayed', false,
    'product_id', p_product_id,
    'new_quantity', COALESCE(v_quantity, 0) - p_quantity
  );
END;
$function$;

COMMIT;