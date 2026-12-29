-- UNAPPLIED. Do not copy into supabase/migrations. Do not run on production until review.
-- Club inventory allocation. Physical stock stays products.quantity.
-- Available stock is products.quantity - products.quantity_reserved.
-- Club allocations and supplier-return reservations share quantity_reserved.
-- Apply after the production quantity lock so authenticated clients cannot write quantity_reserved.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $preconditions$
BEGIN
  IF to_regclass('public.products') IS NULL
     OR to_regclass('public.product_tire_specs') IS NULL THEN
    RAISE EXCEPTION 'club allocation requires products and product_tire_specs';
  END IF;
  IF to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NULL
     OR to_regprocedure('public.is_business_member(uuid,uuid)') IS NULL
     OR to_regprocedure('public.can_business_write(uuid)') IS NULL THEN
    RAISE EXCEPTION 'club allocation requires the current sale and business access checks';
  END IF;
  IF to_regclass('public.club_inventory_allocations') IS NOT NULL THEN
    RAISE EXCEPTION 'club allocation objects already exist';
  END IF;
  IF has_table_privilege('authenticated', 'public.products', 'UPDATE')
     OR has_table_privilege('anon', 'public.products', 'UPDATE') THEN
    RAISE EXCEPTION 'apply the production quantity lock before club allocation';
  END IF;
END;
$preconditions$;

DO $reserved$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'quantity_reserved'
  ) THEN
    ALTER TABLE public.products
      ADD COLUMN quantity_reserved integer NOT NULL DEFAULT 0;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'products_quantity_reserved_within_available'
  ) THEN
    ALTER TABLE public.products
      ADD CONSTRAINT products_quantity_reserved_within_available
      CHECK (quantity_reserved >= 0 AND quantity_reserved <= GREATEST(quantity, 0));
  END IF;
END;
$reserved$;

REVOKE UPDATE (quantity_reserved) ON public.products FROM PUBLIC, anon, authenticated;

CREATE TABLE public.club_inventory_allocations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  product_id uuid NOT NULL REFERENCES public.products(id),
  quantity integer NOT NULL,
  pool text NOT NULL,
  status text NOT NULL DEFAULT 'allocated',
  idempotency_key uuid NOT NULL,
  release_idempotency_key uuid,
  club_request_id uuid NOT NULL,
  spec_snapshot jsonb NOT NULL,
  catalog_unit_price_ils numeric(14,2) NOT NULL,
  catalog_package_total_ils numeric(14,2) NOT NULL,
  agreed_package_total_ils numeric(14,2) NOT NULL,
  sale_transaction_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  released_at timestamptz,
  fulfilled_at timestamptz,
  CONSTRAINT club_inventory_allocations_quantity_check CHECK (quantity IN (1, 2, 4)),
  CONSTRAINT club_inventory_allocations_pool_check CHECK (pool = 'physical'),
  CONSTRAINT club_inventory_allocations_status_check CHECK (status IN ('allocated', 'released', 'fulfilled')),
  CONSTRAINT club_inventory_allocations_catalog_price_check CHECK (catalog_unit_price_ils > 0 AND catalog_package_total_ils > 0),
  CONSTRAINT club_inventory_allocations_agreed_price_check CHECK (
    agreed_package_total_ils >= 0
    AND agreed_package_total_ils = round(agreed_package_total_ils, 2)
    AND agreed_package_total_ils <= catalog_package_total_ils
  ),
  CONSTRAINT club_inventory_allocations_idempotency_key UNIQUE (business_id, idempotency_key)
);

CREATE UNIQUE INDEX club_inventory_allocations_release_key
  ON public.club_inventory_allocations (business_id, release_idempotency_key)
  WHERE release_idempotency_key IS NOT NULL;

ALTER TABLE public.club_inventory_allocations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.club_inventory_allocations FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.products_guard_reserved_stock()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $guard$
BEGIN
  IF NEW.quantity_reserved IS NULL THEN
    NEW.quantity_reserved := 0;
  END IF;
  IF NEW.quantity_reserved < 0
     OR NEW.quantity_reserved > GREATEST(COALESCE(NEW.quantity, 0), 0) THEN
    RAISE EXCEPTION 'insufficient available stock' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$guard$;

