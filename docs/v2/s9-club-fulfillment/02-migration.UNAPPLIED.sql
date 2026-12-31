-- UNAPPLIED. Do not copy into supabase/migrations. Do not run on production until review.
-- S9 Club reservation fulfillment. Allocation remains a hold until Club marks it ready.
-- Employee fulfillment records the stored agreed total, the verified deposit, and the
-- confirmed remaining collection. Catalog retail is not overwritten.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $preconditions$
BEGIN
  IF to_regclass('public.club_inventory_allocations') IS NULL
     OR to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NULL
     OR to_regprocedure('public.club_release_inventory(uuid,uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'S9 fulfillment requires the club allocation package';
  END IF;
  IF to_regclass('public.club_allocation_settlements') IS NOT NULL THEN
    RAISE EXCEPTION 'S9 fulfillment objects already exist';
  END IF;
END;
$preconditions$;

ALTER TABLE public.club_inventory_allocations
  ADD COLUMN IF NOT EXISTS fulfillment_ready boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS ready_at timestamptz,
  ADD COLUMN IF NOT EXISTS ready_idempotency_key uuid,
  ADD COLUMN IF NOT EXISTS agreed_package_total_agorot integer,
  ADD COLUMN IF NOT EXISTS deposit_received_agorot integer,
  ADD COLUMN IF NOT EXISTS remaining_balance_agorot integer,
  ADD COLUMN IF NOT EXISTS appointment_id uuid,
  ADD COLUMN IF NOT EXISTS appointment_starts_at timestamptz,
  ADD COLUMN IF NOT EXISTS customer_display_name text,
  ADD COLUMN IF NOT EXISTS vehicle_display text,
  ADD COLUMN IF NOT EXISTS product_display_name text;

UPDATE public.club_inventory_allocations
SET agreed_package_total_agorot = round(agreed_package_total_ils * 100)::integer
WHERE agreed_package_total_agorot IS NULL
  AND agreed_package_total_ils IS NOT NULL;

ALTER TABLE public.club_inventory_allocations
  DROP CONSTRAINT IF EXISTS club_inventory_allocations_ready_amounts_check;
ALTER TABLE public.club_inventory_allocations
  ADD CONSTRAINT club_inventory_allocations_ready_amounts_check CHECK (
    fulfillment_ready IS NOT TRUE
    OR (
      agreed_package_total_agorot IS NOT NULL
      AND deposit_received_agorot IS NOT NULL
      AND remaining_balance_agorot IS NOT NULL
      AND agreed_package_total_agorot >= 0
      AND deposit_received_agorot >= 0
      AND remaining_balance_agorot >= 0
      AND deposit_received_agorot + remaining_balance_agorot = agreed_package_total_agorot
      AND agreed_package_total_agorot = round(agreed_package_total_ils * 100)::integer
    )
  );

CREATE UNIQUE INDEX IF NOT EXISTS club_inventory_allocations_ready_key
  ON public.club_inventory_allocations (business_id, ready_idempotency_key)
  WHERE ready_idempotency_key IS NOT NULL;

CREATE TABLE public.club_allocation_settlements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id),
  allocation_id uuid NOT NULL UNIQUE REFERENCES public.club_inventory_allocations(id),
  club_reservation_id uuid NOT NULL,
  sale_transaction_id uuid NOT NULL,
  salesperson_employee_id uuid NOT NULL,
  agreed_package_total_agorot integer NOT NULL,
  deposit_received_agorot integer NOT NULL,
  remaining_balance_agorot integer NOT NULL,
  balance_received_agorot integer NOT NULL,
  idempotency_key uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT club_allocation_settlements_amounts_check CHECK (
    agreed_package_total_agorot >= 0
    AND deposit_received_agorot >= 0
    AND remaining_balance_agorot >= 0
    AND balance_received_agorot >= 0
    AND deposit_received_agorot + remaining_balance_agorot = agreed_package_total_agorot
    AND balance_received_agorot = remaining_balance_agorot
  ),
  CONSTRAINT club_allocation_settlements_idempotency UNIQUE (business_id, idempotency_key)
);

