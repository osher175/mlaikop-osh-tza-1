-- Isolated S4.2B.2 fixture. Not production schema and not production data.
-- Membership helpers follow the production predicates against these tables.
-- can_business_write starts open so the proof can close it deliberately.

CREATE SCHEMA IF NOT EXISTS auth;

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(current_setting('mlaiko.uid', true), '')::uuid
$$;

CREATE OR REPLACE FUNCTION auth.role()
RETURNS text
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(current_setting('mlaiko.role', true), '')
$$;

CREATE TABLE public.businesses (
  id uuid PRIMARY KEY,
  owner_id uuid NOT NULL,
  name text NOT NULL
);

CREATE TABLE public.user_businesses (
  user_id uuid NOT NULL,
  business_id uuid NOT NULL,
  PRIMARY KEY (user_id, business_id)
);

CREATE TABLE public.business_users (
  business_id uuid NOT NULL,
  user_id uuid NOT NULL,
  status text NOT NULL,
  PRIMARY KEY (business_id, user_id)
);

CREATE TYPE public.user_role AS ENUM ('admin', 'OWNER', 'free_user');

CREATE TABLE public.user_roles (
  user_id uuid NOT NULL,
  role text NOT NULL
);

CREATE TABLE public.brands (
  id uuid PRIMARY KEY,
  name text UNIQUE NOT NULL,
  tier text NOT NULL CHECK (tier IN ('A', 'B', 'C')),
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.brands FORCE ROW LEVEL SECURITY;
CREATE POLICY brands_select_authenticated
  ON public.brands FOR SELECT TO authenticated
  USING (true);
REVOKE ALL ON public.brands FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.brands TO authenticated;
GRANT ALL ON public.brands TO service_role;
ALTER ROLE service_role BYPASSRLS;

CREATE TABLE public.products (
  id uuid PRIMARY KEY,
  name text NOT NULL,
  barcode text UNIQUE,
  quantity integer NOT NULL DEFAULT 0,
  cost numeric(10,2),
  price numeric(10,2),
  business_id uuid NOT NULL REFERENCES public.businesses (id),
  brand_id uuid REFERENCES public.brands (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.inventory_actions (
  id uuid PRIMARY KEY,
  product_id uuid NOT NULL REFERENCES public.products (id),
  business_id uuid NOT NULL,
  action_type text NOT NULL,
  quantity_changed integer NOT NULL
);

CREATE TABLE public.purchase_lines (
  id uuid PRIMARY KEY,
  product_id uuid NOT NULL REFERENCES public.products (id),
  business_id uuid NOT NULL,
  quantity integer NOT NULL,
  unit_cost numeric(10,2) NOT NULL
);

CREATE TABLE public.sale_lines (
  id uuid PRIMARY KEY,
  product_id uuid NOT NULL REFERENCES public.products (id),
  business_id uuid NOT NULL,
  line_total numeric(10,2) NOT NULL
);

CREATE OR REPLACE FUNCTION public.is_business_member(_business_id uuid, _user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
STRICT
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_businesses
    WHERE user_id = _user_id AND business_id = _business_id
  ) OR EXISTS (
    SELECT 1 FROM public.businesses
    WHERE id = _business_id AND owner_id = _user_id
  );
$$;

CREATE OR REPLACE FUNCTION public.is_active_business_actor(_business_id uuid, _user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT _business_id IS NOT NULL AND _user_id IS NOT NULL AND (
    EXISTS (
      SELECT 1 FROM public.businesses
      WHERE id = _business_id AND owner_id = _user_id
    )
    OR EXISTS (
      SELECT 1 FROM public.business_users
      WHERE business_id = _business_id AND user_id = _user_id AND status = 'approved'
    )
    OR EXISTS (
      SELECT 1 FROM public.user_businesses
      WHERE business_id = _business_id AND user_id = _user_id
    )
    OR EXISTS (
      SELECT 1 FROM public.user_roles
      WHERE user_id = _user_id AND role = 'admin'
    )
  );
$$;

CREATE OR REPLACE FUNCTION public.can_business_write(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT true
$$;

CREATE OR REPLACE FUNCTION public.reports_aggregate(
  business_id uuid,
  date_from timestamp with time zone,
  date_to timestamp with time zone
)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $$
  SELECT '{"stub":true}'::jsonb
$$;

REVOKE ALL ON FUNCTION public.is_business_member(uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.is_active_business_actor(uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_business_write(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_business_member(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_active_business_actor(uuid, uuid) TO authenticated, service_role;
CREATE FUNCTION public.has_role_or_higher(required_role public.user_role, user_uuid uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = user_uuid
      AND role = required_role::text
  );
$$;

GRANT EXECUTE ON FUNCTION public.can_business_write(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.has_role_or_higher(user_role, uuid) TO authenticated, service_role;
GRANT SELECT, UPDATE ON public.products TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.inventory_actions TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.sale_lines TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.purchase_lines TO authenticated;
GRANT USAGE ON SCHEMA public TO authenticated, anon, service_role;
GRANT USAGE ON SCHEMA auth TO authenticated, anon, service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated, anon, service_role;
GRANT EXECUTE ON FUNCTION auth.role() TO authenticated, anon, service_role;

INSERT INTO public.businesses (id, owner_id, name) VALUES
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Business A'),
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Business B');

INSERT INTO public.user_businesses (user_id, business_id) VALUES
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '11111111-1111-4111-8111-111111111111'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '22222222-2222-4222-8222-222222222222');

INSERT INTO public.user_roles (user_id, role) VALUES
  ('abababab-abab-4aba-8aba-abababababab', 'admin');

INSERT INTO public.brands (id, name, tier) VALUES
  ('dddddddd-dddd-4ddd-8ddd-dddddddddddd', 'Michelin', 'A'),
  ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', 'Falken', 'B'),
  ('14141414-1414-4141-8141-141414141414', 'Continental', 'A'),
  ('12121212-1212-4121-8121-121212121212', 'Conti', 'C'),
  ('13131313-1313-4131-8131-131313131313', 'CONTI', 'C');

INSERT INTO public.products (id, name, barcode, quantity, cost, price, business_id, brand_id) VALUES
  (
    '15151515-1515-4151-8151-151515151515',
    '205/55R16 legacy name',
    'S42B2-TIRE',
    7,
    100.50,
    250.00,
    '11111111-1111-4111-8111-111111111111',
    'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
  ),
  (
    '16161616-1616-4161-8161-161616161616',
    'Valve cap',
    'S42B2-PLAIN',
    3,
    4.00,
    12.00,
    '11111111-1111-4111-8111-111111111111',
    NULL
  ),
  (
    '17171717-1717-4171-8171-171717171717',
    'Other business tire',
    'S42B2-OTHER',
    9,
    80.00,
    180.00,
    '22222222-2222-4222-8222-222222222222',
    'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
  );

INSERT INTO public.inventory_actions (id, product_id, business_id, action_type, quantity_changed) VALUES
  ('18181818-1818-4181-8181-181818181818', '15151515-1515-4151-8151-151515151515', '11111111-1111-4111-8111-111111111111', 'add', 7);

INSERT INTO public.purchase_lines (id, product_id, business_id, quantity, unit_cost) VALUES
  ('19191919-1919-4191-8191-191919191919', '15151515-1515-4151-8151-151515151515', '11111111-1111-4111-8111-111111111111', 7, 100.50);

INSERT INTO public.sale_lines (id, product_id, business_id, line_total) VALUES
  ('1a1a1a1a-1a1a-41a1-81a1-1a1a1a1a1a1a', '15151515-1515-4151-8151-151515151515', '11111111-1111-4111-8111-111111111111', 250.00);

CREATE TABLE public.s42b2_product_snapshot AS
  SELECT id, name, barcode, brand_id, quantity, cost, price FROM public.products;
CREATE TABLE public.s42b2_brand_snapshot AS
  SELECT id, name, tier FROM public.brands;
CREATE TABLE public.s42b2_inventory_snapshot AS
  SELECT * FROM public.inventory_actions;
CREATE TABLE public.s42b2_purchase_snapshot AS
  SELECT * FROM public.purchase_lines;
CREATE TABLE public.s42b2_sale_snapshot AS
  SELECT * FROM public.sale_lines;
CREATE TABLE public.s42b2_meta (
  name text PRIMARY KEY,
  value text NOT NULL
);
INSERT INTO public.s42b2_meta (name, value)
VALUES (
  'reports_aggregate',
  md5(replace(
    pg_get_functiondef('public.reports_aggregate(uuid,timestamp with time zone,timestamp with time zone)'::regprocedure),
    E'\r\n',
    E'\n'
  ))
);