DROP TRIGGER IF EXISTS products_guard_reserved_stock ON public.products;
CREATE TRIGGER products_guard_reserved_stock
BEFORE INSERT OR UPDATE OF quantity, quantity_reserved ON public.products
FOR EACH ROW
EXECUTE FUNCTION public.products_guard_reserved_stock();

CREATE OR REPLACE FUNCTION public.club_available_to_reserve(p_business_id uuid, p_product_id uuid)
RETURNS integer
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $available$
DECLARE
  v_quantity integer;
  v_reserved integer;
  v_archived timestamptz;
  v_verified boolean;
BEGIN
  SELECT p.quantity, COALESCE(p.quantity_reserved, 0), p.archived_at
    INTO v_quantity, v_reserved, v_archived
  FROM public.products p
  WHERE p.id = p_product_id AND p.business_id = p_business_id;
  IF NOT FOUND OR v_archived IS NOT NULL THEN
    RETURN NULL;
  END IF;
  SELECT s.verification_state = 'verified'
    INTO v_verified
  FROM public.product_tire_specs s
  WHERE s.product_id = p_product_id AND s.business_id = p_business_id;
  IF v_verified IS DISTINCT FROM true THEN
    RETURN NULL;
  END IF;
  IF v_quantity IS NULL OR v_quantity < 0 THEN
    RETURN NULL;
  END IF;
  RETURN GREATEST(v_quantity - v_reserved, 0);
END;
$available$;