ALTER TABLE public.club_allocation_settlements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.club_allocation_settlements FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.club_mark_allocation_ready(
  p_business_id uuid,
  p_allocation_id uuid,
  p_idempotency_key uuid,
  p_club_reservation_id uuid,
  p_agreed_package_total_agorot integer,
  p_deposit_received_agorot integer,
  p_remaining_balance_agorot integer,
  p_appointment_id uuid,
  p_appointment_starts_at timestamptz,
  p_customer_display_name text,
  p_vehicle_display text,
  p_product_display_name text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $ready$
DECLARE
  v_row public.club_inventory_allocations%ROWTYPE;
BEGIN
  IF p_business_id IS NULL OR p_allocation_id IS NULL OR p_idempotency_key IS NULL
     OR p_club_reservation_id IS NULL OR p_appointment_id IS NULL
     OR p_appointment_starts_at IS NULL THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_request');
  END IF;
  IF p_agreed_package_total_agorot IS NULL OR p_deposit_received_agorot IS NULL
     OR p_remaining_balance_agorot IS NULL
     OR p_agreed_package_total_agorot < 0
     OR p_deposit_received_agorot < 0
     OR p_remaining_balance_agorot < 0
     OR p_deposit_received_agorot + p_remaining_balance_agorot <> p_agreed_package_total_agorot THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_amounts');
  END IF;
  IF p_customer_display_name IS NULL OR char_length(btrim(p_customer_display_name)) < 1
     OR char_length(btrim(p_customer_display_name)) > 80
     OR p_vehicle_display IS NULL OR char_length(btrim(p_vehicle_display)) < 1
     OR char_length(btrim(p_vehicle_display)) > 80
     OR p_product_display_name IS NULL OR char_length(btrim(p_product_display_name)) < 1
     OR char_length(btrim(p_product_display_name)) > 120 THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_display');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_allocation_id::text, 0));

  SELECT * INTO v_row
  FROM public.club_inventory_allocations
  WHERE id = p_allocation_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'allocation_not_found');
  END IF;
  IF v_row.club_request_id IS DISTINCT FROM p_club_reservation_id THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'reservation_mismatch');
  END IF;
  IF v_row.status IS DISTINCT FROM 'allocated' THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'allocation_not_active');
  END IF;
  IF round(v_row.agreed_package_total_ils * 100)::integer IS DISTINCT FROM p_agreed_package_total_agorot THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'agreed_total_mismatch');
  END IF;

  IF v_row.fulfillment_ready THEN
    IF v_row.ready_idempotency_key IS DISTINCT FROM p_idempotency_key
       OR v_row.agreed_package_total_agorot IS DISTINCT FROM p_agreed_package_total_agorot
       OR v_row.deposit_received_agorot IS DISTINCT FROM p_deposit_received_agorot
       OR v_row.remaining_balance_agorot IS DISTINCT FROM p_remaining_balance_agorot
       OR v_row.appointment_id IS DISTINCT FROM p_appointment_id
       OR v_row.appointment_starts_at IS DISTINCT FROM p_appointment_starts_at
       OR v_row.customer_display_name IS DISTINCT FROM btrim(p_customer_display_name)
       OR v_row.vehicle_display IS DISTINCT FROM btrim(p_vehicle_display)
       OR v_row.product_display_name IS DISTINCT FROM btrim(p_product_display_name) THEN
      RETURN jsonb_build_object('status', 'rejected', 'reason', 'ready_conflict');
    END IF;
    RETURN jsonb_build_object(
      'status', 'ready',
      'allocation_id', v_row.id,
      'club_reservation_id', v_row.club_request_id,
      'replayed', true
    );
  END IF;

  UPDATE public.club_inventory_allocations
  SET fulfillment_ready = true,
      ready_at = now(),
      ready_idempotency_key = p_idempotency_key,
      agreed_package_total_agorot = p_agreed_package_total_agorot,
      deposit_received_agorot = p_deposit_received_agorot,
      remaining_balance_agorot = p_remaining_balance_agorot,
      appointment_id = p_appointment_id,
      appointment_starts_at = p_appointment_starts_at,
      customer_display_name = btrim(p_customer_display_name),
      vehicle_display = btrim(p_vehicle_display),
      product_display_name = btrim(p_product_display_name)
  WHERE id = v_row.id AND status = 'allocated' AND fulfillment_ready IS NOT TRUE;

  RETURN jsonb_build_object(
    'status', 'ready',
    'allocation_id', v_row.id,
    'club_reservation_id', v_row.club_request_id,
    'replayed', false
  );
