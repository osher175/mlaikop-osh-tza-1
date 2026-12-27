CREATE OR REPLACE FUNCTION public.archive_product(p_product_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_row public.products%ROWTYPE;
  v_reason text := NULLIF(btrim(COALESCE(p_reason, '')), '');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501';
  END IF;
  IF v_reason IS NOT NULL AND length(v_reason) > 200 THEN
    RAISE EXCEPTION 'archive reason is too long' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row
  FROM public.products
  WHERE id = p_product_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;
  IF public.is_active_business_actor(v_row.business_id, auth.uid()) IS DISTINCT FROM true
     OR public.can_business_write(v_row.business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'product not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_row.archived_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'product_id', v_row.id,
      'business_id', v_row.business_id,
      'archived_at', v_row.archived_at,
      'quantity', v_row.quantity,
      'quantity_written_off', false,
      'replayed', true
    );
  END IF;

  IF v_row.quantity > 0 THEN
    RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם מלאי רשום. יש לאפס את הכמות דרך התאמת מלאי או החזרה לספק לפני הארכיון.'
      USING ERRCODE = '23514';
  END IF;
  IF v_row.quantity < 0 THEN
    RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם כמות שלילית. יש ליישב את הכמות דרך התאמת מלאי לפני הארכיון.'
      USING ERRCODE = '23514';
  END IF;

  IF to_regclass('public.purchase_order_lines') IS NOT NULL
     AND to_regclass('public.purchase_orders') IS NOT NULL THEN
    PERFORM l.id
    FROM public.purchase_order_lines l
    JOIN public.purchase_orders o
      ON o.id = l.purchase_order_id
     AND o.business_id = l.business_id
    WHERE l.business_id = v_row.business_id
      AND l.product_id = v_row.id
      AND o.status IN ('awaiting_receipt', 'partially_received')
    FOR UPDATE OF l;
    IF EXISTS (
      SELECT 1
      FROM public.purchase_order_lines l
      JOIN public.purchase_orders o
        ON o.id = l.purchase_order_id
       AND o.business_id = l.business_id
      WHERE l.business_id = v_row.business_id
        AND l.product_id = v_row.id
        AND l.received_qty < l.ordered_qty
        AND o.status IN ('awaiting_receipt', 'partially_received')
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם יתרת הזמנת רכש פתוחה. יש להשלים או לבטל את ההזמנה לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF to_regclass('public.import_order_items') IS NOT NULL THEN
    PERFORM i.id
    FROM public.import_order_items i
    WHERE i.business_id = v_row.business_id
      AND i.product_id = v_row.id
      AND i.item_status NOT IN ('cancelled', 'received')
    FOR UPDATE;
    IF EXISTS (
      SELECT 1
      FROM public.import_order_items i
      WHERE i.business_id = v_row.business_id
        AND i.product_id = v_row.id
        AND i.item_status NOT IN ('cancelled', 'received')
        AND i.ordered_quantity - i.received_quantity - COALESCE(i.not_arriving_quantity, 0) > 0
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם יתרת הזמנת יבוא פתוחה. יש להשלים או לבטל את ההזמנה לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  IF to_regclass('public.inventory_reservations') IS NOT NULL THEN
    IF (
      SELECT count(*) FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'inventory_reservations'
        AND (
          (column_name = 'business_id' AND data_type = 'uuid')
          OR (column_name = 'product_id' AND data_type = 'uuid')
          OR (column_name = 'remaining_quantity' AND data_type = 'integer')
        )
    ) IS DISTINCT FROM 3 THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר כי תשתית השריונים אינה שלמה.'
        USING ERRCODE = '55000';
    END IF;
    PERFORM r.ctid
    FROM public.inventory_reservations r
    WHERE r.business_id = v_row.business_id
      AND r.product_id = v_row.id
    FOR UPDATE;
    IF EXISTS (
      SELECT 1 FROM public.inventory_reservations r
      WHERE r.business_id = v_row.business_id
        AND r.product_id = v_row.id
        AND r.remaining_quantity > 0
    ) THEN
      RAISE EXCEPTION 'לא ניתן להעביר לארכיון מוצר עם שריון מלאי פתוח. יש לשחרר את השריון לפני הארכיון.'
        USING ERRCODE = '23514';
    END IF;
  END IF;

  UPDATE public.products
  SET archived_at = now(),
      archived_by = auth.uid(),
      archive_reason = v_reason,
      updated_at = now()
  WHERE id = v_row.id
    AND business_id = v_row.business_id
  RETURNING * INTO v_row;

  RETURN jsonb_build_object(
    'product_id', v_row.id,
    'business_id', v_row.business_id,
    'archived_at', v_row.archived_at,
    'quantity', v_row.quantity,
    'quantity_written_off', false,
    'replayed', false
  );
END;
$function$
