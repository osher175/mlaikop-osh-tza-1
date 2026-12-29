-- UNAPPLIED. Do not copy into supabase/migrations. Do not run on production until review.
-- Rollback club inventory allocation only when no club allocation row exists.
-- Leaves quantity_reserved in place when supplier-return reservations already use it.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
BEGIN
  IF to_regclass('public.club_inventory_allocations') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.club_inventory_allocations) THEN
    RAISE EXCEPTION 'club allocation rows exist; rollback refused';
  END IF;
END;
$guard$;

DROP FUNCTION IF EXISTS public.fulfill_club_allocation_sale(uuid, uuid, uuid, uuid, text);
DROP FUNCTION IF EXISTS public.club_release_inventory(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public.club_allocate_inventory(uuid, uuid, uuid, integer, text, uuid, jsonb, numeric);
DROP FUNCTION IF EXISTS public.club_allocate_inventory(uuid, uuid, uuid, integer, text, uuid, jsonb);
DROP FUNCTION IF EXISTS public.club_available_to_reserve(uuid, uuid);
DROP TRIGGER IF EXISTS products_guard_reserved_stock ON public.products;
DROP FUNCTION IF EXISTS public.products_guard_reserved_stock();
DROP TABLE IF EXISTS public.club_inventory_allocations;

DO $column$
BEGIN
  IF to_regclass('public.supplier_return_reservations') IS NULL
     AND EXISTS (
       SELECT 1 FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'quantity_reserved'
     )
     AND NOT EXISTS (SELECT 1 FROM public.products WHERE quantity_reserved <> 0) THEN
    ALTER TABLE public.products DROP CONSTRAINT IF EXISTS products_quantity_reserved_within_available;
    ALTER TABLE public.products DROP COLUMN quantity_reserved;
  END IF;
END;
$column$;

COMMIT;