END;
$ready$;

CREATE OR REPLACE FUNCTION public.club_allocation_fulfillment_status(
  p_business_id uuid,
  p_allocation_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $status$
DECLARE
  v_row public.club_inventory_allocations%ROWTYPE;
  v_settlement public.club_allocation_settlements%ROWTYPE;
BEGIN
  IF p_business_id IS NULL OR p_allocation_id IS NULL THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'invalid_request');
  END IF;
  SELECT * INTO v_row
  FROM public.club_inventory_allocations
  WHERE id = p_allocation_id AND business_id = p_business_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'rejected', 'reason', 'allocation_not_found');
  END IF;
  SELECT * INTO v_settlement
  FROM public.club_allocation_settlements
  WHERE allocation_id = v_row.id AND business_id = p_business_id;

  RETURN jsonb_build_object(
    'status', v_row.status,
    'allocation_id', v_row.id,
    'club_reservation_id', v_row.club_request_id,
    'fulfillment_ready', v_row.fulfillment_ready,
    'quantity', v_row.quantity,
    'agreed_package_total_agorot', COALESCE(v_row.agreed_package_total_agorot, round(v_row.agreed_package_total_ils * 100)::integer),
    'deposit_received_agorot', v_row.deposit_received_agorot,
    'remaining_balance_agorot', v_row.remaining_balance_agorot,
    'sale_transaction_id', v_row.sale_transaction_id,
    'settlement', CASE WHEN v_settlement.id IS NULL THEN NULL ELSE jsonb_build_object(
      'settlement_id', v_settlement.id,
      'sale_transaction_id', v_settlement.sale_transaction_id,
      'agreed_package_total_agorot', v_settlement.agreed_package_total_agorot,
      'deposit_received_agorot', v_settlement.deposit_received_agorot,
      'remaining_balance_agorot', v_settlement.remaining_balance_agorot,
      'balance_received_agorot', v_settlement.balance_received_agorot
    ) END
  );
END;
$status$;

CREATE OR REPLACE FUNCTION public.list_ready_club_allocations(p_business_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $list$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'allocation_id', a.id,
      'club_reservation_id', a.club_request_id,
      'product_id', a.product_id,
      'product_name', COALESCE(a.product_display_name, p.name),
      'quantity', a.quantity,
      'spec_snapshot', a.spec_snapshot,
      'customer_display_name', a.customer_display_name,
      'vehicle_display', a.vehicle_display,
      'appointment_starts_at', a.appointment_starts_at,
      'agreed_package_total_agorot', a.agreed_package_total_agorot,
      'deposit_received_agorot', a.deposit_received_agorot,
      'remaining_balance_agorot', a.remaining_balance_agorot
    ) ORDER BY a.appointment_starts_at, a.ready_at)
    FROM public.club_inventory_allocations a
    JOIN public.products p ON p.id = a.product_id AND p.business_id = a.business_id
    WHERE a.business_id = p_business_id
      AND a.status = 'allocated'
      AND a.fulfillment_ready IS TRUE
  ), '[]'::jsonb);
END;
$list$;

DROP FUNCTION IF EXISTS public.fulfill_club_allocation_sale(uuid, uuid, uuid, uuid, text);

