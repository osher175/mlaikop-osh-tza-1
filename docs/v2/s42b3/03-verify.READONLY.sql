-- S4.2B.3.2 read-only verification. Does not write.

SELECT jsonb_build_object(
  'status', CASE WHEN count(*) FILTER (WHERE NOT ok) = 0 THEN 'PASS' ELSE 'BLOCKED' END,
  'failures', COALESCE(jsonb_agg(check_name) FILTER (WHERE NOT ok), '[]'::jsonb)
)
FROM (
  SELECT 'technical_guard_authorizes_before_lock' AS check_name,
    position('Not authorized for this business' IN body) > 0
    AND position('Not authorized for this business' IN body) < position('catalog_lock_product' IN body)
    AND position('catalog_lock_product' IN body) < position('FOR UPDATE' IN body)
    AND position('specification changed before confirmation' IN body) > position('FOR UPDATE' IN body)
    AND position('can_verify_product_tire_spec' IN body) > 0 AS ok
  FROM (
    SELECT pg_get_functiondef('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'::regprocedure) AS body
  ) AS technical
  UNION ALL
  SELECT 'performance_guard_preserves_write_permission',
    position('Not authorized for this business' IN body) < position('catalog_lock_product' IN body)
    AND position('catalog_lock_product' IN body) < position('FOR UPDATE' IN body)
    AND position('can_verify_product_tire_spec' IN body) = 0
    AND position('specification changed before confirmation' IN body) > 0
  FROM (
    SELECT pg_get_functiondef('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'::regprocedure) AS body
  ) AS performance
  UNION ALL
  SELECT 'manufacturer_guard_authorizes_before_lock',
    position('Not authorized for this business' IN body) < position('catalog_lock_product' IN body)
    AND position('catalog_lock_product' IN body) < position('FOR UPDATE' IN body)
    AND position('manufacturer changed before correction' IN body) > position('FOR UPDATE' IN body)
  FROM (
    SELECT pg_get_functiondef('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'::regprocedure) AS body
  ) AS manufacturer
  UNION ALL
  SELECT 'wrapper_definer_owner_and_search_path',
    (
      SELECT bool_and(proc.prosecdef AND proc.proowner = (SELECT oid FROM pg_roles WHERE rolname = current_user) AND 'search_path=public' = ANY (proc.proconfig))
      FROM pg_proc AS proc
      WHERE proc.oid IN (
        'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'::regprocedure,
        'public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'::regprocedure,
        'public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'::regprocedure
      )
    )
  UNION ALL
  SELECT 'authenticated_uses_guards_only',
    has_function_privilege('authenticated', 'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'EXECUTE')
    AND has_function_privilege('authenticated', 'public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)', 'EXECUTE')
    AND has_function_privilege('authenticated', 'public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'EXECUTE')
    AND NOT has_function_privilege('service_role', 'public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'EXECUTE')
    AND NOT has_function_privilege('service_role', 'public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)', 'EXECUTE')
    AND NOT has_function_privilege('service_role', 'public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', 'EXECUTE')
    AND NOT has_function_privilege('authenticated', 'public.catalog_set_product_manufacturer(uuid,uuid,uuid)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.catalog_set_product_manufacturer(uuid,uuid,uuid)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
  UNION ALL
  SELECT 'installed_bodies_unchanged',
    md5(replace(pg_get_functiondef('public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)'::regprocedure), E'\r\n', E'\n'))
      = 'c92bb3ac664df893034aff30be05ea4d'
    AND md5(replace(pg_get_functiondef('public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)'::regprocedure), E'\r\n', E'\n'))
      = '1997f8e0c5f7701d065b7ad4cb33f575'
    AND md5(replace(pg_get_functiondef('public.catalog_set_product_manufacturer(uuid,uuid,uuid)'::regprocedure), E'\r\n', E'\n'))
      = '5f31cbccc674e9ebdf7c4e34f450717e'
  UNION ALL
  SELECT 'wrapper_fingerprints',
    md5(replace(pg_get_functiondef('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'::regprocedure), E'\r\n', E'\n'))
      = 'd51f18a4236c5c6bd44ca74a041e733a'
    AND md5(replace(pg_get_functiondef('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'::regprocedure), E'\r\n', E'\n'))
      = 'b33e23a4ce25ec82a89fa3fe080751cf'
    AND md5(replace(pg_get_functiondef('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'::regprocedure), E'\r\n', E'\n'))
      = '5a30694a735e74c0737c415c0e7fac6b'
  UNION ALL
  SELECT 'legacy_verification_unchanged',
    md5(replace(pg_get_functiondef('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure), E'\r\n', E'\n'))
      = 'd9881b1a85daba2afae8b4c638e8ab92'
    AND has_function_privilege('authenticated', 'public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)', 'EXECUTE')
) AS checks;
