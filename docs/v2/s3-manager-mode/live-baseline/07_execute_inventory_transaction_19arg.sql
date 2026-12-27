CREATE OR REPLACE FUNCTION public.execute_inventory_transaction(p_business_id uuid, p_user_id uuid, p_product_id uuid, p_action_type text, p_quantity_changed integer, p_sale_total_ils numeric DEFAULT NULL::numeric, p_sale_unit_ils numeric DEFAULT NULL::numeric, p_list_unit_ils numeric DEFAULT NULL::numeric, p_discount_ils numeric DEFAULT NULL::numeric, p_discount_percent numeric DEFAULT NULL::numeric, p_cost_snapshot_ils numeric DEFAULT NULL::numeric, p_purchase_unit_ils numeric DEFAULT NULL::numeric, p_purchase_total_ils numeric DEFAULT NULL::numeric, p_supplier_id uuid DEFAULT NULL::uuid, p_notes text DEFAULT NULL::text, p_source text DEFAULT NULL::text, p_reference_type text DEFAULT NULL::text, p_reference_id uuid DEFAULT NULL::uuid, p_reference_meta jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller UUID := auth.uid();
  v_actor UUID;
  v_current_quantity INTEGER;
  v_current_cost NUMERIC;
  v_stored_cost NUMERIC;
  v_new_quantity INTEGER;
  v_new_cost NUMERIC;
  v_action_id UUID;
BEGIN
  IF v_caller IS NULL THEN
    IF current_setting('role', true) = 'service_role'
       OR current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
      v_actor := p_user_id;
    ELSE
      RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
    END IF;
  ELSE
    v_actor := v_caller;
  END IF;

  IF v_actor IS NULL OR p_business_id IS NULL THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF v_caller IS NOT NULL
     AND NOT public.is_active_business_actor(p_business_id, v_caller) THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF p_action_type NOT IN ('add', 'remove', 'adjust') THEN
    RAISE EXCEPTION 'Invalid action_type: %. Must be "add", "remove" or "adjust"', p_action_type;
  END IF;

  IF p_action_type = 'remove' THEN
    IF p_sale_total_ils IS NULL OR p_cost_snapshot_ils IS NULL THEN
      RAISE EXCEPTION 'Sale (remove) requires sale_total_ils and cost_snapshot_ils';
    END IF;
  ELSIF p_action_type = 'add' THEN
    IF p_purchase_unit_ils IS NULL THEN
      RAISE EXCEPTION 'Purchase (add) requires purchase_unit_ils';
    END IF;
  END IF;

  SELECT quantity, cost
  INTO v_current_quantity, v_stored_cost
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found: %', p_product_id;
  END IF;

  v_new_quantity := v_current_quantity + p_quantity_changed;

  IF v_new_quantity < 0 THEN
    RAISE EXCEPTION 'Insufficient stock. Current: %, Requested change: %', v_current_quantity, p_quantity_changed;
  END IF;

  -- A purchase keeps the production weighted average. NULL is used as zero only
  -- inside that existing addition formula. A sale or adjustment does not write
  -- a cost, so an unknown cost stays NULL and a real zero stays zero.
  IF p_action_type = 'add' AND p_quantity_changed > 0 THEN
    v_current_cost := COALESCE(v_stored_cost, 0);
    IF v_new_quantity > 0 THEN
      v_new_cost := ((v_current_quantity * v_current_cost) + (p_quantity_changed * p_purchase_unit_ils)) / v_new_quantity;
    ELSE
      v_new_cost := p_purchase_unit_ils;
    END IF;
  ELSE
    v_current_cost := v_stored_cost;
    v_new_cost := v_stored_cost;
  END IF;

  INSERT INTO public.inventory_actions (
    id, business_id, user_id, product_id, action_type, quantity_changed, currency,
    sale_total_ils, sale_unit_ils, list_unit_ils, discount_ils, discount_percent, cost_snapshot_ils,
    purchase_unit_ils, purchase_total_ils, supplier_id, notes, timestamp,
    source, reference_type, reference_id, reference_meta,
    quantity_before, quantity_after
  ) VALUES (
    gen_random_uuid(), p_business_id, v_actor, p_product_id, p_action_type, p_quantity_changed, 'ILS',
    CASE WHEN p_action_type = 'remove' THEN p_sale_total_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_sale_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_list_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_discount_ils ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_discount_percent ELSE NULL END,
    CASE WHEN p_action_type = 'remove' THEN p_cost_snapshot_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_purchase_unit_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_purchase_total_ils ELSE NULL END,
    CASE WHEN p_action_type = 'add' THEN p_supplier_id ELSE NULL END,
    p_notes, now(),
    p_source, p_reference_type, p_reference_id, p_reference_meta,
    v_current_quantity, v_new_quantity
  )
  RETURNING id INTO v_action_id;

  PERFORM set_config('mlaiko.cost_source', CASE WHEN p_action_type = 'add' AND p_quantity_changed > 0 THEN 'inventory_purchase' ELSE '' END, true);
  PERFORM set_config('mlaiko.cost_reference_type', COALESCE(p_reference_type, ''), true);
  PERFORM set_config('mlaiko.cost_reference_id', COALESCE(p_reference_id::text, ''), true);

  IF p_action_type = 'add' AND p_quantity_changed > 0 THEN
    UPDATE public.products
    SET quantity = v_new_quantity,
        cost = v_new_cost,
        updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id;
  ELSE
    UPDATE public.products
    SET quantity = v_new_quantity,
        updated_at = now()
    WHERE id = p_product_id AND business_id = p_business_id;
  END IF;

  PERFORM set_config('mlaiko.cost_source', '', true);
  PERFORM set_config('mlaiko.cost_reference_type', '', true);
  PERFORM set_config('mlaiko.cost_reference_id', '', true);

  RETURN jsonb_build_object(
    'success', true,
    'action_id', v_action_id,
    'product_id', p_product_id,
    'action_type', p_action_type,
    'old_quantity', v_current_quantity,
    'new_quantity', v_new_quantity,
    'old_cost', v_stored_cost,
    'new_cost', v_new_cost,
    'quantity_changed', p_quantity_changed
  );
END;
$function$