CREATE OR REPLACE FUNCTION public.fulfill_club_allocation_sale(
  p_business_id uuid,
  p_allocation_id uuid,
  p_idempotency_key uuid,
  p_salesperson_employee_id uuid,
  p_balance_received_agorot integer,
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
  v_settlement public.club_allocation_settlements%ROWTYPE;
  v_txn uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_allocation_id IS NULL OR p_idempotency_key IS NULL
     OR p_salesperson_employee_id IS NULL OR p_balance_received_agorot IS NULL THEN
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
    SELECT * INTO v_settlement
    FROM public.club_allocation_settlements
    WHERE allocation_id = v_row.id AND business_id = p_business_id;
    RETURN jsonb_build_object(
      'status', 'fulfilled',
      'allocation_id', v_row.id,
      'transaction_id', v_row.sale_transaction_id,
      'settlement_id', v_settlement.id,
      'agreed_package_total_agorot', v_settlement.agreed_package_total_agorot,
      'deposit_received_agorot', v_settlement.deposit_received_agorot,
      'remaining_balance_agorot', v_settlement.remaining_balance_agorot,
      'balance_received_agorot', v_settlement.balance_received_agorot,
      'replayed', true
    );
  END IF;
  IF v_row.status <> 'allocated' THEN
    RAISE EXCEPTION 'allocation cannot be fulfilled';
  END IF;
  IF v_row.fulfillment_ready IS NOT TRUE THEN
    RAISE EXCEPTION 'allocation is not ready to fulfill' USING ERRCODE = '23514';
  END IF;
  IF p_balance_received_agorot IS DISTINCT FROM v_row.remaining_balance_agorot THEN
    RAISE EXCEPTION 'remaining balance confirmation required' USING ERRCODE = '23514';
  END IF;
  IF v_row.agreed_package_total_agorot IS NULL
     OR v_row.deposit_received_agorot + v_row.remaining_balance_agorot
        IS DISTINCT FROM v_row.agreed_package_total_agorot THEN
    RAISE EXCEPTION 'agreed reservation price required' USING ERRCODE = '23514';
  END IF;

  PERFORM 1
  FROM public.products
  WHERE id = v_row.product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product is not in this business';
  END IF;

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

  PERFORM set_config('mlaiko.club_fulfillment_sale', 'on', true);
  PERFORM set_config(
    'mlaiko.club_fulfillment_list_unit',
    COALESCE(v_row.catalog_unit_price_ils, 0)::text,
    true
  );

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

  v_txn := NULLIF(v_sale->>'transaction_id', '')::uuid;
  IF v_txn IS NULL THEN
    RAISE EXCEPTION 'sale was not recorded';
  END IF;

  INSERT INTO public.club_allocation_settlements (
    business_id, allocation_id, club_reservation_id, sale_transaction_id,
    salesperson_employee_id, agreed_package_total_agorot, deposit_received_agorot,
    remaining_balance_agorot, balance_received_agorot, idempotency_key
  ) VALUES (
    p_business_id, v_row.id, v_row.club_request_id, v_txn,
    p_salesperson_employee_id, v_row.agreed_package_total_agorot, v_row.deposit_received_agorot,
    v_row.remaining_balance_agorot, p_balance_received_agorot, p_idempotency_key
  )
  RETURNING * INTO v_settlement;

  UPDATE public.club_inventory_allocations
  SET status = 'fulfilled',
      sale_transaction_id = v_txn,
      fulfilled_at = now()
  WHERE id = v_row.id AND status = 'allocated';

  RETURN jsonb_build_object(
    'status', 'fulfilled',
    'allocation_id', v_row.id,
    'transaction_id', v_txn,
    'settlement_id', v_settlement.id,
    'agreed_package_total_agorot', v_settlement.agreed_package_total_agorot,
    'deposit_received_agorot', v_settlement.deposit_received_agorot,
    'remaining_balance_agorot', v_settlement.remaining_balance_agorot,
    'balance_received_agorot', v_settlement.balance_received_agorot,
    'replayed', COALESCE((v_sale->>'replayed')::boolean, false)
  );
END;
$fulfill$;

DO $sale_patch$
DECLARE
  def text;
BEGIN
  def := pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure);
  IF def LIKE '%mlaiko.club_fulfillment_sale%' THEN
    NULL;
  ELSIF def LIKE '%IF v_list IS NULL OR v_list <= 0 THEN%' THEN
    def := replace(
      def,
      'IF v_list IS NULL OR v_list <= 0 THEN
      RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';
    END IF;',
      'IF v_list IS NULL OR v_list <= 0 THEN
      IF current_setting(''mlaiko.club_fulfillment_sale'', true) IS DISTINCT FROM ''on'' THEN
        RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';
      END IF;
      v_list := COALESCE(
        NULLIF(current_setting(''mlaiko.club_fulfillment_list_unit'', true), '''')::numeric,
        v_price
      );
    END IF;'
    );
    EXECUTE def;
  ELSIF def LIKE '%IF v_price IS NULL OR v_price <= 0 THEN%' THEN
    def := replace(
      def,
      'IF v_price IS NULL OR v_price <= 0 THEN
    RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';
  END IF;',
      'IF v_price IS NULL OR v_price <= 0 THEN
    IF current_setting(''mlaiko.club_fulfillment_sale'', true) IS DISTINCT FROM ''on'' THEN
      RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';
    END IF;
    v_price := COALESCE(
      NULLIF(current_setting(''mlaiko.club_fulfillment_list_unit'', true), '''')::numeric,
      CASE WHEN v_qty > 0 THEN round(v_total / v_qty, 2) ELSE 0 END
    );
  END IF;'
    );
    EXECUTE def;
  ELSE
    RAISE EXCEPTION 'complete_quick_sale catalog-price check was not recognized';
  END IF;
END;
$sale_patch$;

DO $reverse_patch$
DECLARE
  def text;
BEGIN
  IF to_regprocedure('public.reverse_quick_sale(uuid,uuid,boolean)') IS NULL THEN
    RETURN;
  END IF;
  def := pg_get_functiondef('public.reverse_quick_sale(uuid,uuid,boolean)'::regprocedure);
  IF def LIKE '%club allocation sale cannot be reversed%' THEN
    RETURN;
  END IF;
  IF def NOT LIKE '%RAISE EXCEPTION ''sale not found'';%' THEN
    RAISE EXCEPTION 'reverse_quick_sale body was not recognized';
  END IF;
  def := replace(
    def,
    'RAISE EXCEPTION ''sale not found'';
  END IF;',
    'RAISE EXCEPTION ''sale not found'';
  END IF;
  IF to_regclass(''public.club_inventory_allocations'') IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM public.club_inventory_allocations
       WHERE sale_transaction_id = p_transaction_id
         AND business_id = p_business_id
         AND status = ''fulfilled''
     ) THEN
    RAISE EXCEPTION ''club allocation sale cannot be reversed'' USING ERRCODE = ''23514'';
  END IF;'
  );
  EXECUTE def;
