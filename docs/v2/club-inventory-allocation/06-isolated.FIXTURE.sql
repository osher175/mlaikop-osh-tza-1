-- Disposable schema for club inventory allocation. Never run this against production.
SET check_function_bodies = off;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

DO $$ BEGIN CREATE ROLE authenticated; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE anon; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role; EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE TABLE public.businesses (
  id uuid PRIMARY KEY
);

CREATE OR REPLACE FUNCTION public.is_business_member(p_business_id uuid, p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT p_business_id IS NOT NULL AND p_user_id IS NOT NULL $$;

CREATE OR REPLACE FUNCTION public.can_business_write(p_business_id uuid)
RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT p_business_id IS NOT NULL $$;

CREATE TABLE public.products (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  name text NOT NULL,
  quantity integer NOT NULL DEFAULT 0,
  price numeric,
  cost numeric,
  archived_at timestamptz,
  updated_at timestamptz
);

REVOKE UPDATE ON public.products FROM PUBLIC, anon, authenticated;

CREATE TABLE public.product_tire_specs (
  product_id uuid PRIMARY KEY REFERENCES public.products(id),
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  width_mm integer,
  aspect_ratio integer,
  rim_inch numeric,
  load_index integer,
  speed_rating text,
  verification_state text
);

CREATE TABLE public.sale_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  idempotency_key uuid NOT NULL,
  revenue_gross_ils numeric(14,2),
  revenue_net_ils numeric(14,2),
  vat_amount_ils numeric(14,2),
  cost_snapshot_ils numeric(14,2),
  catalog_unit_price_ils numeric(14,2),
  UNIQUE (business_id, idempotency_key)
);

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
BEGIN
  SELECT id INTO v_existing
  FROM public.sale_transactions
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF v_existing IS NOT NULL THEN
    RETURN jsonb_build_object('transaction_id', v_existing, 'replayed', true);
  END IF;
  v_product := (p_lines->0->>'product_id')::uuid;
  v_qty := (p_lines->0->>'quantity')::integer;
  SELECT quantity, price, cost INTO v_stock, v_price, v_cost FROM public.products
  WHERE id = v_product AND business_id = p_business_id FOR UPDATE;
  IF v_stock IS NULL OR v_stock < v_qty THEN
    RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
  END IF;
  IF v_price IS NULL OR v_price <= 0 THEN
    RAISE EXCEPTION 'catalog price required' USING ERRCODE = '23514';
  END IF;
  IF NULLIF(p_lines->0->>'line_total_gross', '') IS NOT NULL THEN
    v_total := round((p_lines->0->>'line_total_gross')::numeric, 2);
  ELSIF NULLIF(p_lines->0->>'unit_price_gross', '') IS NOT NULL THEN
    v_total := round((p_lines->0->>'unit_price_gross')::numeric * v_qty, 2);
  ELSE
    v_total := round(v_price * v_qty, 2);
  END IF;
  v_net := round(v_total / 1.18, 2);
  v_vat := v_total - v_net;
  INSERT INTO public.sale_transactions (
    business_id, idempotency_key, revenue_gross_ils, revenue_net_ils,
    vat_amount_ils, cost_snapshot_ils, catalog_unit_price_ils
  ) VALUES (
    p_business_id, p_idempotency_key, v_total, v_net, v_vat,
    CASE WHEN v_cost IS NULL THEN NULL ELSE round(v_cost * v_qty, 2) END,
    v_price
  )
  RETURNING id INTO v_txn;
  UPDATE public.products
  SET quantity = v_stock - v_qty, updated_at = now()
  WHERE id = v_product AND business_id = p_business_id;
  RETURN jsonb_build_object('transaction_id', v_txn, 'replayed', false);
END;
$$;

INSERT INTO public.businesses (id) VALUES
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');

INSERT INTO public.products (id, business_id, name, quantity, price, cost) VALUES
  ('11111111-1111-1111-1111-111111111111', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Primacy', 4, 400, 180),
  ('22222222-2222-2222-2222-222222222222', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Other', 4, 400, 180),
  ('33333333-3333-3333-3333-333333333333', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Club package', 4, 390, 200);

INSERT INTO public.product_tire_specs (
  product_id, business_id, width_mm, aspect_ratio, rim_inch, load_index, speed_rating, verification_state
) VALUES
  ('11111111-1111-1111-1111-111111111111', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 205, 55, 16, 91, 'V', 'verified'),
  ('22222222-2222-2222-2222-222222222222', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 205, 55, 16, 91, 'V', 'verified'),
  ('33333333-3333-3333-3333-333333333333', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 205, 55, 16, 91, 'V', 'verified');
