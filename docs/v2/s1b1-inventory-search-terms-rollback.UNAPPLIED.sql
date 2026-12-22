-- S1-B.3 rollback. Unapplied. Drops only the six-argument overload.
-- Production currently has the six-argument function installed.
-- Do not run this rollback unless an explicit production rollback is approved.
-- The original five-argument inventory_products_page remains in place.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.inventory_products_page(uuid, text, text, integer, integer, text[]);

DO $guard$
BEGIN
  IF to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer)') IS NULL THEN
    RAISE EXCEPTION 'rollback removed or lost the original five-argument function';
  END IF;
  IF to_regprocedure('public.inventory_products_page(uuid,text,text,integer,integer,text[])') IS NOT NULL THEN
    RAISE EXCEPTION 'six-argument overload is still present';
  END IF;
END;
$guard$;

COMMIT;
