-- Disposable schema for the HI.1 migration. Never run this against production.
SET check_function_bodies = off;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$ SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

DO $$ BEGIN
  CREATE TYPE public.user_role AS ENUM ('admin', 'member');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE public.businesses (
  id uuid PRIMARY KEY,
  owner_id uuid
);

CREATE TABLE public.user_businesses (
  user_id uuid,
  business_id uuid
);

CREATE TABLE public.brands (
  id uuid PRIMARY KEY,
  name text
);

CREATE TABLE public.product_categories (
  id uuid PRIMARY KEY,
  name text
);

CREATE TABLE public.suppliers (
  id uuid PRIMARY KEY,
  name text
);

CREATE TABLE public.products (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  name text NOT NULL,
  barcode text,
  brand_id uuid,
  product_category_id uuid,
  supplier_id uuid,
  quantity integer NOT NULL DEFAULT 0,
  cost numeric,
  price numeric,
  location text,
  created_by uuid,
  created_at timestamptz DEFAULT now(),
  updated_at timestamptz
);

CREATE TABLE public.inventory_actions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  user_id uuid,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  action_type text NOT NULL,
  quantity_changed integer NOT NULL,
  currency text DEFAULT 'ILS',
  sale_total_ils numeric,
  sale_unit_ils numeric,
  list_unit_ils numeric,
  discount_ils numeric,
  discount_percent numeric,
  cost_snapshot_ils numeric,
  purchase_unit_ils numeric,
  purchase_total_ils numeric,
  supplier_id uuid,
  notes text,
  timestamp timestamptz DEFAULT now(),
  source text,
  reference_type text,
  reference_id uuid,
  reference_meta jsonb,
  is_reversal boolean NOT NULL DEFAULT false,
  reverses_action_id uuid,
  reversed_at timestamptz,
  reversed_by uuid,
  salesperson_employee_id uuid
);

CREATE TABLE public.product_thresholds (
  product_id uuid,
  business_id uuid,
  low_stock_threshold integer
);

