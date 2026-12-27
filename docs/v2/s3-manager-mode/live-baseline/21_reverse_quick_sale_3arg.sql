CREATE OR REPLACE FUNCTION public.reverse_quick_sale(p_business_id uuid, p_transaction_id uuid, p_reactivate boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_status text;
  v_created_by uuid;
  v_allowed boolean;
  v_line record;
  v_before integer;
  v_archived timestamptz;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_transaction_id IS NULL THEN
    RAISE EXCEPTION 'invalid reversal';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = p_business_id
      AND bu.user_id = v_uid
      AND bu.status IS DISTINCT FROM 'approved'
  ) THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  SELECT status, created_by INTO v_status, v_created_by
  FROM public.sale_transactions
  WHERE id = p_transaction_id AND business_id = p_business_id
  FOR UPDATE;
  IF v_status IS NULL THEN
    RAISE EXCEPTION 'sale not found';
  END IF;

  v_allowed := v_created_by = v_uid
    OR EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = p_business_id AND b.owner_id = v_uid
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users bu
      WHERE bu.business_id = p_business_id
        AND bu.user_id = v_uid
        AND bu.status = 'approved'
        AND bu.role IN ('owner', 'admin')
    );
  IF v_allowed IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF v_status = 'reversed' THEN
    RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', true);
  END IF;

  PERFORM a.id
  FROM public.inventory_actions a
  WHERE a.business_id = p_business_id
    AND a.id IN (
      SELECT l.inventory_action_id
      FROM public.sale_lines l
      WHERE l.transaction_id = p_transaction_id AND l.business_id = p_business_id
    )
  ORDER BY a.id
  FOR UPDATE;

  IF EXISTS (
    SELECT 1
    FROM public.inventory_actions r
    JOIN public.sale_lines l
      ON l.inventory_action_id::text = r.reference_meta->>'original_action_id'
     AND l.business_id = r.business_id
    WHERE r.business_id = p_business_id
      AND r.reference_type = 'customer_return'
      AND l.transaction_id = p_transaction_id
  ) THEN
    RAISE EXCEPTION 'full reversal is closed after a partial return' USING ERRCODE = '23514';
  END IF;

  PERFORM p.id
  FROM public.products p
  JOIN public.sale_lines l ON l.product_id = p.id AND l.business_id = p.business_id
  WHERE l.transaction_id = p_transaction_id AND l.business_id = p_business_id
  ORDER BY p.id
  FOR UPDATE;

  PERFORM set_config('mlaiko.quick_sale_reversal', 'on', true);

  FOR v_line IN
    SELECT product_id, quantity, inventory_action_id, unit_cost_ils
    FROM public.sale_lines
    WHERE transaction_id = p_transaction_id AND business_id = p_business_id
    ORDER BY position
  LOOP
    SELECT quantity, archived_at INTO v_before, v_archived
    FROM public.products
    WHERE id = v_line.product_id AND business_id = p_business_id
    FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'product missing; reversal aborted';
    END IF;
    IF v_archived IS NOT NULL AND v_line.quantity IS DISTINCT FROM 0 THEN
      IF NOT COALESCE(p_reactivate, false) THEN
        RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
          USING ERRCODE = 'P0001';
      END IF;
      PERFORM public.reactivate_product(v_line.product_id, 'החזרה לפעילות לצורך ביטול מכירה');
    END IF;

    INSERT INTO public.inventory_actions (
      business_id, user_id, product_id, action_type, quantity_changed, currency,
      cost_snapshot_ils, notes, timestamp, reference_type, reference_id, source,
      is_reversal, reverses_action_id, quantity_before, quantity_after, reference_meta
    ) VALUES (
      p_business_id, v_uid, v_line.product_id, 'sale', v_line.quantity, 'ILS',
      v_line.unit_cost_ils, 'quick sale reversal', now(),
      'sale_transaction', p_transaction_id, 'sale_transaction',
      true, v_line.inventory_action_id, v_before, v_before + v_line.quantity,
      jsonb_build_object('stock_before', v_before, 'stock_after', v_before + v_line.quantity)
    );

    UPDATE public.products
    SET quantity = v_before + v_line.quantity,
        updated_at = now()
    WHERE id = v_line.product_id AND business_id = p_business_id;

    UPDATE public.inventory_actions
    SET reversed_at = now(),
        reversed_by = v_uid
    WHERE id = v_line.inventory_action_id
      AND business_id = p_business_id
      AND reversed_at IS NULL
      AND reference_type = 'sale_transaction'
      AND reference_id = p_transaction_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'sale movement missing; reversal aborted';
    END IF;
  END LOOP;

  UPDATE public.sale_transactions
  SET status = 'reversed',
      reversed_at = now(),
      reversed_by = v_uid
  WHERE id = p_transaction_id
    AND business_id = p_business_id
    AND status = 'completed';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'sale reversal was not recorded';
  END IF;

  RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', false);
END;
$function$
