-- UNAPPLIED. Do not copy into supabase/migrations. Do not run on production until review.
-- Follow-up to the applied S9 package. complete_quick_sale still requires a catalog
-- price because the original replace used CRLF against an LF function body.
-- Ordinary sales keep the catalog-price requirement. Only a Club fulfillment
-- transaction may continue when the catalog price is missing.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $preconditions$
BEGIN
  IF to_regclass('public.club_allocation_settlements') IS NULL
     OR to_regprocedure('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)') IS NULL
     OR to_regprocedure('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)') IS NULL THEN
    RAISE EXCEPTION 'S9 sale catalog patch requires the applied S9 fulfillment package';
  END IF;
  IF pg_get_functiondef('public.fulfill_club_allocation_sale(uuid,uuid,uuid,uuid,integer,text)'::regprocedure)
       NOT LIKE '%mlaiko.club_fulfillment_sale%' THEN
    RAISE EXCEPTION 'S9 sale catalog patch requires fulfillment to set the sale GUC';
  END IF;
END;
$preconditions$;

DO $sale_patch$
DECLARE
  def text;
  needle text;
  replacement text;
BEGIN
  def := replace(
    pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure),
    E'\r\n',
    E'\n'
  );
  IF def LIKE '%mlaiko.club_fulfillment_sale%' THEN
    RETURN;
  END IF;

  needle :=
    'IF v_list IS NULL OR v_list <= 0 THEN' || E'\n' ||
    '      RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';' || E'\n' ||
    '    END IF;';
  replacement :=
    'IF v_list IS NULL OR v_list <= 0 THEN' || E'\n' ||
    '      IF current_setting(''mlaiko.club_fulfillment_sale'', true) IS DISTINCT FROM ''on'' THEN' || E'\n' ||
    '        RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';' || E'\n' ||
    '      END IF;' || E'\n' ||
    '      v_list := COALESCE(' || E'\n' ||
    '        NULLIF(current_setting(''mlaiko.club_fulfillment_list_unit'', true), '''')::numeric,' || E'\n' ||
    '        v_price' || E'\n' ||
    '      );' || E'\n' ||
    '    END IF;';

  IF position(needle in def) = 0 THEN
    RAISE EXCEPTION 'complete_quick_sale catalog-price check was not recognized';
  END IF;
  IF length(def) - length(replace(def, needle, '')) <> length(needle) THEN
    RAISE EXCEPTION 'complete_quick_sale catalog-price check is not unique';
  END IF;

  def := replace(def, needle, replacement);
  EXECUTE def;

  IF pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
       NOT LIKE '%mlaiko.club_fulfillment_sale%'
     OR pg_get_functiondef('public.complete_quick_sale(uuid,uuid,uuid,text,jsonb)'::regprocedure)
       NOT LIKE '%catalog price required%' THEN
    RAISE EXCEPTION 'complete_quick_sale catalog-price patch did not persist';
  END IF;
END;
$sale_patch$;

COMMIT;