CREATE TABLE public.audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid,
  action_type text NOT NULL,
  target_type text,
  target_id uuid,
  business_id uuid,
  details jsonb,
  ip_address inet,
  user_agent text,
  timestamp timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION public.log_audit_event(
  p_action_type text,
  p_target_type text DEFAULT NULL,
  p_target_id uuid DEFAULT NULL,
  p_business_id uuid DEFAULT NULL,
  p_details jsonb DEFAULT NULL,
  p_ip_address inet DEFAULT NULL,
  p_user_agent text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql
AS $$
DECLARE
  log_id uuid;
BEGIN
  INSERT INTO public.audit_logs (user_id, action_type, target_type, target_id, business_id, details, ip_address, user_agent)
  VALUES (auth.uid(), p_action_type, p_target_type, p_target_id, p_business_id, p_details, p_ip_address, p_user_agent)
  RETURNING id INTO log_id;
  RETURN log_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.is_business_member(p_business_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_businesses ub
    WHERE ub.business_id = p_business_id AND ub.user_id = p_user_id
  );
$$;

CREATE OR REPLACE FUNCTION public.is_active_business_actor(p_business_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT public.is_business_member(p_business_id, p_user_id);
$$;

CREATE OR REPLACE FUNCTION public.can_business_write(p_business_id uuid)
RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT public.is_business_member(p_business_id, auth.uid());
$$;

CREATE OR REPLACE FUNCTION public.can_access_business_analytics(p_business_id uuid, p_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT public.is_business_member(p_business_id, p_user_id);
$$;

CREATE OR REPLACE FUNCTION public.has_role_or_higher(p_role public.user_role, p_user_id uuid)
RETURNS boolean
LANGUAGE sql STABLE AS $$ SELECT false $$;

INSERT INTO public.businesses (id) VALUES
  ('10000000-0000-0000-0000-000000000001'),
  ('20000000-0000-0000-0000-000000000002');

INSERT INTO public.user_businesses (user_id, business_id) VALUES
  ('11000000-0000-0000-0000-000000000011', '10000000-0000-0000-0000-000000000001'),
  ('22000000-0000-0000-0000-000000000022', '20000000-0000-0000-0000-000000000002');

INSERT INTO public.brands (id, name) VALUES ('31000000-0000-0000-0000-000000000031', 'Brand A');
INSERT INTO public.product_categories (id, name) VALUES ('32000000-0000-0000-0000-000000000032', 'Category A');
INSERT INTO public.suppliers (id, name) VALUES ('33000000-0000-0000-0000-000000000033', 'Supplier A');

INSERT INTO public.products (
  id, business_id, name, barcode, brand_id, product_category_id, supplier_id, quantity, cost, price, created_by
) VALUES (
  '40000000-0000-0000-0000-000000000040',
  '10000000-0000-0000-0000-000000000001',
  'Active tire', 'ABC', '31000000-0000-0000-0000-000000000031',
  '32000000-0000-0000-0000-000000000032', '33000000-0000-0000-0000-000000000033',
  4, 10, 40, '11000000-0000-0000-0000-000000000011'
), (
  '41000000-0000-0000-0000-000000000041',
  '10000000-0000-0000-0000-000000000001',
  'Zero cost tire', 'ZERO', '31000000-0000-0000-0000-000000000031',
  '32000000-0000-0000-0000-000000000032', '33000000-0000-0000-0000-000000000033',
  0, 0, 20, '11000000-0000-0000-0000-000000000011'
), (
  '42000000-0000-0000-0000-000000000042',
  '10000000-0000-0000-0000-000000000001',
  'Missing cost tire', 'NULL', '31000000-0000-0000-0000-000000000031',
  '32000000-0000-0000-0000-000000000032', '33000000-0000-0000-0000-000000000033',
  0, NULL, 20, '11000000-0000-0000-0000-000000000011'
), (
  '43000000-0000-0000-0000-000000000043',
  '10000000-0000-0000-0000-000000000001',
  'Negative tire', 'NEG', '31000000-0000-0000-0000-000000000031',
  '32000000-0000-0000-0000-000000000032', '33000000-0000-0000-0000-000000000033',
  -2, 5, 20, '11000000-0000-0000-0000-000000000011'
), (
  '44000000-0000-0000-0000-000000000044',
  '10000000-0000-0000-0000-000000000001',
  'Sale tire', 'SALE', '31000000-0000-0000-0000-000000000031',
  '32000000-0000-0000-0000-000000000032', '33000000-0000-0000-0000-000000000033',
  3, 7, 40, '11000000-0000-0000-0000-000000000011'
);

INSERT INTO public.inventory_actions (
  id, business_id, user_id, product_id, action_type, quantity_changed, notes
) VALUES (
  '50000000-0000-0000-0000-000000000050',
  '10000000-0000-0000-0000-000000000001',
  '11000000-0000-0000-0000-000000000011',
  '40000000-0000-0000-0000-000000000040',
  'add', 4, 'opening'
);

DO $$ BEGIN
  CREATE TYPE public.app_role AS ENUM ('admin');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

CREATE TABLE public.business_users (
  business_id uuid,
  user_id uuid,
  role text,
  status text
);

CREATE OR REPLACE FUNCTION public.has_role(p_user uuid, p_role public.app_role)
RETURNS boolean
LANGUAGE sql STABLE AS $$ SELECT false $$;

CREATE TABLE public.employees (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL,
  is_active boolean NOT NULL
);

INSERT INTO public.employees (id, business_id, is_active) VALUES
  ('51000000-0000-0000-0000-000000000051', '10000000-0000-0000-0000-000000000001', true);

CREATE TABLE public.sale_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  idempotency_key uuid NOT NULL,
  salesperson_employee_id uuid,
  notes text,
  vat_rate numeric,
  created_by uuid,
  line_count integer,
  units_total integer,
  revenue_gross_ils numeric,
  revenue_net_ils numeric,
  vat_amount_ils numeric,
  known_cost_ex_vat_ils numeric,
  cost_known_lines integer,
  status text NOT NULL DEFAULT 'completed',
  reversed_at timestamptz,
  reversed_by uuid,
  UNIQUE (business_id, idempotency_key)
);

CREATE TABLE public.sale_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  transaction_id uuid NOT NULL,
  product_id uuid NOT NULL,
  position integer,
  quantity integer,
  unit_price_gross_ils numeric,
  list_unit_gross_ils numeric,
  discount_ils numeric,
  discount_percent numeric,
  vat_rate numeric,
  unit_cost_ils numeric,
  line_revenue_gross_ils numeric,
  line_revenue_net_ils numeric,
  line_vat_ils numeric,
  line_cost_ex_vat_ils numeric,
  inventory_action_id uuid,
  axle text
);

DO $$ BEGIN
  CREATE ROLE anon NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;
DO $$ BEGIN
  CREATE ROLE service_role NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;
DO $$ BEGIN
  CREATE ROLE authenticated NOLOGIN;
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO authenticated;

-- Marker stubs for the functions HI.1 replaces. The migration refuses a missing
-- or unexpected body, then replaces these stubs with the shipping definitions.
CREATE OR REPLACE FUNCTION public.complete_quick_sale(uuid, uuid, uuid, text, jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- list_unit_gross_ils
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.reverse_quick_sale(uuid, uuid)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- quick sale reversal
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.reverse_inventory_action(uuid)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- Undo window (10 minutes) has expired
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.record_customer_return(uuid, uuid, integer, uuid, text, text)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- customer_return financial_refund
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.execute_inventory_transaction(
  uuid, uuid, uuid, text, integer, numeric, numeric, numeric, numeric,
  numeric, numeric, numeric, numeric, uuid, text, text, text, uuid, jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- is_active_business_actor adjust
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.post_purchase_receipt(uuid, uuid, uuid, uuid, jsonb, boolean)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- access denied stock_before
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.inventory_products_page(uuid, text, text, integer, integer)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- is_business_member eff_threshold access denied
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.inventory_stock_counts(uuid)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN
  -- is_business_member totalUnits
  RETURN '{}'::jsonb;
END $$;
CREATE OR REPLACE FUNCTION public.products_needing_notifications(uuid, boolean, integer, boolean, integer, integer)
RETURNS TABLE(id uuid, name text, quantity integer, expiration_date date, business_id uuid, low_stock_threshold integer, needs_low_stock boolean, needs_expiration boolean)
LANGUAGE plpgsql AS $$ BEGIN
  -- is_business_member needs_expiration
  RETURN;
END $$;
CREATE OR REPLACE FUNCTION public.search_products(text, uuid, integer)
RETURNS TABLE(id uuid, name text, barcode text, quantity integer, price numeric, cost numeric, location text, expiration_date date, category_name text, supplier_name text, search_rank real)
LANGUAGE plpgsql AS $$ BEGIN
  -- can_access_business_analytics search_rank access denied for this business
  RETURN;
END $$;
CREATE OR REPLACE FUNCTION public.get_product_autocomplete(text, uuid, integer)
RETURNS TABLE(suggestion text, product_count bigint)
LANGUAGE plpgsql AS $$ BEGIN
  -- can_access_business_analytics suggestion
  RETURN;
END $$;
CREATE OR REPLACE FUNCTION public.audit_products_changes()
RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  -- product_created product_updated product_deleted
  RETURN NULL;
END $$;