CREATE OR REPLACE FUNCTION public.club_allocate_inventory(
  p_business_id uuid,
  p_idempotency_key uuid,
  p_product_id uuid,
  p_quantity integer,
  p_pool text,
  p_club_request_id uuid,
  p_spec jsonb,
  p_agreed_package_total_ils numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $allocate$
DECLARE
  v_existing public.club_inventory_allocations%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_spec public.product_tire_specs%ROWTYPE;
  v_allocation uuid;
  v_payload jsonb;
  v_catalog_package numeric(14,2);
BEGIN
  IF p_business_id IS NULL OR p_idempotency_key IS NULL OR p_product_id IS NULL
     OR p_club_request_id IS NULL OR p_spec IS NULL THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_request');
  END IF;
  IF p_quantity IS NULL OR p_quantity NOT IN (1, 2, 4) OR p_pool IS DISTINCT FROM 'physical' THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_request');
  END IF;
  IF p_agreed_package_total_ils IS NULL
     OR p_agreed_package_total_ils <> p_agreed_package_total_ils
     OR p_agreed_package_total_ils < 0
     OR p_agreed_package_total_ils <> round(p_agreed_package_total_ils, 2) THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_request');
  END IF;

  v_payload := jsonb_build_object(
    'product_id', p_product_id,
    'quantity', p_quantity,
    'pool', p_pool,
    'club_request_id', p_club_request_id,
    'spec', p_spec,
    'agreed_package_total_ils', round(p_agreed_package_total_ils, 2)
  );

  PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text || ':club-allocate:' || p_idempotency_key::text, 0));

  SELECT * INTO v_existing
  FROM public.club_inventory_allocations
  WHERE business_id = p_business_id AND idempotency_key = p_idempotency_key;
  IF FOUND THEN
    IF v_existing.product_id IS DISTINCT FROM p_product_id
       OR v_existing.quantity IS DISTINCT FROM p_quantity
       OR v_existing.pool IS DISTINCT FROM p_pool
       OR v_existing.club_request_id IS DISTINCT FROM p_club_request_id
       OR v_existing.spec_snapshot IS DISTINCT FROM p_spec
       OR v_existing.agreed_package_total_ils IS DISTINCT FROM round(p_agreed_package_total_ils, 2) THEN
      RETURN jsonb_build_object('status', 'rejected', 'reason', 'idempotency_conflict');
    END IF;
    RETURN jsonb_build_object(
      'status', CASE WHEN v_existing.status = 'allocated' THEN 'allocated' ELSE 'rejected' END,
      'reason', CASE WHEN v_existing.status = 'allocated' THEN NULL ELSE 'allocation_not_active' END,
      'allocation_id', v_existing.id,
      'quantity', v_existing.quantity,
      'agreed_package_total_ils', v_existing.agreed_package_total_ils,
      'replayed', true
    );
  END IF;

  SELECT * INTO v_product
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND OR v_product.archived_at IS NOT NULL THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'product_unavailable');
  END IF;

  SELECT * INTO v_spec
  FROM public.product_tire_specs
  WHERE product_id = p_product_id AND business_id = p_business_id;
  IF NOT FOUND OR v_spec.verification_state IS DISTINCT FROM 'verified' THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'product_unavailable');
  END IF;
  IF (p_spec->>'section_width_mm')::integer IS DISTINCT FROM v_spec.width_mm
     OR (p_spec->>'aspect_ratio')::integer IS DISTINCT FROM v_spec.aspect_ratio
     OR (p_spec->>'rim_diameter_in')::numeric IS DISTINCT FROM v_spec.rim_inch
     OR (p_spec->>'load_index')::integer IS DISTINCT FROM v_spec.load_index
     OR btrim(COALESCE(p_spec->>'speed_rating', '')) IS DISTINCT FROM btrim(COALESCE(v_spec.speed_rating, '')) THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'spec_mismatch');
  END IF;

  IF v_product.price IS NULL OR v_product.price <= 0 THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'product_unavailable');
  END IF;
  v_catalog_package := round(v_product.price * p_quantity, 2);
  IF round(p_agreed_package_total_ils, 2) > v_catalog_package THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_request');
  END IF;

  IF COALESCE(v_product.quantity, 0) - COALESCE(v_product.quantity_reserved, 0) < p_quantity THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'insufficient_stock');
  END IF;

  UPDATE public.products
  SET quantity_reserved = COALESCE(quantity_reserved, 0) + p_quantity,
      updated_at = now()
  WHERE id = p_product_id
    AND business_id = p_business_id
    AND COALESCE(quantity, 0) - COALESCE(quantity_reserved, 0) >= p_quantity;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'insufficient_stock');
  END IF;

  INSERT INTO public.club_inventory_allocations (
    business_id, product_id, quantity, pool, status, idempotency_key,
    club_request_id, spec_snapshot, catalog_unit_price_ils,
    catalog_package_total_ils, agreed_package_total_ils
  ) VALUES (
    p_business_id, p_product_id, p_quantity, 'physical', 'allocated', p_idempotency_key,
    p_club_request_id, p_spec, round(v_product.price, 2),
    v_catalog_package, round(p_agreed_package_total_ils, 2)
  )
  RETURNING id INTO v_allocation;

  RETURN jsonb_build_object(
    'status', 'allocated',
    'allocation_id', v_allocation,
    'quantity', p_quantity,
    'agreed_package_total_ils', round(p_agreed_package_total_ils, 2),
    'replayed', false
  );
END;
$allocate$;

CREATE OR REPLACE FUNCTION public.club_release_inventory(
  p_business_id uuid,
  p_allocation_id uuid,
  p_idempotency_key uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $release$
DECLARE
  v_row public.club_inventory_allocations%ROWTYPE;
BEGIN
  IF p_business_id IS NULL OR p_allocation_id IS NULL OR p_idempotency_key IS NULL THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_request');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_allocation_id::text, 0));

  SELECT * INTO v_row
  FROM public.club_inventory_allocations
  WHERE id = p_allocation_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'allocation_not_found');
  END IF;
  IF v_row.status = 'released' THEN
    RETURN jsonb_build_object(
      'status', 'released',
      'allocation_id', v_row.id,
      'quantity', v_row.quantity,
      'replayed', true
    );
  END IF;
  IF v_row.status = 'fulfilled' THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'already_fulfilled');
  END IF;

  PERFORM 1 FROM public.products
  WHERE id = v_row.product_id AND business_id = p_business_id
  FOR UPDATE;

  UPDATE public.products
  SET quantity_reserved = quantity_reserved - v_row.quantity,
      updated_at = now()
  WHERE id = v_row.product_id
    AND business_id = p_business_id
    AND quantity_reserved >= v_row.quantity;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'allocation_not_held');
  END IF;

  UPDATE public.club_inventory_allocations
  SET status = 'released',
      release_idempotency_key = p_idempotency_key,
      released_at = now()
  WHERE id = v_row.id AND status = 'allocated';

  RETURN jsonb_build_object(
    'status', 'released',
    'allocation_id', v_row.id,
    'quantity', v_row.quantity,
    'replayed', false
  );
