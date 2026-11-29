-- Isolated execution of docs/v2/purchase-order-allocation.UNAPPLIED.sql.
-- This file is not a migration. It drops schema public in one disposable database.
--
-- Refuses every database except po_allocation_gate_test, every server except
-- loopback, and every server version outside PostgreSQL 15.
-- It does not contain credentials and does not connect to production.

\set ON_ERROR_STOP on
\if :{?confirm_disposable}
\else
\warn Pass -v confirm_disposable=YES. This script drops schema public.
\quit 2
\endif
SELECT :'confirm_disposable' = 'YES' AS confirm_disposable_exact \gset
\if :confirm_disposable_exact
\else
\warn confirm_disposable must be YES
\quit 2
\endif

DO $guard$
BEGIN
  IF current_database() IS DISTINCT FROM 'po_allocation_gate_test' THEN
    RAISE EXCEPTION 'refusing to run in database %', current_database();
  END IF;
  IF current_setting('server_version_num')::integer < 150000
     OR current_setting('server_version_num')::integer >= 160000 THEN
    RAISE EXCEPTION 'refusing to run on server version %', current_setting('server_version');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = current_user AND rolsuper) THEN
    RAISE EXCEPTION 'the initial connection must be a superuser';
  END IF;
  IF inet_server_addr() IS NULL
     OR NOT (inet_server_addr() = '127.0.0.1'::inet OR inet_server_addr() = '::1'::inet) THEN
    RAISE EXCEPTION 'refusing to run unless the server address is loopback';
  END IF;
END
$guard$;

DROP SCHEMA IF EXISTS public CASCADE;
DROP SCHEMA IF EXISTS auth CASCADE;
CREATE SCHEMA auth;
CREATE SCHEMA public;
GRANT USAGE ON SCHEMA public, auth TO PUBLIC;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;

CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

CREATE TABLE public.businesses (id uuid PRIMARY KEY);
CREATE TABLE public.business_members (business_id uuid NOT NULL, user_id uuid NOT NULL, PRIMARY KEY (business_id, user_id));
CREATE TABLE public.billing_open (business_id uuid PRIMARY KEY);
CREATE FUNCTION public.is_business_member(_business_id uuid, _user_id uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM public.business_members WHERE business_id = _business_id AND user_id = _user_id)
$$;
CREATE FUNCTION public.can_business_write(p_business_id uuid) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM public.billing_open WHERE business_id = p_business_id)
$$;
GRANT EXECUTE ON FUNCTION public.is_business_member(uuid, uuid), public.can_business_write(uuid) TO authenticated;

CREATE TABLE public.products (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  name text NOT NULL,
  quantity integer NOT NULL DEFAULT 0,
  cost numeric,
  created_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.suppliers (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  name text NOT NULL
);
CREATE TABLE public.employees (
  id uuid PRIMARY KEY,
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  display_name text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid
);
CREATE TABLE public.inventory_actions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  action_type text NOT NULL,
  product_id uuid NOT NULL,
  user_id uuid NOT NULL,
  quantity_changed integer NOT NULL,
  timestamp timestamptz DEFAULT now(),
  notes text,
  business_id uuid NOT NULL,
  currency text DEFAULT 'ILS',
  purchase_unit_ils numeric,
  purchase_total_ils numeric,
  supplier_id uuid,
  source text,
  reference_type text,
  reference_id uuid,
  is_reversal boolean NOT NULL DEFAULT false,
  reference_meta jsonb
);
CREATE TABLE public.inventory_lots (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL,
  product_id uuid NOT NULL,
  received_at timestamptz,
  original_quantity integer,
  remaining_quantity integer,
  unit_cost_ils numeric,
  supplier_id uuid,
  source_type text,
  receipt_reference_type text,
  receipt_reference_id uuid
);

INSERT INTO auth.users (id) VALUES
  ('11111111-1111-1111-1111-111111111111'),
  ('22222222-2222-2222-2222-222222222222'),
  ('33333333-3333-3333-3333-333333333333');
INSERT INTO public.businesses (id) VALUES
  ('44444444-4444-4444-4444-444444444444'),
  ('55555555-5555-5555-5555-555555555555');
INSERT INTO public.billing_open (business_id) VALUES
  ('44444444-4444-4444-4444-444444444444'),
  ('55555555-5555-5555-5555-555555555555');
INSERT INTO public.business_members (business_id, user_id) VALUES
  ('44444444-4444-4444-4444-444444444444', '11111111-1111-1111-1111-111111111111'),
  ('55555555-5555-5555-5555-555555555555', '22222222-2222-2222-2222-222222222222');
INSERT INTO public.suppliers (id, business_id, name) VALUES
  ('66666666-6666-6666-6666-666666666666', '44444444-4444-4444-4444-444444444444', 'Alliance'),
  ('77777777-7777-7777-7777-777777777777', '44444444-4444-4444-4444-444444444444', 'Autolux');
INSERT INTO public.employees (id, business_id, display_name, created_by) VALUES
  ('88888888-8888-8888-8888-888888888888', '44444444-4444-4444-4444-444444444444', 'Owner', '11111111-1111-1111-1111-111111111111');
INSERT INTO public.products (id, business_id, name, quantity, cost, created_by) VALUES
  ('99999999-9999-9999-9999-999999999991', '44444444-4444-4444-4444-444444444444', 'Cooper', 4, 80, '11111111-1111-1111-1111-111111111111'),
  ('99999999-9999-9999-9999-999999999992', '44444444-4444-4444-4444-444444444444', 'Falken', 0, 70, '11111111-1111-1111-1111-111111111111'),
  ('99999999-9999-9999-9999-999999999993', '44444444-4444-4444-4444-444444444444', 'RoadX', 2, 60, '11111111-1111-1111-1111-111111111111');

\ir purchase-order-receipts.UNAPPLIED.sql

INSERT INTO public.purchase_orders (
  id, business_id, supplier_id, ordering_employee_id, order_number, ordered_on, status,
  idempotency_key, version, created_by
) VALUES (
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', '44444444-4444-4444-4444-444444444444',
  '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888',
  'PO-4', CURRENT_DATE, 'awaiting_receipt', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa9', 1,
  '11111111-1111-1111-1111-111111111111'
);
INSERT INTO public.purchase_order_lines (
  id, business_id, purchase_order_id, product_id, brand, model, size_label, ordered_qty, agreed_unit_cost
) VALUES
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa11', '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', '99999999-9999-9999-9999-999999999991', 'Cooper', 'Cooper 265/70R17', '265/70R17', 1, 100),
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa12', '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', '99999999-9999-9999-9999-999999999992', 'Falken', 'Falken 195/65R15 91V', '195/65R15', 50, 90),
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa13', '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', '99999999-9999-9999-9999-999999999993', 'RoadX', 'RoadX 205/65R15', '205/65R15', 12, 80);

