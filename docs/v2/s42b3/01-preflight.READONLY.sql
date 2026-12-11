-- S4.2B.3.2 read-only preflight. Does not write.
-- Confirms the installed confirmation functions, their privileges, and the
-- legacy verification contract before the additive guards are created.

SELECT jsonb_build_object(
  'status', CASE WHEN count(*) FILTER (WHERE NOT ok) = 0 THEN 'PASS' ELSE 'BLOCKED' END,
  'failures', COALESCE(jsonb_agg(check_name) FILTER (WHERE NOT ok), '[]'::jsonb)
)
FROM (
  SELECT 'installed_technical_confirm' AS check_name,
    to_regprocedure('public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)') IS NOT NULL
    AND md5(replace(pg_get_functiondef('public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)'::regprocedure), E'\r\n', E'\n'))
      = 'c92bb3ac664df893034aff30be05ea4d' AS ok
  UNION ALL
  SELECT 'installed_performance_confirm',
    to_regprocedure('public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)') IS NOT NULL
    AND md5(replace(pg_get_functiondef('public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)'::regprocedure), E'\r\n', E'\n'))
      = '1997f8e0c5f7701d065b7ad4cb33f575'
  UNION ALL
  SELECT 'installed_manufacturer_correction',
    to_regprocedure('public.catalog_set_product_manufacturer(uuid,uuid,uuid)') IS NOT NULL
    AND md5(replace(pg_get_functiondef('public.catalog_set_product_manufacturer(uuid,uuid,uuid)'::regprocedure), E'\r\n', E'\n'))
      = '5f31cbccc674e9ebdf7c4e34f450717e'
  UNION ALL
  SELECT 'installed_definer_and_search_path',
    (
      SELECT bool_and(proc.prosecdef AND proc.proowner = (SELECT oid FROM pg_roles WHERE rolname = current_user) AND 'search_path=public' = ANY (proc.proconfig))
      FROM pg_proc AS proc
      WHERE proc.oid IN (
        'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)'::regprocedure,
        'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)'::regprocedure,
        'public.catalog_set_product_manufacturer(uuid,uuid,uuid)'::regprocedure
      )
    )
  UNION ALL
  SELECT 'installed_privileges',
    has_function_privilege('authenticated', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
    AND has_function_privilege('authenticated', 'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', 'EXECUTE')
    AND has_function_privilege('authenticated', 'public.catalog_set_product_manufacturer(uuid,uuid,uuid)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.catalog_set_product_manufacturer(uuid,uuid,uuid)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.catalog_set_product_manufacturer(uuid,uuid,uuid)', 'EXECUTE')
  UNION ALL
  SELECT 'legacy_verification_compares_loaded_row',
    to_regprocedure('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)') IS NOT NULL
    AND md5(replace(pg_get_functiondef('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure), E'\r\n', E'\n'))
      = 'd9881b1a85daba2afae8b4c638e8ab92'
    AND position('specification or brand changed before verification' IN pg_get_functiondef('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure)) > 0
    AND EXISTS (
      SELECT 1 FROM pg_proc
      WHERE oid = 'public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure
        AND prosecdef
        AND 'search_path=public' = ANY (proconfig)
    )
  UNION ALL
  SELECT 'timestamp_guards_absent',
    to_regprocedure('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)') IS NULL
    AND to_regprocedure('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)') IS NULL
    AND to_regprocedure('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)') IS NULL
) AS checks;
