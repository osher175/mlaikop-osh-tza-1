-- UNAPPLIED. Restore the unconditional catalog-price check on complete_quick_sale.
-- Leaves the rest of the applied S9 package in place.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $sale_rollback$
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
  IF def NOT LIKE '%mlaiko.club_fulfillment_sale%' THEN
    RETURN;
  END IF;

  needle :=
    'IF v_list IS NULL OR v_list <= 0 THEN' || E'\n' ||
    '      IF current_setting(''mlaiko.club_fulfillment_sale'', true) IS DISTINCT FROM ''on'' THEN' || E'\n' ||
    '        RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';' || E'\n' ||
    '      END IF;' || E'\n' ||
    '      v_list := COALESCE(' || E'\n' ||
    '        NULLIF(current_setting(''mlaiko.club_fulfillment_list_unit'', true), '''')::numeric,' || E'\n' ||
    '        v_price' || E'\n' ||
    '      );' || E'\n' ||
    '    END IF;';
  replacement :=
    'IF v_list IS NULL OR v_list <= 0 THEN' || E'\n' ||
    '      RAISE EXCEPTION ''catalog price required'' USING ERRCODE = ''23514'';' || E'\n' ||
    '    END IF;';

  IF position(needle in def) = 0 THEN
    RAISE EXCEPTION 'patched catalog-price check was not recognized';
  END IF;
  def := replace(def, needle, replacement);
  EXECUTE def;
END;
$sale_rollback$;

COMMIT;