-- Production-compatible schema: no reservation tables. The preflight must return JSON.
\ir purchase-order-allocation-preflight.READONLY.sql

\ir purchase-order-allocation.UNAPPLIED.sql

CREATE TABLE public.gate_result (step text PRIMARY KEY, ok boolean NOT NULL, detail text);

CREATE FUNCTION public.gate_as(p_user uuid, p_sql text, OUT err text, OUT result text)
RETURNS record
LANGUAGE plpgsql
SET search_path = public AS $$
BEGIN
  PERFORM set_config('request.jwt.claim.sub', coalesce(p_user::text, ''), true);
  EXECUTE p_sql INTO result;
  err := NULL;
EXCEPTION WHEN OTHERS THEN
  err := SQLERRM;
  result := NULL;
END;
$$;

DO $cases$
DECLARE
  v_err text;
  v_result text;
  v_stock integer;
  v_count integer;
  v_line uuid;
  v_order uuid;
  v_partial uuid;
BEGIN
  INSERT INTO public.gate_result (step, ok, detail)
  SELECT 'migration_objects',
    to_regclass('public.purchase_order_audit') IS NOT NULL
      AND EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'purchase_orders' AND column_name = 'split_from_order_id')
      AND to_regprocedure('public.save_purchase_order_batch(uuid,uuid,boolean,uuid,date,date,text,text,jsonb)') IS NOT NULL
      AND to_regprocedure('public.revise_purchase_order(uuid,uuid,integer,uuid,uuid,date,text,text,jsonb)') IS NOT NULL
      AND to_regprocedure('public.cancel_purchase_order(uuid,uuid,integer,uuid,text)') IS NOT NULL
      AND to_regprocedure('public.delete_purchase_order(uuid,uuid,integer,uuid,text)') IS NOT NULL
      AND to_regprocedure('public.purchase_order_reservation_state()') IS NOT NULL
      AND public.purchase_order_reservation_state() = 'absent',
    'audit, split columns, allocation functions, and absent reservation state';

  INSERT INTO public.gate_result (step, ok, detail)
  SELECT 'grants',
    has_function_privilege('authenticated', 'public.save_purchase_order_batch(uuid,uuid,boolean,uuid,date,date,text,text,jsonb)', 'EXECUTE')
      AND NOT has_function_privilege('anon', 'public.save_purchase_order_batch(uuid,uuid,boolean,uuid,date,date,text,text,jsonb)', 'EXECUTE')
      AND NOT has_function_privilege('service_role', 'public.revise_purchase_order(uuid,uuid,integer,uuid,uuid,date,text,text,jsonb)', 'EXECUTE')
      AND has_table_privilege('authenticated', 'public.purchase_orders', 'SELECT')
      AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'INSERT')
      AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'UPDATE')
      AND NOT has_table_privilege('authenticated', 'public.purchase_orders', 'DELETE')
      AND NOT has_table_privilege('anon', 'public.purchase_orders', 'SELECT')
      AND NOT has_table_privilege('authenticated', 'public.purchase_order_audit', 'INSERT')
      AND NOT has_function_privilege('authenticated', 'public.purchase_order_reservation_state()', 'EXECUTE')
      AND NOT has_function_privilege('anon', 'public.purchase_order_reserved_quantity(uuid,uuid)', 'EXECUTE')
      AND NOT has_function_privilege('service_role', 'public.purchase_order_reserved_quantity(uuid,uuid)', 'EXECUTE'),
    'authenticated may execute and select; reservation helpers and table writes stay closed';

  BEGIN
    CREATE FUNCTION public.gate_old_compare(p_order_id uuid) RETURNS boolean
    LANGUAGE sql AS $fn$
      SELECT EXISTS (SELECT 1 FROM public.inventory_actions WHERE reference_id = p_order_id::text)
    $fn$;
    INSERT INTO public.gate_result VALUES ('uuid_comparison', false, 'uuid = text compiled');
    DROP FUNCTION public.gate_old_compare(uuid);
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO public.gate_result VALUES ('uuid_comparison', SQLERRM LIKE '%operator does not exist%', SQLERRM);
  END;

  SELECT supplier_id::text, status, (SELECT count(*) FROM public.purchase_order_lines WHERE purchase_order_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1')
    INTO v_result, v_err, v_count
  FROM public.purchase_orders WHERE order_number = 'PO-4';
  INSERT INTO public.gate_result VALUES (
    'fixture_po4_unchanged',
    v_result = '66666666-6666-6666-6666-666666666666' AND v_err = 'awaiting_receipt' AND v_count = 3
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4,
    'local fixture kept its supplier, three lines, and physical stock'
  );

  SELECT err, result INTO v_err, v_result FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.save_purchase_order(
      '44444444-4444-4444-4444-444444444444', '10000000-0000-0000-0000-000000000001', true,
      '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888', CURRENT_DATE,
      '[{"product_id":"99999999-9999-9999-9999-999999999991","brand":"Cooper","model":"Cooper","size_label":"265/70R17","load_index":"91","speed_rating":"V","quantity":2,"agreed_unit_cost":80}]'::jsonb
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'single_supplier_create',
    v_err IS NULL AND v_result LIKE '%"replayed": false%'
      AND (SELECT count(*) FROM public.purchase_orders WHERE idempotency_key = '10000000-0000-0000-0000-000000000001') = 1
      AND (SELECT supplier_id FROM public.purchase_orders WHERE idempotency_key = '10000000-0000-0000-0000-000000000001') = '66666666-6666-6666-6666-666666666666'
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4,
    coalesce(v_err, 'one Alliance order, stock unchanged')
  );

  SELECT err, result INTO v_err, v_result FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.save_purchase_order_batch(
      '44444444-4444-4444-4444-444444444444', '10000000-0000-0000-0000-000000000002', true,
      '88888888-8888-8888-8888-888888888888', CURRENT_DATE, DATE '2026-12-01', 'note', NULL,
      '[
        {"supplier_id":"66666666-6666-6666-6666-666666666666","lines":[
          {"product_id":"99999999-9999-9999-9999-999999999991","supplier_id":"66666666-6666-6666-6666-666666666666","brand":"Cooper","model":"Cooper","size_label":"265/70R17","load_index":"91","speed_rating":"V","quantity":1,"agreed_unit_cost":100},
          {"product_id":"99999999-9999-9999-9999-999999999993","supplier_id":"66666666-6666-6666-6666-666666666666","brand":"RoadX","model":"RoadX","size_label":"205/65R15","load_index":"91","speed_rating":"V","quantity":12,"agreed_unit_cost":80}
        ]},
        {"supplier_id":"77777777-7777-7777-7777-777777777777","lines":[
          {"product_id":"99999999-9999-9999-9999-999999999992","supplier_id":"77777777-7777-7777-7777-777777777777","brand":"Falken","model":"Falken","size_label":"195/65R15","load_index":"91","speed_rating":"V","quantity":50,"agreed_unit_cost":90}
        ]}
      ]'::jsonb
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'multi_supplier_create',
    v_err IS NULL AND v_result LIKE '%"replayed": false%'
      AND (SELECT count(*) FROM public.purchase_orders po WHERE po.last_request_key = '10000000-0000-0000-0000-000000000002') = 2
      AND (SELECT ordered_qty FROM public.purchase_order_lines l JOIN public.purchase_orders o ON o.id = l.purchase_order_id WHERE o.supplier_id = '77777777-7777-7777-7777-777777777777' AND l.product_id = '99999999-9999-9999-9999-999999999992' AND o.last_request_key = '10000000-0000-0000-0000-000000000002') = 50
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999992') = 0,
    coalesce(v_err, 'Alliance and Autolux orders, Falken quantity 50, stock unchanged')
  );

  SELECT err, result INTO v_err, v_result FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.save_purchase_order_batch(
      '44444444-4444-4444-4444-444444444444', '10000000-0000-0000-0000-000000000002', true,
      '88888888-8888-8888-8888-888888888888', CURRENT_DATE, NULL, 'changed', NULL,
      '[
        {"supplier_id":"66666666-6666-6666-6666-666666666666","lines":[{"product_id":"99999999-9999-9999-9999-999999999991","brand":"Cooper","model":"Cooper","size_label":"265/70R17","load_index":"91","speed_rating":"V","quantity":9,"agreed_unit_cost":1}]},
        {"supplier_id":"77777777-7777-7777-7777-777777777777","lines":[{"product_id":"99999999-9999-9999-9999-999999999992","brand":"Falken","model":"Falken","size_label":"195/65R15","load_index":"91","speed_rating":"V","quantity":9,"agreed_unit_cost":1}]}
      ]'::jsonb
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'idempotent_retry',
    v_err IS NULL AND v_result LIKE '%"replayed": true%'
      AND (SELECT count(*) FROM public.purchase_orders WHERE last_request_key = '10000000-0000-0000-0000-000000000002') = 2
      AND (SELECT count(*) FROM public.purchase_orders WHERE notes = 'changed') = 0,
    coalesce(v_err, 'same key returned the original orders')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.save_purchase_order_batch(
      '44444444-4444-4444-4444-444444444444', '10000000-0000-0000-0000-000000000003', true,
      '88888888-8888-8888-8888-888888888888', CURRENT_DATE, NULL, NULL, NULL,
      '[
        {"supplier_id":"66666666-6666-6666-6666-666666666666","lines":[{"product_id":"99999999-9999-9999-9999-999999999991","brand":"Cooper","model":"Cooper","size_label":"265/70R17","load_index":"91","speed_rating":"V","quantity":1,"agreed_unit_cost":10}]},
        {"supplier_id":"00000000-0000-0000-0000-000000000099","lines":[{"product_id":"99999999-9999-9999-9999-999999999992","brand":"Falken","model":"Falken","size_label":"195/65R15","load_index":"91","speed_rating":"V","quantity":1,"agreed_unit_cost":10}]}
      ]'::jsonb
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'atomic_batch',
    v_err = 'supplier not found' AND (SELECT count(*) FROM public.purchase_orders WHERE last_request_key = '10000000-0000-0000-0000-000000000003') = 0,
    coalesce(v_err, 'missing')
  );

  SELECT o.id INTO v_order FROM public.purchase_orders o
  WHERE o.idempotency_key = '10000000-0000-0000-0000-000000000001';
  v_partial := v_order;
  SELECT l.id INTO v_line FROM public.purchase_order_lines l WHERE l.purchase_order_id = v_order;
  SELECT err, result INTO v_err, v_result FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, 1, '10000000-0000-0000-0000-000000000011',
      '88888888-8888-8888-8888-888888888888', DATE '2026-12-03', 'edited', 'quantity correction',
      jsonb_build_array(jsonb_build_object(
        'supplier_id', '66666666-6666-6666-6666-666666666666',
        'lines', jsonb_build_array(jsonb_build_object(
          'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991',
          'supplier_id', '66666666-6666-6666-6666-666666666666',
          'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17',
          'quantity', 3, 'agreed_unit_cost', 75, 'received_qty', 0
        ))
      ))
    )::text$sql$, v_order, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'edit_unreceived',
    v_err IS NULL
      AND (SELECT ordered_qty FROM public.purchase_order_lines WHERE id = v_line) = 3
      AND (SELECT agreed_unit_cost FROM public.purchase_order_lines WHERE id = v_line) = 75
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4
      AND (SELECT action FROM public.purchase_order_audit WHERE purchase_order_id = v_order AND action = 'revise') = 'revise',
    coalesce(v_err, 'quantity 3, cost 75, stock unchanged, audit stored')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, 2, '10000000-0000-0000-0000-000000000012',
      '88888888-8888-8888-8888-888888888888', NULL, 'split', 'split suppliers',
      jsonb_build_array(
        jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
          'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666',
          'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 3, 'agreed_unit_cost', 75, 'received_qty', 0
        ))),
        jsonb_build_object('supplier_id', '77777777-7777-7777-7777-777777777777', 'lines', jsonb_build_array(jsonb_build_object(
          'product_id', '99999999-9999-9999-9999-999999999992', 'supplier_id', '77777777-7777-7777-7777-777777777777',
          'brand', 'Falken', 'model', 'Falken', 'size_label', '195/65R15', 'quantity', 4, 'agreed_unit_cost', 70, 'received_qty', 0
        )))
      )
    )::text$sql$, v_order, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'split_order',
    v_err IS NULL
      AND (SELECT count(*) FROM public.purchase_orders WHERE split_from_order_id = v_order AND supplier_id = '77777777-7777-7777-7777-777777777777') = 1
      AND (SELECT ordered_qty FROM public.purchase_order_lines WHERE id = v_line) = 3
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999992') = 0,
    coalesce(v_err, 'child points at the original order')
  );

  UPDATE public.purchase_order_lines SET received_qty = 1 WHERE id = v_line;
  UPDATE public.purchase_orders SET status = 'partially_received' WHERE id = v_order;
  SELECT version INTO v_count FROM public.purchase_orders WHERE id = v_order;
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-000000000013',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'outstanding',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'partial_outstanding',
    v_err IS NULL
      AND (SELECT received_qty FROM public.purchase_order_lines WHERE id = v_line) = 1
      AND (SELECT agreed_unit_cost FROM public.purchase_order_lines WHERE id = v_line) = 75
      AND (SELECT ordered_qty FROM public.purchase_order_lines WHERE id = v_line) = 4
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4,
    coalesce(v_err, 'received quantity and historical cost stayed')
  );

  SELECT version INTO v_count FROM public.purchase_orders WHERE id = v_order;
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-000000000014',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'too low',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 0, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES ('quantity_below_received', v_err = 'invalid quantity', coalesce(v_err, 'missing'));

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-000000000015',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'move',
      jsonb_build_array(jsonb_build_object('supplier_id', '77777777-7777-7777-7777-777777777777', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '77777777-7777-7777-7777-777777777777',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES ('received_line_cannot_move', v_err = 'received line cannot move', coalesce(v_err, 'missing'));

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-000000000016',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'cost',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 10, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'received_cost_fixed',
    v_err = 'received cost is fixed' AND (SELECT agreed_unit_cost FROM public.purchase_order_lines WHERE id = v_line) = 75,
    coalesce(v_err, 'missing')
  );

  INSERT INTO public.suppliers (id, business_id, name) VALUES
    ('abababab-abab-abab-abab-abababababab', '55555555-5555-5555-5555-555555555555', 'Other');
  INSERT INTO public.products (id, business_id, name, quantity, cost, created_by) VALUES
    ('abababab-abab-abab-abab-abababababa1', '55555555-5555-5555-5555-555555555555', 'Other tire', 9, 10, '22222222-2222-2222-2222-222222222222');
  INSERT INTO public.employees (id, business_id, display_name, is_active, created_by) VALUES
    ('abababab-abab-abab-abab-abababababa2', '55555555-5555-5555-5555-555555555555', 'Other', true, '22222222-2222-2222-2222-222222222222'),
    ('abababab-abab-abab-abab-abababababa3', '44444444-4444-4444-4444-444444444444', 'Inactive', false, '11111111-1111-1111-1111-111111111111');

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-0000000000d1',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'cross supplier',
      jsonb_build_array(jsonb_build_object('supplier_id', 'abababab-abab-abab-abab-abababababab', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', 'abababab-abab-abab-abab-abababababab',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'revise_cross_business_supplier',
    v_err = 'supplier not found'
      AND (SELECT supplier_id FROM public.purchase_orders WHERE id = v_order) = '66666666-6666-6666-6666-666666666666'
      AND (SELECT version FROM public.purchase_orders WHERE id = v_order) = v_count
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4
      AND (SELECT count(*) FROM public.purchase_receipts) = 0
      AND (SELECT count(*) FROM public.inventory_actions) = 0,
    coalesce(v_err, 'missing')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-0000000000d2',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'cross product',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', 'abababab-abab-abab-abab-abababababa1', 'supplier_id', '66666666-6666-6666-6666-666666666666',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'revise_cross_business_product',
    v_err = 'product not found'
      AND (SELECT product_id FROM public.purchase_order_lines WHERE id = v_line) = '99999999-9999-9999-9999-999999999991'
      AND (SELECT quantity FROM public.products WHERE id = 'abababab-abab-abab-abab-abababababa1') = 9
      AND (SELECT count(*) FROM public.inventory_actions) = 0,
    coalesce(v_err, 'missing')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-0000000000d3',
      'abababab-abab-abab-abab-abababababa2', NULL, NULL, 'cross employee',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES ('revise_cross_business_employee', v_err = 'employee not found', coalesce(v_err, 'missing'));

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-0000000000d4',
      'abababab-abab-abab-abab-abababababa3', NULL, NULL, 'inactive employee',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES ('revise_inactive_employee', v_err = 'employee not found', coalesce(v_err, 'missing'));

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1,
      '10000000-0000-0000-0000-0000000000d5', '88888888-8888-8888-8888-888888888888', NULL, NULL, 'duplicate line',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(
        jsonb_build_object('line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa11', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 100, 'received_qty', 0),
        jsonb_build_object('line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa11', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 100, 'received_qty', 0)
      )))
    )::text$sql$)
  );
  INSERT INTO public.gate_result VALUES (
    'revise_duplicate_line_within_group',
    v_err = 'order is incomplete'
      AND (SELECT version FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 1
      AND (SELECT count(*) FROM public.purchase_order_lines WHERE purchase_order_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 3,
    coalesce(v_err, 'missing')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1,
      '10000000-0000-0000-0000-0000000000d6', '88888888-8888-8888-8888-888888888888', NULL, NULL, 'duplicate across',
      jsonb_build_array(
        jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
          'line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa11', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 100, 'received_qty', 0
        ))),
        jsonb_build_object('supplier_id', '77777777-7777-7777-7777-777777777777', 'lines', jsonb_build_array(jsonb_build_object(
          'line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa11', 'supplier_id', '77777777-7777-7777-7777-777777777777', 'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 100, 'received_qty', 0
        )))
      )
    )::text$sql$)
  );
  INSERT INTO public.gate_result VALUES (
    'revise_duplicate_line_across_groups',
    v_err = 'order is incomplete' AND (SELECT count(*) FROM public.purchase_orders WHERE split_from_order_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 0,
    coalesce(v_err, 'missing')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-0000000000d7',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'hide received move',
      jsonb_build_array(
        jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
          'product_id', '99999999-9999-9999-9999-999999999993', 'supplier_id', '66666666-6666-6666-6666-666666666666',
          'brand', 'RoadX', 'model', 'RoadX', 'size_label', '205/65R15', 'quantity', 1, 'agreed_unit_cost', 60, 'received_qty', 0
        ))),
        jsonb_build_object('supplier_id', '77777777-7777-7777-7777-777777777777', 'lines', jsonb_build_array(jsonb_build_object(
          'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '77777777-7777-7777-7777-777777777777',
          'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 4, 'agreed_unit_cost', 75, 'received_qty', 1
        )))
      )
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'revise_received_line_hidden_in_other_group',
    v_err = 'received line cannot move'
      AND (SELECT version FROM public.purchase_orders WHERE id = v_order) = v_count
      AND (SELECT purchase_order_id FROM public.purchase_order_lines WHERE id = v_line) = v_order
      AND (SELECT received_qty FROM public.purchase_order_lines WHERE id = v_line) = 1
      AND (SELECT ordered_qty FROM public.purchase_order_lines WHERE id = v_line) = 4
      AND NOT EXISTS (SELECT 1 FROM public.purchase_orders WHERE last_request_key = '10000000-0000-0000-0000-0000000000d7')
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4
      AND (SELECT count(*) FROM public.purchase_receipts) = 0
      AND (SELECT count(*) FROM public.inventory_actions) = 0,
    coalesce(v_err, 'missing')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1,
      '10000000-0000-0000-0000-0000000000d8', '88888888-8888-8888-8888-888888888888', NULL, NULL, 'empty group',
      jsonb_build_array(
        jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', '[]'::jsonb),
        jsonb_build_object('supplier_id', '77777777-7777-7777-7777-777777777777', 'lines', jsonb_build_array(jsonb_build_object(
          'brand', 'Falken', 'model', 'Falken', 'size_label', '195/65R15', 'quantity', 1, 'agreed_unit_cost', 70, 'received_qty', 0, 'supplier_id', '77777777-7777-7777-7777-777777777777'
        )))
      )
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'revise_empty_supplier_group',
    v_err = 'order is incomplete' AND (SELECT count(*) FROM public.purchase_order_lines WHERE purchase_order_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 3,
    coalesce(v_err, 'missing')
  );

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1,
      '10000000-0000-0000-0000-0000000000d9', '88888888-8888-8888-8888-888888888888', NULL, NULL, 'line supplier',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa11', 'supplier_id', '77777777-7777-7777-7777-777777777777',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 100, 'received_qty', 0
      ))))
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'revise_line_supplier_mismatch',
    v_err = 'line supplier mismatch'
      AND (SELECT supplier_id FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = '66666666-6666-6666-6666-666666666666',
    coalesce(v_err, 'missing')
  );

  INSERT INTO public.purchase_orders (
    id, business_id, supplier_id, ordering_employee_id, order_number, status, idempotency_key, version, created_by
  ) VALUES (
    'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee1', '44444444-4444-4444-4444-444444444444',
    '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888',
    'PO-ABS-DEL', 'draft', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeee91', 1,
    '11111111-1111-1111-1111-111111111111'
  );
  INSERT INTO public.purchase_order_lines (
    id, business_id, purchase_order_id, product_id, brand, model, size_label, ordered_qty, agreed_unit_cost
  ) VALUES (
    'eeeeeeee-eeee-eeee-eeee-eeeeeeeeee11', '44444444-4444-4444-4444-444444444444',
    'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee1', '99999999-9999-9999-9999-999999999993',
    'RoadX', 'RoadX', '205/65R15', 1, 60
  );
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee1', 1,
      '10000000-0000-0000-0000-0000000000a1', 'absent schema'
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'delete_without_reservations',
    v_err IS NULL
      AND public.purchase_order_reservation_state() = 'absent'
      AND NOT EXISTS (SELECT 1 FROM public.purchase_orders WHERE id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee1')
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999993') = 2,
    coalesce(v_err, 'deleted while reservation tables are absent')
  );

  INSERT INTO public.purchase_orders (
    id, business_id, supplier_id, ordering_employee_id, order_number, status, idempotency_key, version, created_by
  ) VALUES (
    'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee2', '44444444-4444-4444-4444-444444444444',
    '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888',
    'PO-ABS-CAN', 'awaiting_receipt', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeee92', 1,
    '11111111-1111-1111-1111-111111111111'
  );
  INSERT INTO public.purchase_order_lines (
    id, business_id, purchase_order_id, product_id, brand, model, size_label, ordered_qty, agreed_unit_cost
  ) VALUES (
    'eeeeeeee-eeee-eeee-eeee-eeeeeeeeee21', '44444444-4444-4444-4444-444444444444',
    'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee2', '99999999-9999-9999-9999-999999999993',
    'RoadX', 'RoadX', '205/65R15', 1, 60
  );
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.cancel_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee2', 1,
      '10000000-0000-0000-0000-0000000000a2', 'absent schema'
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'cancel_without_reservations',
    v_err IS NULL
      AND (SELECT status FROM public.purchase_orders WHERE id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeee2') = 'cancelled'
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999993') = 2,
    coalesce(v_err, 'cancelled while reservation tables are absent')
  );

  CREATE TABLE public.inventory_reservations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    business_id uuid NOT NULL,
    product_id uuid NOT NULL,
    remaining_quantity integer NOT NULL
  );
  INSERT INTO public.gate_result VALUES (
    'reservation_ready',
    public.purchase_order_reservation_state() = 'ready',
    public.purchase_order_reservation_state()
  );
  INSERT INTO public.inventory_reservations (business_id, product_id, remaining_quantity)
  VALUES ('44444444-4444-4444-4444-444444444444', '99999999-9999-9999-9999-999999999991', 8);
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, %s, '10000000-0000-0000-0000-000000000017',
      '88888888-8888-8888-8888-888888888888', NULL, NULL, 'reserve',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(jsonb_build_object(
        'line_id', %L, 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666',
        'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 75, 'received_qty', 1
      ))))
    )::text$sql$, v_order, v_count, v_line)
  );
  INSERT INTO public.gate_result VALUES (
    'reservation_coverage',
    v_err = 'reservation would be invalidated'
      AND (SELECT ordered_qty FROM public.purchase_order_lines WHERE id = v_line) = 4
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4,
    coalesce(v_err, 'missing')
  );
  DELETE FROM public.inventory_reservations WHERE product_id = '99999999-9999-9999-9999-999999999991';

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.save_purchase_order(
      '44444444-4444-4444-4444-444444444444', '10000000-0000-0000-0000-000000000021', false,
      '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888', CURRENT_DATE,
      '[{"product_id":"99999999-9999-9999-9999-999999999993","brand":"RoadX","model":"RoadX","size_label":"205/65R15","load_index":"91","speed_rating":"V","quantity":2,"agreed_unit_cost":60}]'::jsonb,
      'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1, NULL, NULL, 'bypass'
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'legacy_cannot_edit_open_order',
    v_err = 'order is not a draft'
      AND (SELECT count(*) FROM public.purchase_order_audit WHERE purchase_order_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 0
      AND (SELECT supplier_id FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = '66666666-6666-6666-6666-666666666666',
    coalesce(v_err, 'missing')
  );

  SELECT err INTO v_err FROM public.gate_as(
    NULL,
    $sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1,
      '10000000-0000-0000-0000-000000000031', '88888888-8888-8888-8888-888888888888', NULL, NULL, 'no user', '[]'::jsonb
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES ('unauthorized', v_err = 'access denied', coalesce(v_err, 'missing'));

  SELECT err INTO v_err FROM public.gate_as(
    '22222222-2222-2222-2222-222222222222',
    $sql$SELECT public.cancel_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1,
      '10000000-0000-0000-0000-000000000032', 'other business'
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'cross_business',
    v_err = 'access denied' AND (SELECT status FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 'awaiting_receipt',
    coalesce(v_err, 'missing')
  );

  BEGIN
    PERFORM set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);
    EXECUTE 'SET LOCAL ROLE anon';
    PERFORM public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', 1,
      '10000000-0000-0000-0000-000000000033', 'anon'
    );
    EXECUTE 'RESET ROLE';
    INSERT INTO public.gate_result VALUES ('anon_execute_denied', false, 'anon executed the function');
  EXCEPTION WHEN insufficient_privilege THEN
    EXECUTE 'RESET ROLE';
    INSERT INTO public.gate_result VALUES ('anon_execute_denied', true, 'anon cannot execute delete');
  WHEN OTHERS THEN
    EXECUTE 'RESET ROLE';
    INSERT INTO public.gate_result VALUES ('anon_execute_denied', false, SQLERRM);
  END;

  SELECT o.id INTO v_order FROM public.purchase_orders o
  WHERE o.supplier_id = '77777777-7777-7777-7777-777777777777' AND o.last_request_key = '10000000-0000-0000-0000-000000000002';
  SELECT err, result INTO v_err, v_result FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, 1, '10000000-0000-0000-0000-000000000041', 'mistake'
    )::text$sql$, v_order)
  );
  INSERT INTO public.gate_result VALUES (
    'eligible_delete',
    v_err IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.purchase_orders WHERE id = v_order)
      AND EXISTS (SELECT 1 FROM public.purchase_order_audit WHERE purchase_order_id = v_order AND action = 'deleted' AND actor_user_id = '11111111-1111-1111-1111-111111111111')
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999992') = 0,
    coalesce(v_err, 'order removed, audit kept, stock unchanged')
  );
  SELECT err, result INTO v_err, v_result FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid, 1, '10000000-0000-0000-0000-000000000041', 'mistake'
    )::text$sql$, v_order)
  );
  INSERT INTO public.gate_result VALUES ('delete_retry', v_err IS NULL AND v_result LIKE '%"replayed": true%', coalesce(v_err, v_result));

  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid,
      (SELECT version FROM public.purchase_orders WHERE id = %L::uuid),
      '10000000-0000-0000-0000-000000000042', 'received'
    )::text$sql$, v_partial, v_partial)
  );
  INSERT INTO public.gate_result VALUES (
    'delete_received_blocked',
    v_err = 'order has receipts' AND EXISTS (SELECT 1 FROM public.purchase_orders WHERE id = v_partial),
    coalesce(v_err, 'missing')
  );

  INSERT INTO public.purchase_orders (
    id, business_id, supplier_id, ordering_employee_id, order_number, status, idempotency_key, version, created_by
  ) VALUES (
    'dddddddd-dddd-dddd-dddd-dddddddddddd', '44444444-4444-4444-4444-444444444444',
    '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888',
    'PO-MOVE', 'awaiting_receipt', 'dddddddd-dddd-dddd-dddd-dddddddddd99', 1,
    '11111111-1111-1111-1111-111111111111'
  );
  INSERT INTO public.purchase_order_lines (
    id, business_id, purchase_order_id, product_id, brand, model, size_label, ordered_qty, agreed_unit_cost
  ) VALUES (
    'dddddddd-dddd-dddd-dddd-dddddddddd01', '44444444-4444-4444-4444-444444444444',
    'dddddddd-dddd-dddd-dddd-dddddddddddd', '99999999-9999-9999-9999-999999999993',
    'RoadX', 'RoadX', '205/65R15', 1, 60
  );
  v_order := 'dddddddd-dddd-dddd-dddd-dddddddddddd';
  INSERT INTO public.inventory_actions (
    business_id, product_id, user_id, action_type, quantity_changed, reference_type, reference_id, reference_meta
  ) VALUES (
    '44444444-4444-4444-4444-444444444444', '99999999-9999-9999-9999-999999999991', '11111111-1111-1111-1111-111111111111',
    'purchase', 1, 'purchase_receipt', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbb1',
    jsonb_build_object('order_id', v_order)
  );
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid,
      (SELECT version FROM public.purchase_orders WHERE id = %L::uuid),
      '10000000-0000-0000-0000-000000000043', 'movement'
    )::text$sql$, v_order, v_order)
  );
  INSERT INTO public.gate_result VALUES (
    'delete_movement_blocked',
    v_err = 'order has inventory movements' AND EXISTS (SELECT 1 FROM public.purchase_orders WHERE id = v_order),
    coalesce(v_err, 'missing')
  );

  SELECT err, result INTO v_err, v_result FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.cancel_purchase_order(
      '44444444-4444-4444-4444-444444444444', %L::uuid,
      (SELECT version FROM public.purchase_orders WHERE id = %L::uuid),
      '10000000-0000-0000-0000-000000000051', 'supplier cancelled'
    )::text$sql$, v_partial, v_partial)
  );
  INSERT INTO public.gate_result VALUES (
    'cancel_partial',
    v_err IS NULL
      AND (SELECT status FROM public.purchase_orders WHERE id = v_partial) = 'cancelled'
      AND (SELECT received_qty FROM public.purchase_order_lines WHERE id = v_line) = 1
      AND (SELECT agreed_unit_cost FROM public.purchase_order_lines WHERE id = v_line) = 75
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4
      AND EXISTS (SELECT 1 FROM public.purchase_order_audit WHERE purchase_order_id = v_partial AND action = 'cancel'),
    coalesce(v_err, 'cancelled without a stock change')
  );

  INSERT INTO public.purchase_orders (
    id, business_id, supplier_id, ordering_employee_id, order_number, status, idempotency_key, version, created_by
  ) VALUES (
    'cccccccc-cccc-cccc-cccc-cccccccccccc', '44444444-4444-4444-4444-444444444444',
    '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888',
    'PO-RACE', 'awaiting_receipt', 'cccccccc-cccc-cccc-cccc-cccccccccc99', 1,
    '11111111-1111-1111-1111-111111111111'
  );
  INSERT INTO public.purchase_order_lines (
    id, business_id, purchase_order_id, product_id, brand, model, size_label, ordered_qty, agreed_unit_cost
  ) VALUES (
    'cccccccc-cccc-cccc-cccc-cccccccccc01', '44444444-4444-4444-4444-444444444444',
    'cccccccc-cccc-cccc-cccc-cccccccccccc', '99999999-9999-9999-9999-999999999993',
    'RoadX', 'RoadX', '205/65R15', 4, 60
  );
  INSERT INTO public.gate_result VALUES ('race_fixture', true, 'cccccccc-cccc-cccc-cccc-cccccccccccc');

  SELECT coalesce(sum(greatest(l.ordered_qty - l.received_qty, 0)), 0) INTO v_count
  FROM public.purchase_order_lines l
  JOIN public.purchase_orders o ON o.id = l.purchase_order_id
  WHERE l.product_id = '99999999-9999-9999-9999-999999999991'
    AND o.status IN ('awaiting_receipt', 'partially_received');
  INSERT INTO public.gate_result VALUES (
    'incoming_after_cancel',
    v_count = 2
      AND (SELECT status FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 'awaiting_receipt'
      AND NOT EXISTS (
        SELECT 1 FROM public.purchase_orders
        WHERE id = v_partial AND status IN ('awaiting_receipt', 'partially_received')
      ),
    'cancelled order leaves incoming; the untouched local fixture and the open Cooper line remain'
  );

  DROP TABLE public.inventory_reservations;
  CREATE TABLE public.inventory_reservation_operations (id uuid PRIMARY KEY);
  SELECT version INTO v_count FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1';
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', %s,
      '10000000-0000-0000-0000-0000000000b1', '88888888-8888-8888-8888-888888888888', NULL, NULL, 'partial operations',
      jsonb_build_array(jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(
        jsonb_build_object('line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa11', 'product_id', '99999999-9999-9999-9999-999999999991', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'Cooper', 'model', 'Cooper 265/70R17', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 100, 'received_qty', 0),
        jsonb_build_object('line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa12', 'product_id', '99999999-9999-9999-9999-999999999992', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'Falken', 'model', 'Falken 195/65R15 91V', 'size_label', '195/65R15', 'quantity', 50, 'agreed_unit_cost', 90, 'received_qty', 0),
        jsonb_build_object('line_id', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaa13', 'product_id', '99999999-9999-9999-9999-999999999993', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'RoadX', 'model', 'RoadX 205/65R15', 'size_label', '205/65R15', 'quantity', 12, 'agreed_unit_cost', 80, 'received_qty', 0)
      )))
    )::text$sql$, v_count)
  );
  INSERT INTO public.gate_result VALUES (
    'operations_without_reservations_fail_closed',
    v_err = 'reservation infrastructure is incomplete'
      AND (SELECT version FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = v_count
      AND (SELECT status FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = 'awaiting_receipt'
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4,
    coalesce(v_err, 'missing')
  );
  DROP TABLE public.inventory_reservation_operations;

  CREATE TABLE public.inventory_reservations (
    id uuid PRIMARY KEY,
    business_id uuid,
    product_id uuid
  );
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    format($sql$SELECT public.cancel_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1', %s,
      '10000000-0000-0000-0000-0000000000b2', 'partial columns'
    )::text$sql$, v_count)
  );
  INSERT INTO public.gate_result VALUES (
    'incomplete_reservation_columns_fail_closed',
    v_err = 'reservation infrastructure is incomplete'
      AND public.purchase_order_reservation_state() = 'incomplete'
      AND (SELECT version FROM public.purchase_orders WHERE id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaa1') = v_count
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999991') = 4,
    coalesce(v_err, 'missing')
  );
  DROP TABLE public.inventory_reservations;
  INSERT INTO public.gate_result VALUES (
    'reservation_absent_again',
    public.purchase_order_reservation_state() = 'absent',
    public.purchase_order_reservation_state()
  );

  UPDATE public.products SET quantity = 3 WHERE id = '99999999-9999-9999-9999-999999999992';
  SELECT count(*) INTO v_count FROM public.products;
  INSERT INTO public.purchase_orders (
    id, business_id, supplier_id, ordering_employee_id, order_number, status, idempotency_key, version, created_by
  ) VALUES (
    'fffffff1-ffff-ffff-ffff-fffffffffff1', '44444444-4444-4444-4444-444444444444',
    '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888',
    'PO-SHAPE', 'awaiting_receipt', 'fffffff1-ffff-ffff-ffff-fffffffffff9', 1,
    '11111111-1111-1111-1111-111111111111'
  );
  INSERT INTO public.purchase_order_lines (
    id, business_id, purchase_order_id, product_id, brand, model, size_label, ordered_qty, agreed_unit_cost
  ) VALUES
    ('fffffff1-ffff-ffff-ffff-ffffffffff11', '44444444-4444-4444-4444-444444444444', 'fffffff1-ffff-ffff-ffff-fffffffffff1', NULL, 'Cooper', 'Cooper', '265/70R17', 1, 500),
    ('fffffff1-ffff-ffff-ffff-ffffffffff12', '44444444-4444-4444-4444-444444444444', 'fffffff1-ffff-ffff-ffff-fffffffffff1', NULL, 'RoadX', 'RoadX', '205/65R15', 12, 112),
    ('fffffff1-ffff-ffff-ffff-ffffffffff13', '44444444-4444-4444-4444-444444444444', 'fffffff1-ffff-ffff-ffff-fffffffffff1', '99999999-9999-9999-9999-999999999992', 'Falken', 'Falken', '195/65R15', 50, 150);
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.revise_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'fffffff1-ffff-ffff-ffff-fffffffffff1', 1,
      '10000000-0000-0000-0000-0000000000c1', '88888888-8888-8888-8888-888888888888', NULL, NULL, 'split suppliers',
      jsonb_build_array(
        jsonb_build_object('supplier_id', '66666666-6666-6666-6666-666666666666', 'lines', jsonb_build_array(
          jsonb_build_object('line_id', 'fffffff1-ffff-ffff-ffff-ffffffffff11', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'Cooper', 'model', 'Cooper', 'size_label', '265/70R17', 'quantity', 1, 'agreed_unit_cost', 500, 'received_qty', 0),
          jsonb_build_object('line_id', 'fffffff1-ffff-ffff-ffff-ffffffffff12', 'supplier_id', '66666666-6666-6666-6666-666666666666', 'brand', 'RoadX', 'model', 'RoadX', 'size_label', '205/65R15', 'quantity', 12, 'agreed_unit_cost', 112, 'received_qty', 0)
        )),
        jsonb_build_object('supplier_id', '77777777-7777-7777-7777-777777777777', 'lines', jsonb_build_array(
          jsonb_build_object('line_id', 'fffffff1-ffff-ffff-ffff-ffffffffff13', 'product_id', '99999999-9999-9999-9999-999999999992', 'supplier_id', '77777777-7777-7777-7777-777777777777', 'brand', 'Falken', 'model', 'Falken', 'size_label', '195/65R15', 'quantity', 50, 'agreed_unit_cost', 150, 'received_qty', 0)
        ))
      )
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'production_shape_split',
    v_err IS NULL
      AND (SELECT count(*) FROM public.products) = v_count
      AND (SELECT quantity FROM public.products WHERE id = '99999999-9999-9999-9999-999999999992') = 3
      AND (SELECT supplier_id FROM public.purchase_orders WHERE id = 'fffffff1-ffff-ffff-ffff-fffffffffff1') = '66666666-6666-6666-6666-666666666666'
      AND (SELECT count(*) FROM public.purchase_order_lines WHERE purchase_order_id = 'fffffff1-ffff-ffff-ffff-fffffffffff1' AND product_id IS NULL) = 2
      AND (SELECT coalesce(sum(ordered_qty * agreed_unit_cost), 0) FROM public.purchase_order_lines WHERE purchase_order_id = 'fffffff1-ffff-ffff-ffff-fffffffffff1') = 1844
      AND (SELECT coalesce(sum(ordered_qty), 0) FROM public.purchase_order_lines l JOIN public.purchase_orders o ON o.id = l.purchase_order_id WHERE o.split_from_order_id = 'fffffff1-ffff-ffff-ffff-fffffffffff1' AND o.supplier_id = '77777777-7777-7777-7777-777777777777') = 50
      AND (SELECT coalesce(sum(ordered_qty * agreed_unit_cost), 0) FROM public.purchase_order_lines l JOIN public.purchase_orders o ON o.id = l.purchase_order_id WHERE o.split_from_order_id = 'fffffff1-ffff-ffff-ffff-fffffffffff1') = 7500
      AND (SELECT product_id FROM public.purchase_order_lines l JOIN public.purchase_orders o ON o.id = l.purchase_order_id WHERE o.split_from_order_id = 'fffffff1-ffff-ffff-ffff-fffffffffff1') = '99999999-9999-9999-9999-999999999992'
      AND (SELECT brand || '|' || model || '|' || size_label FROM public.purchase_order_lines WHERE id = 'fffffff1-ffff-ffff-ffff-ffffffffff11') = 'Cooper|Cooper|265/70R17'
      AND (SELECT brand || '|' || model || '|' || size_label FROM public.purchase_order_lines WHERE id = 'fffffff1-ffff-ffff-ffff-ffffffffff12') = 'RoadX|RoadX|205/65R15'
      AND (
        SELECT coalesce(sum(l.ordered_qty), 0)
        FROM public.purchase_order_lines l
        JOIN public.purchase_orders o ON o.id = l.purchase_order_id
        WHERE o.id = 'fffffff1-ffff-ffff-ffff-fffffffffff1' OR o.split_from_order_id = 'fffffff1-ffff-ffff-ffff-fffffffffff1'
      ) = 63
      AND (
        SELECT coalesce(sum(l.ordered_qty * l.agreed_unit_cost), 0)
        FROM public.purchase_order_lines l
        JOIN public.purchase_orders o ON o.id = l.purchase_order_id
        WHERE o.id = 'fffffff1-ffff-ffff-ffff-fffffffffff1' OR o.split_from_order_id = 'fffffff1-ffff-ffff-ffff-fffffffffff1'
      ) = 9344,
    coalesce(v_err, 'null product lines stayed, Falken moved, stock stayed 3')
  );

  INSERT INTO public.purchase_orders (
    id, business_id, supplier_id, ordering_employee_id, order_number, status, idempotency_key, version, created_by
  ) VALUES (
    'fffffff2-ffff-ffff-ffff-fffffffffff2', '44444444-4444-4444-4444-444444444444',
    '66666666-6666-6666-6666-666666666666', '88888888-8888-8888-8888-888888888888',
    'PO-GR', 'awaiting_receipt', 'fffffff2-ffff-ffff-ffff-fffffffffff9', 1,
    '11111111-1111-1111-1111-111111111111'
  );
  INSERT INTO public.purchase_order_lines (
    id, business_id, purchase_order_id, product_id, brand, model, size_label, ordered_qty, agreed_unit_cost
  ) VALUES (
    'fffffff2-ffff-ffff-ffff-ffffffffff21', '44444444-4444-4444-4444-444444444444',
    'fffffff2-ffff-ffff-ffff-fffffffffff2', NULL, 'Cooper', 'Cooper', '265/70R17', 1, 500
  );
  CREATE TABLE public.goods_receipts (
    id uuid PRIMARY KEY,
    purchase_order_id uuid REFERENCES public.purchase_orders(id)
  );
  INSERT INTO public.goods_receipts (id, purchase_order_id)
  VALUES ('fffffff2-ffff-ffff-ffff-ffffffffff31', 'fffffff2-ffff-ffff-ffff-fffffffffff2');
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'fffffff2-ffff-ffff-ffff-fffffffffff2', 1,
      '10000000-0000-0000-0000-0000000000c2', 'linked receipt'
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'goods_receipt_delete_blocked',
    v_err = 'order has goods receipts'
      AND EXISTS (SELECT 1 FROM public.purchase_orders WHERE id = 'fffffff2-ffff-ffff-ffff-fffffffffff2')
      AND (SELECT count(*) FROM public.goods_receipts) = 1
      AND (SELECT confdeltype::text FROM pg_constraint WHERE conrelid = 'public.goods_receipts'::regclass AND contype = 'f') = 'a',
    coalesce(v_err, 'missing')
  );
  DROP TABLE public.goods_receipts;
  CREATE TABLE public.goods_receipts (id uuid PRIMARY KEY);
  SELECT err INTO v_err FROM public.gate_as(
    '11111111-1111-1111-1111-111111111111',
    $sql$SELECT public.delete_purchase_order(
      '44444444-4444-4444-4444-444444444444', 'fffffff2-ffff-ffff-ffff-fffffffffff2', 1,
      '10000000-0000-0000-0000-0000000000c3', 'unreadable link'
    )::text$sql$
  );
  INSERT INTO public.gate_result VALUES (
    'goods_receipt_link_incomplete',
    v_err = 'goods receipt link is incomplete'
      AND EXISTS (SELECT 1 FROM public.purchase_orders WHERE id = 'fffffff2-ffff-ffff-ffff-fffffffffff2'),
    coalesce(v_err, 'missing')
  );
  DROP TABLE public.goods_receipts;
END
$cases$;

SELECT step, ok, detail FROM public.gate_result ORDER BY step;
DO $final$
BEGIN
  IF EXISTS (SELECT 1 FROM public.gate_result WHERE NOT ok) THEN
    RAISE EXCEPTION 'purchase order allocation gate failed';
  END IF;
END
$final$;

-- Migration applied, reservation tables absent.
\ir purchase-order-allocation-verify.READONLY.sql
\ir purchase-order-allocation-preflight.READONLY.sql
