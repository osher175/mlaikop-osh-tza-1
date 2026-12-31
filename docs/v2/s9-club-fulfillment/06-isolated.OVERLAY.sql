-- Disposable S9 overlay. Never run against production.
-- Adds seller, settlement-adjacent sale objects, and a reversible sale stub
-- so isolated fulfillment can run on the allocation fixture.

CREATE TABLE IF NOT EXISTS public.employees (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  display_name text NOT NULL,
  is_active boolean NOT NULL DEFAULT true
);

INSERT INTO public.employees (id, business_id, display_name, is_active) VALUES
  ('50000000-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Seller A', true),
  ('50000000-0000-0000-0000-000000000099', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Inactive', false)
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.sale_transactions
  ADD COLUMN IF NOT EXISTS salesperson_employee_id uuid,
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'completed';

CREATE OR REPLACE FUNCTION public.complete_quick_sale(
  p_business_id uuid,
  p_idempotency_key uuid,
  p_salesperson_employee_id uuid,
  p_notes text,
  p_lines jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing uuid;
  v_txn uuid;
  v_product uuid;
  v_qty integer;
  v_stock integer;
  v_price numeric;
  v_cost numeric;
  v_total numeric(14,2);
  v_net numeric(14,2);
  v_vat numeric(14,2);
  v_active boolean;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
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
  v_product := (p_lines->0->>'product_id')::uuid;
  v_qty := (p_lines->0->>'quantity')::integer;
  SELECT quantity, price, cost INTO v_stock, v_price, v_cost FROM public.products
  WHERE id = v_product AND business_id = p_business_id FOR UPDATE;
  IF v_stock IS NULL OR v_stock < v_qty THEN
    RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
  END IF;
  IF NULLIF(p_lines->0->>'line_total_gross', '') IS NOT NULL THEN
    v_total := round((p_lines->0->>'line_total_gross')::numeric, 2);
  ELSIF NULLIF(p_lines->0->>'unit_price_gross', '') IS NOT NULL THEN
    v_total := round((p_lines->0->>'unit_price_gross')::numeric * v_qty, 2);
  ELSE
    v_total := round(COALESCE(v_price, 0) * v_qty, 2);
  END IF;
  IF v_price IS NULL OR v_price <= 0 THEN
    IF current_setting('mlaiko.club_fulfillment_sale', true) IS DISTINCT FROM 'on' THEN
      RAISE EXCEPTION 'catalog price required' USING ERRCODE = '23514';
    END IF;
    v_price := COALESCE(
      NULLIF(current_setting('mlaiko.club_fulfillment_list_unit', true), '')::numeric,
      CASE WHEN v_qty > 0 THEN round(v_total / v_qty, 2) ELSE 0 END
    );
  END IF;
  v_net := round(v_total / 1.18, 2);
  v_vat := v_total - v_net;
  INSERT INTO public.sale_transactions (
    business_id, idempotency_key, revenue_gross_ils, revenue_net_ils,
    vat_amount_ils, cost_snapshot_ils, catalog_unit_price_ils, salesperson_employee_id
  ) VALUES (
    p_business_id, p_idempotency_key, v_total, v_net, v_vat,
    CASE WHEN v_cost IS NULL THEN NULL ELSE round(v_cost * v_qty, 2) END,
    v_price, p_salesperson_employee_id
  )
  RETURNING id INTO v_txn;
  UPDATE public.products
  SET quantity = v_stock - v_qty, updated_at = now()
  WHERE id = v_product AND business_id = p_business_id;
  RETURN jsonb_build_object('transaction_id', v_txn, 'replayed', false);
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_quick_sale(
  p_business_id uuid,
  p_transaction_id uuid,
  p_reactivate boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_status text;
  v_product uuid;
  v_qty integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  SELECT status INTO v_status
  FROM public.sale_transactions
  WHERE id = p_transaction_id AND business_id = p_business_id
  FOR UPDATE;
  IF v_status IS NULL THEN
    RAISE EXCEPTION 'sale not found';
  END IF;
  IF to_regclass('public.club_inventory_allocations') IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM public.club_inventory_allocations
       WHERE sale_transaction_id = p_transaction_id
         AND business_id = p_business_id
         AND status = 'fulfilled'
     ) THEN
    RAISE EXCEPTION 'club allocation sale cannot be reversed' USING ERRCODE = '23514';
  END IF;
  IF v_status = 'reversed' THEN
    RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', true);
  END IF;
  SELECT (NULL) INTO v_product;
  UPDATE public.sale_transactions SET status = 'reversed' WHERE id = p_transaction_id;
  RETURN jsonb_build_object('transaction_id', p_transaction_id, 'replayed', false);
END;
$$;

GRANT EXECUTE ON FUNCTION public.reverse_quick_sale(uuid, uuid, boolean) TO authenticated;
