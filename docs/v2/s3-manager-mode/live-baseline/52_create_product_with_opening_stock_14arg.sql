CREATE OR REPLACE FUNCTION public.create_product_with_opening_stock(p_operation_id uuid, p_business_id uuid, p_name text, p_barcode text DEFAULT NULL::text, p_price numeric DEFAULT NULL::numeric, p_cost numeric DEFAULT NULL::numeric, p_location text DEFAULT NULL::text, p_expiration_date date DEFAULT NULL::date, p_image text DEFAULT NULL::text, p_product_category_id uuid DEFAULT NULL::uuid, p_supplier_id uuid DEFAULT NULL::uuid, p_quantity integer DEFAULT 0, p_low_stock_threshold integer DEFAULT NULL::integer, p_enable_whatsapp_supplier_notification boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_product_id uuid;
  v_stock jsonb;
BEGIN
  IF v_caller IS NULL OR p_operation_id IS NULL OR p_business_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF NOT public.is_active_business_actor(p_business_id, v_caller) THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF p_name IS NULL OR btrim(p_name) = '' THEN
    RAISE EXCEPTION 'Product name is required';
  END IF;
  IF p_quantity IS NULL OR p_quantity < 0 OR p_quantity <> trunc(p_quantity) THEN
    RAISE EXCEPTION 'invalid quantity';
  END IF;

  SELECT id INTO v_product_id
  FROM public.products
  WHERE business_id = p_business_id AND opening_operation_id = p_operation_id
  FOR UPDATE;

  IF v_product_id IS NULL THEN
    INSERT INTO public.products (
      name, barcode, quantity, cost, price, location, expiration_date, image,
      business_id, created_by, supplier_id, product_category_id,
      enable_whatsapp_supplier_notification, opening_operation_id
    ) VALUES (
      btrim(p_name), NULLIF(btrim(p_barcode), ''), 0, p_cost, p_price, p_location,
      p_expiration_date, p_image, p_business_id, v_caller, p_supplier_id,
      p_product_category_id, COALESCE(p_enable_whatsapp_supplier_notification, false),
      p_operation_id
    )
    ON CONFLICT (business_id, opening_operation_id) WHERE opening_operation_id IS NOT NULL
    DO NOTHING
    RETURNING id INTO v_product_id;

    IF v_product_id IS NULL THEN
      SELECT id INTO v_product_id
      FROM public.products
      WHERE business_id = p_business_id AND opening_operation_id = p_operation_id;
    END IF;
  END IF;

  IF v_product_id IS NULL THEN
    RAISE EXCEPTION 'Product was not created';
  END IF;

  IF p_quantity > 0 THEN
    IF p_cost IS NULL THEN
      v_stock := public.execute_inventory_transaction(
        p_business_id, v_caller, v_product_id, 'adjust', p_quantity,
        NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
        'הוספת מוצר חדש עם ' || p_quantity || ' יחידות ראשוניות',
        'product_opening', 'editor_operation', p_operation_id, NULL
      );
    ELSE
      v_stock := public.execute_inventory_transaction(
        p_business_id, v_caller, v_product_id, 'add', p_quantity,
        NULL, NULL, NULL, NULL, NULL, NULL, p_cost, p_cost * p_quantity, p_supplier_id,
        'הוספת מוצר חדש עם ' || p_quantity || ' יחידות ראשוניות',
        'product_opening', 'editor_operation', p_operation_id, NULL
      );
    END IF;
  END IF;

  IF p_low_stock_threshold IS NOT NULL THEN
    INSERT INTO public.product_thresholds (product_id, business_id, low_stock_threshold)
    VALUES (v_product_id, p_business_id, p_low_stock_threshold)
    ON CONFLICT (product_id) DO UPDATE
      SET low_stock_threshold = EXCLUDED.low_stock_threshold,
          updated_at = now();
  END IF;

  RETURN jsonb_build_object(
    'product_id', v_product_id,
    'replayed', COALESCE(v_stock->>'replayed', 'false')::boolean
  );
END;
$function$
