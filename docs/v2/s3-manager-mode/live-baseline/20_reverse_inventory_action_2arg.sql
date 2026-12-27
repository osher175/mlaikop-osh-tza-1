CREATE OR REPLACE FUNCTION public.reverse_inventory_action(p_action_id uuid, p_reactivate boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_action RECORD;
  v_user UUID := auth.uid();
  v_is_member BOOLEAN;
  v_is_admin BOOLEAN;
  v_before INTEGER;
  v_archived timestamptz;
  v_new_qty INTEGER;
  v_reversal_id UUID;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT * INTO v_action FROM public.inventory_actions WHERE id = p_action_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Action not found';
  END IF;

  IF v_action.is_reversal THEN
    RAISE EXCEPTION 'Cannot reverse a reversal';
  END IF;
  IF v_action.reversed_at IS NOT NULL THEN
    RAISE EXCEPTION 'Action already reversed';
  END IF;
  IF v_action.action_type NOT IN ('remove','sale') THEN
    RAISE EXCEPTION 'Only sales/removals can be reversed via this action';
  END IF;
  IF now() - v_action.timestamp > interval '10 minutes' THEN
    RAISE EXCEPTION 'Undo window (10 minutes) has expired';
  END IF;

  -- Membership is the business boundary. A global has_role(admin) grant does
  -- not reverse another business. A revoked business_users row blocks the
  -- original actor as well. A user who is only in user_businesses, or an
  -- approved member, can still reverse their own action. An approved
  -- owner or admin of this business can reverse another member's action.
  SELECT (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = v_action.business_id AND b.owner_id = v_user
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users bu
      WHERE bu.business_id = v_action.business_id
        AND bu.user_id = v_user
        AND bu.status = 'approved'
    )
    OR (
      EXISTS (
        SELECT 1 FROM public.user_businesses ub
        WHERE ub.business_id = v_action.business_id AND ub.user_id = v_user
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.business_users bu
        WHERE bu.business_id = v_action.business_id
          AND bu.user_id = v_user
          AND bu.status IS DISTINCT FROM 'approved'
      )
    )
  ) INTO v_is_member;

  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = v_action.business_id AND b.owner_id = v_user
  ) OR EXISTS (
    SELECT 1 FROM public.business_users bu
    WHERE bu.business_id = v_action.business_id
      AND bu.user_id = v_user
      AND bu.status = 'approved'
      AND bu.role IN ('owner', 'admin')
  ) INTO v_is_admin;

  IF v_is_member IS DISTINCT FROM true
     OR (v_action.user_id IS DISTINCT FROM v_user AND v_is_admin IS DISTINCT FROM true) THEN
    RAISE EXCEPTION 'Not authorized to reverse this action';
  END IF;

  SELECT quantity, archived_at INTO v_before, v_archived
  FROM public.products
  WHERE id = v_action.product_id AND business_id = v_action.business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found';
  END IF;
  IF v_archived IS NOT NULL AND (-v_action.quantity_changed) IS DISTINCT FROM 0 THEN
    IF NOT COALESCE(p_reactivate, false) THEN
      RAISE EXCEPTION 'ARCHIVED_PRODUCT: המוצר בארכיון. יש לאשר החזרה לפעילות לפני השבת המלאי.'
        USING ERRCODE = 'P0001';
    END IF;
    PERFORM public.reactivate_product(v_action.product_id, 'החזרה לפעילות לצורך ביטול מכירה');
  END IF;
  v_new_qty := v_before - v_action.quantity_changed;

  INSERT INTO public.inventory_actions (
    business_id, user_id, product_id, action_type, quantity_changed,
    currency, sale_total_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent,
    cost_snapshot_ils, notes, timestamp,
    is_reversal, reverses_action_id, quantity_before, quantity_after, reference_meta
  ) VALUES (
    v_action.business_id, v_user, v_action.product_id, v_action.action_type,
    -v_action.quantity_changed,
    v_action.currency, v_action.sale_total_ils, v_action.sale_unit_ils, v_action.list_unit_ils,
    v_action.discount_ils, v_action.discount_percent, v_action.cost_snapshot_ils,
    'ביטול פעולה', now(),
    true, v_action.id, v_before, v_new_qty,
    jsonb_build_object('stock_before', v_before, 'stock_after', v_new_qty)
  )
  RETURNING id INTO v_reversal_id;

  UPDATE public.products
    SET quantity = v_new_qty,
        updated_at = now()
    WHERE id = v_action.product_id AND business_id = v_action.business_id;

  UPDATE public.inventory_actions
    SET reversed_at = now(), reversed_by = v_user
    WHERE id = v_action.id;

  RETURN jsonb_build_object(
    'success', true,
    'reversal_id', v_reversal_id,
    'action_id', v_action.id,
    'new_quantity', v_new_qty
  );
END;
$function$
