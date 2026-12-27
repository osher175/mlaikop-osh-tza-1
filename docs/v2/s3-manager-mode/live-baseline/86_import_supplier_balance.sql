CREATE OR REPLACE FUNCTION public.import_supplier_balance(p_import_order_id uuid)
 RETURNS TABLE(business_id uuid, import_order_id uuid, currency_code text, goods_amount numeric, paid_amount numeric, balance_amount numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_business uuid;
  v_currency text;
  v_commercial text;
BEGIN
  SELECT o.business_id, o.currency_code, o.commercial_status
    INTO v_business, v_currency, v_commercial
  FROM public.import_orders o
  WHERE o.id = p_import_order_id;

  IF v_business IS NULL
     OR auth.uid() IS NULL
     OR public.is_business_member(v_business, auth.uid()) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  business_id := v_business;
  import_order_id := p_import_order_id;
  currency_code := v_currency;

  IF v_commercial = 'confirmed' THEN
    SELECT COALESCE(SUM(i.supplier_unit_cost * i.ordered_quantity), 0)
      INTO goods_amount
    FROM public.import_order_items i
    WHERE i.import_order_id = p_import_order_id
      AND i.business_id = v_business
      AND i.currency_code = v_currency;
  ELSE
    goods_amount := 0;
  END IF;

  SELECT COALESCE(SUM(p.amount), 0)
    INTO paid_amount
  FROM public.import_payments p
  WHERE p.import_order_id = p_import_order_id
    AND p.business_id = v_business
    AND p.payment_status = 'paid'
    AND p.import_cost_id IS NULL
    AND p.currency_code = v_currency
    AND p.payment_type IN ('deposit', 'balance', 'partial', 'supplier_payment');

  balance_amount := goods_amount - paid_amount;
  RETURN NEXT;
END;
$function$
;