END;
$release$;

CREATE OR REPLACE FUNCTION public.fulfill_club_allocation_sale(
  p_business_id uuid,
  p_allocation_id uuid,
  p_idempotency_key uuid,
  p_salesperson_employee_id uuid,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $fulfill$
DECLARE
  v_uid uuid := auth.uid();
  v_row public.club_inventory_allocations%ROWTYPE;
  v_sale jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_allocation_id IS NULL OR p_idempotency_key IS NULL
     OR p_salesperson_employee_id IS NULL THEN
    RAISE EXCEPTION 'invalid club allocation sale';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_allocation_id::text, 0));

  SELECT * INTO v_row
  FROM public.club_inventory_allocations
  WHERE id = p_allocation_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'allocation not found';
  END IF;
  IF v_row.status = 'fulfilled' THEN
    RETURN jsonb_build_object(
      'status', 'fulfilled',
      'allocation_id', v_row.id,
      'transaction_id', v_row.sale_transaction_id,
      'replayed', true
    );
  END IF;
  IF v_row.status <> 'allocated' THEN
    RAISE EXCEPTION 'allocation cannot be fulfilled';
  END IF;

  PERFORM 1
  FROM public.products
  WHERE id = v_row.product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product is not in this business';
  END IF;
  IF v_row.agreed_package_total_ils IS NULL THEN
    RAISE EXCEPTION 'agreed reservation price required' USING ERRCODE = '23514';
  END IF;

  -- Hold stays in place until the sale succeeds. Reserved units become
  -- sellable only inside this transaction, after the product row is locked.
  UPDATE public.products
  SET quantity_reserved = quantity_reserved - v_row.quantity,
      updated_at = now()
  WHERE id = v_row.product_id
    AND business_id = p_business_id
    AND quantity_reserved >= v_row.quantity
    AND quantity >= v_row.quantity;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'insufficient stock' USING ERRCODE = '23514';
  END IF;

  v_sale := public.complete_quick_sale(
    p_business_id,
    p_idempotency_key,
    p_salesperson_employee_id,
    p_notes,
    jsonb_build_array(jsonb_build_object(
      'product_id', v_row.product_id,
      'quantity', v_row.quantity,
      'line_total_gross', v_row.agreed_package_total_ils,
      'axle', 'single'
    ))
  );

  UPDATE public.club_inventory_allocations
  SET status = 'fulfilled',
      sale_transaction_id = NULLIF(v_sale->>'transaction_id', '')::uuid,
      fulfilled_at = now()
  WHERE id = v_row.id AND status = 'allocated';

  RETURN jsonb_build_object(
    'status', 'fulfilled',
    'allocation_id', v_row.id,
    'transaction_id', v_sale->>'transaction_id',
    'replayed', COALESCE((v_sale->>'replayed')::boolean, false)
  );
END;
$fulfill$;

REVOKE ALL ON FUNCTION public.club_available_to_reserve(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.club_allocate_inventory(uuid, uuid, uuid, integer, text, uuid, jsonb, numeric) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.club_release_inventory(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.club_available_to_reserve(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.club_allocate_inventory(uuid, uuid, uuid, integer, text, uuid, jsonb, numeric) TO service_role;
GRANT EXECUTE ON FUNCTION public.club_release_inventory(uuid, uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.fulfill_club_allocation_sale(uuid, uuid, uuid, uuid, text) TO authenticated;

COMMIT;
