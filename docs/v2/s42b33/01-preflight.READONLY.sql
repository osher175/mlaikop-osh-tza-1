-- S4.2B.3.3 read-only preflight. Does not write.
-- A missing object or a NULL privilege result is a failure.
-- The status is PASS only when every listed check is true.

SELECT jsonb_build_object(
  'status', CASE
    WHEN count(*) = 24 AND count(*) FILTER (WHERE ok IS TRUE) = 24 THEN 'PASS'
    ELSE 'BLOCKED'
  END,
  'checks', count(*),
  'failures', COALESCE(jsonb_agg(check_name) FILTER (WHERE ok IS NOT TRUE), '[]'::jsonb)
)
FROM (
  SELECT 'registration_functions_absent' AS check_name,
    COALESCE(
      to_regprocedure('public.register_catalog_manufacturer(uuid,text,text[])') IS NULL
      AND to_regprocedure('public.register_catalog_tire_model(uuid,uuid,text,text[])') IS NULL
      AND to_regprocedure('public.catalog_manager_may_register(uuid)') IS NULL,
      false
    ) AS ok
  UNION ALL
  SELECT 'canonical_tables_present',
    COALESCE(
      to_regclass('public.brands') IS NOT NULL
      AND to_regclass('public.brand_aliases') IS NOT NULL
      AND to_regclass('public.tire_models') IS NOT NULL
      AND to_regclass('public.tire_model_aliases') IS NOT NULL,
      false
    )
  UNION ALL
  SELECT 'migration_role_owns_brands',
    COALESCE((
      SELECT relowner IS NOT DISTINCT FROM (SELECT oid FROM pg_roles WHERE rolname = current_user)
      FROM pg_class
      WHERE oid = 'public.brands'::regclass
    ), false)
  UNION ALL
  SELECT 'shared_write_reads_caller_session',
    COALESCE((
      SELECT position('auth.uid()' IN body) > 0
        AND position('auth.role()' IN body) > 0
        AND position('has_role_or_higher' IN body) > 0
        AND position('can_manage_business_imports' IN body) = 0
        AND position('current_user' IN body) = 0
      FROM (
        SELECT pg_get_functiondef(to_regprocedure('public.catalog_shared_can_write()')) AS body
      ) AS resolved
      WHERE body IS NOT NULL
    ), false)
  UNION ALL
  SELECT 'shared_catalog_table_privileges',
    COALESCE((
      SELECT count(*) = 4
        AND bool_and(present AND authenticated_select AND NOT authenticated_write AND NOT anon_any AND service_select)
        AND bool_and(CASE WHEN table_name = 'brands' THEN service_insert ELSE NOT service_insert END)
      FROM (
        SELECT
          name AS table_name,
          to_regclass(format('public.%I', name)) IS NOT NULL AS present,
          CASE
            WHEN to_regclass(format('public.%I', name)) IS NULL THEN false
            ELSE has_table_privilege('authenticated', format('public.%I', name), 'SELECT') IS TRUE
          END AS authenticated_select,
          CASE
            WHEN to_regclass(format('public.%I', name)) IS NULL THEN true
            ELSE has_table_privilege('authenticated', format('public.%I', name), 'INSERT') IS TRUE
              OR has_table_privilege('authenticated', format('public.%I', name), 'UPDATE') IS TRUE
              OR has_table_privilege('authenticated', format('public.%I', name), 'DELETE') IS TRUE
              OR has_table_privilege('authenticated', format('public.%I', name), 'TRUNCATE') IS TRUE
          END AS authenticated_write,
          CASE
            WHEN to_regclass(format('public.%I', name)) IS NULL THEN true
            ELSE has_table_privilege('anon', format('public.%I', name), 'SELECT') IS TRUE
              OR has_table_privilege('anon', format('public.%I', name), 'INSERT') IS TRUE
              OR has_table_privilege('anon', format('public.%I', name), 'UPDATE') IS TRUE
              OR has_table_privilege('anon', format('public.%I', name), 'DELETE') IS TRUE
          END AS anon_any,
          CASE
            WHEN to_regclass(format('public.%I', name)) IS NULL THEN false
            ELSE has_table_privilege('service_role', format('public.%I', name), 'SELECT') IS TRUE
          END AS service_select,
          CASE
            WHEN to_regclass(format('public.%I', name)) IS NULL THEN false
            ELSE has_table_privilege('service_role', format('public.%I', name), 'INSERT') IS TRUE
          END AS service_insert
        FROM (VALUES ('brands'), ('brand_aliases'), ('tire_models'), ('tire_model_aliases')) AS catalog(name)
      ) AS privileges
    ), false)
  UNION ALL
  SELECT 'catalog_column_privileges',
    COALESCE((
      SELECT count(*) >= 14
        AND count(DISTINCT table_name) = 4
        AND bool_and(authenticated_select AND NOT authenticated_write AND NOT anon_any AND service_select)
        AND bool_and(CASE WHEN table_name = 'brands' THEN service_insert ELSE NOT service_insert END)
        AND count(*) FILTER (WHERE table_name = 'brands' AND column_name IN ('id', 'name', 'tier')) = 3
        AND count(*) FILTER (WHERE table_name = 'brand_aliases' AND column_name IN ('brand_id', 'alias_name', 'normalized_alias')) = 3
        AND count(*) FILTER (WHERE table_name = 'tire_models' AND column_name IN ('id', 'brand_id', 'model_name', 'normalized_name')) = 4
        AND count(*) FILTER (WHERE table_name = 'tire_model_aliases' AND column_name IN ('tire_model_id', 'brand_id', 'alias_name', 'normalized_alias')) = 4
      FROM (
        SELECT
          column_table.table_name,
          column_table.column_name,
          has_column_privilege('authenticated', format('public.%I', column_table.table_name), column_table.column_name, 'SELECT') IS TRUE AS authenticated_select,
          (
            has_column_privilege('authenticated', format('public.%I', column_table.table_name), column_table.column_name, 'INSERT') IS TRUE
            OR has_column_privilege('authenticated', format('public.%I', column_table.table_name), column_table.column_name, 'UPDATE') IS TRUE
          ) AS authenticated_write,
          (
            has_column_privilege('anon', format('public.%I', column_table.table_name), column_table.column_name, 'SELECT') IS TRUE
            OR has_column_privilege('anon', format('public.%I', column_table.table_name), column_table.column_name, 'INSERT') IS TRUE
            OR has_column_privilege('anon', format('public.%I', column_table.table_name), column_table.column_name, 'UPDATE') IS TRUE
          ) AS anon_any,
          has_column_privilege('service_role', format('public.%I', column_table.table_name), column_table.column_name, 'SELECT') IS TRUE AS service_select,
          has_column_privilege('service_role', format('public.%I', column_table.table_name), column_table.column_name, 'INSERT') IS TRUE AS service_insert
        FROM information_schema.columns AS column_table
        WHERE column_table.table_schema = 'public'
          AND column_table.table_name IN ('brands', 'brand_aliases', 'tire_models', 'tire_model_aliases')
      ) AS privileges
    ), false)
  UNION ALL
  SELECT 'create_brand_if_missing_open_baseline',
    COALESCE((
      SELECT md5(replace(pg_get_functiondef(proc), E'\r\n', E'\n')) = '88512c9bd635ab278663dc3614615938'
        AND has_function_privilege('authenticated', proc, 'EXECUTE') IS TRUE
        AND has_function_privilege('service_role', proc, 'EXECUTE') IS TRUE
        AND has_function_privilege('anon', proc, 'EXECUTE') IS NOT TRUE
        AND position('is_active_business_actor' IN pg_get_functiondef(proc)) > 0
        AND position('catalog_normalize_name' IN pg_get_functiondef(proc)) = 0
        AND position('catalog_manager_may_register' IN pg_get_functiondef(proc)) = 0
      FROM (SELECT to_regprocedure('public.create_brand_if_missing(uuid,text,text)') AS proc) AS resolved
      WHERE proc IS NOT NULL
    ), false)
  UNION ALL
  SELECT 'existing_provenance_matches_or_is_absent',
    CASE
      WHEN to_regclass('public.catalog_registration_events') IS NULL THEN true
      ELSE COALESCE((
        SELECT (
          SELECT count(*)
          FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'catalog_registration_events'
        ) = 7
        AND NOT EXISTS (
          SELECT 1
          FROM information_schema.columns
          WHERE table_schema = 'public'
            AND table_name = 'catalog_registration_events'
            AND column_name NOT IN ('id', 'business_id', 'actor_id', 'entity_kind', 'entity_id', 'outcome', 'created_at')
        )
        AND NOT EXISTS (
          SELECT 1
          FROM (
            VALUES
              ('id', 'uuid', 'NO'),
              ('business_id', 'uuid', 'NO'),
              ('actor_id', 'uuid', 'NO'),
              ('entity_kind', 'text', 'NO'),
              ('entity_id', 'uuid', 'NO'),
              ('outcome', 'text', 'NO'),
              ('created_at', 'timestamp with time zone', 'NO')
          ) AS expected(column_name, data_type, is_nullable)
          WHERE NOT EXISTS (
            SELECT 1
            FROM information_schema.columns AS actual
            WHERE actual.table_schema = 'public'
              AND actual.table_name = 'catalog_registration_events'
              AND actual.column_name = expected.column_name
              AND actual.data_type = expected.data_type
              AND actual.is_nullable = expected.is_nullable
          )
        )
        AND EXISTS (
          SELECT 1 FROM pg_constraint
          WHERE conrelid = to_regclass('public.catalog_registration_events') AND contype = 'p'
        )
        AND EXISTS (
          SELECT 1 FROM pg_constraint
          WHERE conrelid = to_regclass('public.catalog_registration_events')
            AND contype = 'c'
            AND pg_get_constraintdef(oid) LIKE '%manufacturer%'
            AND pg_get_constraintdef(oid) LIKE '%tire_model%'
        )
        AND EXISTS (
          SELECT 1 FROM pg_constraint
          WHERE conrelid = to_regclass('public.catalog_registration_events')
            AND contype = 'c'
            AND pg_get_constraintdef(oid) LIKE '%created%'
            AND pg_get_constraintdef(oid) LIKE '%resolved%'
        )
      ), false)
    END
  UNION ALL
  SELECT signature,
    COALESCE((
      SELECT md5(replace(pg_get_functiondef(proc), E'\r\n', E'\n')) = expected_md5
      FROM (SELECT to_regprocedure(signature) AS proc) AS resolved
      WHERE proc IS NOT NULL
    ), false)
  FROM (
    VALUES
      ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'd51f18a4236c5c6bd44ca74a041e733a'),
      ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)', 'b33e23a4ce25ec82a89fa3fe080751cf'),
      ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)', '5a30694a735e74c0737c415c0e7fac6b'),
      ('public.catalog_normalize_name(text)', '29b2071d91ac5f4387db923019474f36'),
      ('public.catalog_name_lock(text,text)', '28c0a9485bbf2aa29b09ee22a9d88f8e'),
      ('public.catalog_shared_can_write()', '0b5aa6ccb9dd3be7645bb48a8723e89b'),
      ('public.catalog_actor_can_write(uuid)', '3a45f601fc7fab169e771924a9254e3c'),
      ('public.register_brand_alias(uuid,uuid,text)', 'a51cf81e5496a5948c3aa12a03efe401'),
      ('public.register_tire_model(uuid,uuid,text)', 'dbbc2eea403ac16192746658feabe2b6'),
      ('public.register_tire_model_alias(uuid,uuid,text)', '5748cd343cc0881ce8ab88ca0aa81132'),
      ('public.brands_s42b2_name_guard()', 'a63f49662fd1f616c5947a94ff568a6c'),
      ('public.tire_models_s42b2_name_guard()', '9eb8a19caf05612cb4d7c772efce370a'),
      ('public.brand_alias_before_write()', '459f18a8bb9b89235853dad8bf3cca33'),
      ('public.tire_model_alias_before_write()', '5f1206f8a5b71a875ff941322ca42c47'),
      ('public.can_manage_business_imports(uuid,uuid)', '9bcdfc44985b090d9ada68b399beaf0a'),
      ('public.can_business_write(uuid)', 'b622e5ac18bf1e53bf89550d90b9d666')
  ) AS expected(signature, expected_md5)
) AS checks;
