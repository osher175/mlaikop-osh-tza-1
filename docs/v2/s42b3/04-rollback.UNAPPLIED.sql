-- S4.2B.3.2 rollback. Drops only the additive guards and restores authenticated
-- execute on the installed confirmation functions. service_role grants are not
-- changed. Catalog data is not touched.

BEGIN;

DO $s42b32_rollback_precondition$
DECLARE
  v_signature text;
  v_expected text;
BEGIN
  IF to_regprocedure('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)') IS NULL
     OR to_regprocedure('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)') IS NULL
     OR to_regprocedure('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'rollback precondition failed: timestamp guards are not installed';
  END IF;

  FOR v_signature, v_expected IN
    SELECT signature, normalized_md5
    FROM (
      VALUES
        ('public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'c92bb3ac664df893034aff30be05ea4d'),
        ('public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', '1997f8e0c5f7701d065b7ad4cb33f575'),
        ('public.catalog_set_product_manufacturer(uuid,uuid,uuid)', '5f31cbccc674e9ebdf7c4e34f450717e')
    ) AS expected(signature, normalized_md5)
  LOOP
    IF md5(replace(pg_get_functiondef(v_signature::regprocedure), E'\r\n', E'\n')) IS DISTINCT FROM v_expected
       OR NOT has_function_privilege('service_role', v_signature, 'EXECUTE')
       OR has_function_privilege('authenticated', v_signature, 'EXECUTE')
       OR has_function_privilege('anon', v_signature, 'EXECUTE') THEN
      RAISE EXCEPTION 'rollback precondition failed: % is no longer the installed function', v_signature;
    END IF;
  END LOOP;
END;
$s42b32_rollback_precondition$;

DROP FUNCTION public.confirm_product_tire_specification_at(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text, timestamptz);
DROP FUNCTION public.confirm_product_tire_performance_at(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text, timestamptz);
DROP FUNCTION public.catalog_set_product_manufacturer_at(uuid, uuid, uuid, uuid);

GRANT EXECUTE ON FUNCTION public.confirm_product_tire_specification(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_performance(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.catalog_set_product_manufacturer(uuid, uuid, uuid) TO authenticated;

DO $s42b32_rollback_postcondition$
DECLARE
  v_signature text;
BEGIN
  IF to_regprocedure('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)') IS NOT NULL
     OR to_regprocedure('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)') IS NOT NULL
     OR to_regprocedure('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'rollback postcondition failed: a timestamp guard remains';
  END IF;
  FOREACH v_signature IN ARRAY ARRAY[
    'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)',
    'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)',
    'public.catalog_set_product_manufacturer(uuid,uuid,uuid)'
  ]
  LOOP
    IF NOT has_function_privilege('authenticated', v_signature, 'EXECUTE')
       OR NOT has_function_privilege('service_role', v_signature, 'EXECUTE')
       OR has_function_privilege('anon', v_signature, 'EXECUTE') THEN
      RAISE EXCEPTION 'rollback postcondition failed: % privileges were not restored', v_signature;
    END IF;
    IF EXISTS (
      SELECT 1
      FROM pg_proc AS proc
      CROSS JOIN LATERAL aclexplode(proc.proacl) AS acl
      LEFT JOIN pg_roles AS role ON role.oid = acl.grantee
      WHERE proc.oid = v_signature::regprocedure
        AND acl.privilege_type = 'EXECUTE'
        AND COALESCE(role.rolname, 'public') NOT IN ('authenticated', 'service_role', current_user)
    ) THEN
      RAISE EXCEPTION 'rollback postcondition failed: % has an unexpected execute grantee', v_signature;
    END IF;
  END LOOP;
END;
$s42b32_rollback_postcondition$;

COMMIT;
