CREATE OR REPLACE FUNCTION public.import_quantity_in_transit(p_business_id uuid, p_product_ids uuid[])
 RETURNS TABLE(product_id uuid, quantity_in_transit bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  -- quantity-only read model: any active member of the tenant may see it.
  IF NOT (
    public.is_business_member(p_business_id, auth.uid())
    OR public.has_role_or_higher('admin'::user_role, auth.uid())
  ) THEN
    RAISE EXCEPTION 'Access denied' USING ERRCODE = '42501';
  END IF;

  IF p_product_ids IS NULL OR array_length(p_product_ids, 1) IS NULL THEN
    RETURN;
  END IF;
  IF array_length(p_product_ids, 1) > 100 THEN
    RAISE EXCEPTION 'Too many product ids (max 100)';
  END IF;

  RETURN QUERY
  SELECT i.product_id,
         SUM(GREATEST(i.ordered_quantity - i.received_quantity - i.not_arriving_quantity, 0))::bigint
  FROM public.import_order_items i
  JOIN public.import_orders o ON o.id = i.import_order_id
  WHERE i.business_id = p_business_id
    AND i.product_id = ANY(p_product_ids)
    AND i.item_status <> 'cancelled'
    AND o.status NOT IN ('completed', 'cancelled')
  GROUP BY i.product_id
  HAVING SUM(GREATEST(i.ordered_quantity - i.received_quantity - i.not_arriving_quantity, 0)) > 0;
END;
$function$
;