END;
$reverse_patch$;

DO $operational$
BEGIN
  IF to_regprocedure('public.operational_inventory_row(jsonb)') IS NULL THEN
    RETURN;
  END IF;
  EXECUTE $fn$
    CREATE OR REPLACE FUNCTION public.operational_inventory_row(p_row jsonb)
    RETURNS jsonb
    LANGUAGE sql
    IMMUTABLE
    SET search_path TO 'public'
    AS $body$
      SELECT jsonb_strip_nulls(jsonb_build_object(
        'id', p_row -> 'id',
        'business_id', p_row -> 'business_id',
        'name', p_row -> 'name',
        'barcode', p_row -> 'barcode',
        'quantity', p_row -> 'quantity',
        'quantity_reserved', p_row -> 'quantity_reserved',
        'price', p_row -> 'price',
        'image', p_row -> 'image',
        'location', p_row -> 'location',
        'brand_id', p_row -> 'brand_id',
        'product_category_id', p_row -> 'product_category_id',
        'archived_at', p_row -> 'archived_at',
        'created_at', p_row -> 'created_at',
        'updated_at', p_row -> 'updated_at',
        'expiration_date', p_row -> 'expiration_date',
        'product_categories', p_row -> 'product_categories',
        'product_thresholds', p_row -> 'product_thresholds',
        'brands', p_row -> 'brands'
      ));
    $body$;
  $fn$;
END;
$operational$;

GRANT SELECT (quantity_reserved) ON public.products TO authenticated;

REVOKE ALL ON FUNCTION public.club_mark_allocation_ready(uuid, uuid, uuid, uuid, integer, integer, integer, uuid, timestamptz, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.club_allocation_fulfillment_status(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.club_mark_allocation_ready(uuid, uuid, uuid, uuid, integer, integer, integer, uuid, timestamptz, text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.club_allocation_fulfillment_status(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.list_ready_club_allocations(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fulfill_club_allocation_sale(uuid, uuid, uuid, uuid, integer, text) TO authenticated;

COMMIT;
