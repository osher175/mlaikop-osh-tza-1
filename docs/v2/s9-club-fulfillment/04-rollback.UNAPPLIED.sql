-- UNAPPLIED. Do not copy into supabase/migrations.
-- Rollback S9 fulfillment only when no settlement row exists.
-- Restores the previous fulfill signature. Leaves allocation rows in place.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
BEGIN
  IF to_regclass('public.club_allocation_settlements') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.club_allocation_settlements) THEN
    RAISE EXCEPTION 'club fulfillment settlement rows exist; rollback refused';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.club_inventory_allocations WHERE fulfillment_ready IS TRUE OR status = 'fulfilled'
  ) THEN
    RAISE EXCEPTION 'ready or fulfilled club allocations exist; rollback refused';
  END IF;
END;
$guard$;

DROP FUNCTION IF EXISTS public.fulfill_club_allocation_sale(uuid, uuid, uuid, uuid, integer, text);
DROP FUNCTION IF EXISTS public.list_ready_club_allocations(uuid);
DROP FUNCTION IF EXISTS public.club_allocation_fulfillment_status(uuid, uuid);
DROP FUNCTION IF EXISTS public.club_mark_allocation_ready(uuid, uuid, uuid, uuid, integer, integer, integer, uuid, timestamptz, text, text, text);
DROP TABLE IF EXISTS public.club_allocation_settlements;

-- Restore the allocation-package fulfill RPC. Ready columns stay unused.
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

GRANT EXECUTE ON FUNCTION public.fulfill_club_allocation_sale(uuid, uuid, uuid, uuid, text) TO authenticated;

COMMIT;
