-- S4.2B.2 canonical tire catalog — read-only verification.
-- Run after 02. Does not write catalog data.

WITH function_defs AS (
  SELECT signature, md5(replace(pg_get_functiondef(regprocedure), E'\r\n', E'\n')) AS normalized_md5
  FROM (
    VALUES
      ('brand_alias_before_write()', 'public.brand_alias_before_write()'::regprocedure),
      ('brands_s42b2_name_guard()', 'public.brands_s42b2_name_guard()'::regprocedure),
      ('catalog_actor_can_write(uuid)', 'public.catalog_actor_can_write(uuid)'::regprocedure),
      ('catalog_format_load_speed(integer,text)', 'public.catalog_format_load_speed(integer,text)'::regprocedure),
      ('catalog_format_manufacturer_model(text,text)', 'public.catalog_format_manufacturer_model(text,text)'::regprocedure),
      ('catalog_identity_conflicts()', 'public.catalog_identity_conflicts()'::regprocedure),
      ('catalog_lock_product(uuid)', 'public.catalog_lock_product(uuid)'::regprocedure),
      ('catalog_name_lock(text,text)', 'public.catalog_name_lock(text,text)'::regprocedure),
      ('catalog_normalize_name(text)', 'public.catalog_normalize_name(text)'::regprocedure),
      ('catalog_refuse_truncate()', 'public.catalog_refuse_truncate()'::regprocedure),
      ('catalog_set_product_manufacturer(uuid,uuid,uuid)', 'public.catalog_set_product_manufacturer(uuid,uuid,uuid)'::regprocedure),
      ('catalog_shared_can_write()', 'public.catalog_shared_can_write()'::regprocedure),
      ('confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', 'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)'::regprocedure),
      ('confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)'::regprocedure),
      ('product_tire_spec_audit()', 'public.product_tire_spec_audit()'::regprocedure),
      ('product_tire_spec_events_freeze()', 'public.product_tire_spec_events_freeze()'::regprocedure),
      ('product_tire_specs_before_write()', 'public.product_tire_specs_before_write()'::regprocedure),
      ('products_s42b2_brand_guard()', 'public.products_s42b2_brand_guard()'::regprocedure),
      ('register_brand_alias(uuid,uuid,text)', 'public.register_brand_alias(uuid,uuid,text)'::regprocedure),
      ('register_tire_model(uuid,uuid,text)', 'public.register_tire_model(uuid,uuid,text)'::regprocedure),
      ('register_tire_model_alias(uuid,uuid,text)', 'public.register_tire_model_alias(uuid,uuid,text)'::regprocedure),
      ('resolve_manufacturer(text)', 'public.resolve_manufacturer(text)'::regprocedure),
      ('tire_model_alias_before_write()', 'public.tire_model_alias_before_write()'::regprocedure),
      ('tire_models_s42b2_brand_guard()', 'public.tire_models_s42b2_brand_guard()'::regprocedure),
      ('tire_models_s42b2_name_guard()', 'public.tire_models_s42b2_name_guard()'::regprocedure)
  ) AS installed(signature, regprocedure)
),
expected(signature, normalized_md5) AS (
  VALUES
    ('brand_alias_before_write()', '459f18a8bb9b89235853dad8bf3cca33'),
    ('brands_s42b2_name_guard()', 'a63f49662fd1f616c5947a94ff568a6c'),
    ('catalog_actor_can_write(uuid)', '3a45f601fc7fab169e771924a9254e3c'),
    ('catalog_format_load_speed(integer,text)', '4d0cdc2db02e8b974f378014c55542f2'),
    ('catalog_format_manufacturer_model(text,text)', '8ba6c9a230e3419939a715bb7b904767'),
    ('catalog_identity_conflicts()', '4670d8d0af64e8a26b8486730ca11058'),
    ('catalog_lock_product(uuid)', '40d6f6e5d5b22dd06008af06482e9c7a'),
    ('catalog_name_lock(text,text)', '28c0a9485bbf2aa29b09ee22a9d88f8e'),
    ('catalog_normalize_name(text)', '29b2071d91ac5f4387db923019474f36'),
    ('catalog_refuse_truncate()', '4c52a86bff48a515f6bef64e75989733'),
    ('catalog_set_product_manufacturer(uuid,uuid,uuid)', '5f31cbccc674e9ebdf7c4e34f450717e'),
    ('catalog_shared_can_write()', '0b5aa6ccb9dd3be7645bb48a8723e89b'),
    ('confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', '1997f8e0c5f7701d065b7ad4cb33f575'),
    ('confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'c92bb3ac664df893034aff30be05ea4d'),
    ('product_tire_spec_audit()', 'f1b3d11bb9fd9767722d2eb908ffd172'),
    ('product_tire_spec_events_freeze()', '2d8fbd93ffd13635ff2155851daf0a7d'),
    ('product_tire_specs_before_write()', 'a55457d64fd070d3a9a632409d4dc538'),
    ('products_s42b2_brand_guard()', 'e3f80b55c7b411aac6ab858ca0f78015'),
    ('register_brand_alias(uuid,uuid,text)', 'a51cf81e5496a5948c3aa12a03efe401'),
    ('register_tire_model(uuid,uuid,text)', 'dbbc2eea403ac16192746658feabe2b6'),
    ('register_tire_model_alias(uuid,uuid,text)', '5748cd343cc0881ce8ab88ca0aa81132'),
    ('resolve_manufacturer(text)', '0be7988cf4d33839e6e87f967c6b2484'),
    ('tire_model_alias_before_write()', '5f1206f8a5b71a875ff941322ca42c47'),
    ('tire_models_s42b2_brand_guard()', '649296c15fa3d9ca431db9240416abfa'),
    ('tire_models_s42b2_name_guard()', '9eb8a19caf05612cb4d7c772efce370a')
),
checks AS (
  SELECT ok, check_name, detail
  FROM (
    VALUES
      (to_regclass('public.brand_aliases') IS NOT NULL, 'brand_aliases', 'manufacturer alias table exists'),
      (to_regclass('public.tire_models') IS NOT NULL, 'tire_models', 'tire model table exists'),
      (to_regclass('public.tire_model_aliases') IS NOT NULL, 'tire_model_aliases', 'model alias table exists'),
      (to_regclass('public.product_tire_specs') IS NOT NULL, 'product_tire_specs', 'one specification extension exists'),
      (to_regclass('public.product_tire_spec_events') IS NOT NULL, 'product_tire_spec_events', 'specification audit exists'),
      (
        EXISTS (
          SELECT 1 FROM pg_constraint
          WHERE conrelid = 'public.product_tire_specs'::regclass
            AND contype = 'p'
            AND pg_get_constraintdef(oid) = 'PRIMARY KEY (product_id)'
        ),
        'one_spec_per_product',
        'product_id is the primary key'
      ),
      (
        EXISTS (
          SELECT 1 FROM pg_constraint
          WHERE conrelid = 'public.product_tire_specs'::regclass
            AND conname = 'i2_product_tire_specs_product_fkey'
        ),
        'spec_product_business_fkey',
        'specification business and product reference products'
      ),
      (
        NOT EXISTS (
          SELECT 1 FROM information_schema.columns
          WHERE table_schema = 'public'
            AND table_name = 'product_tire_specs'
            AND column_name IN ('brand_id', 'manufacturer_id')
        ),
        'no_second_manufacturer',
        'specification does not store a competing manufacturer'
      ),
      (
        (
          SELECT count(*)
          FROM information_schema.columns
          WHERE table_schema = 'public'
            AND table_name = 'product_tire_specs'
            AND column_name IN (
              'tire_model_id', 'width_mm', 'aspect_ratio', 'rim_inch', 'construction',
              'load_index', 'speed_rating', 'extra_load', 'run_flat', 'acoustic_foam',
              'oem_homologation', 'verification_provenance', 'verified_by', 'verified_at'
            )
            AND is_nullable = 'YES'
        ) = 14
        AND EXISTS (
          SELECT 1 FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'product_tire_specs'
            AND column_name IN ('created_at', 'updated_at', 'verification_state')
            AND is_nullable = 'NO'
          HAVING count(*) = 3
        ),
        'unknown_values_nullable',
        'unknown technical values stay nullable and timestamps are present'
      ),
      (
        (
          SELECT count(*)
          FROM information_schema.columns
          WHERE table_schema = 'public'
            AND table_name = 'product_tire_specs'
            AND column_name IN (
              'wet_grip_class', 'fuel_efficiency_class', 'external_noise_db', 'external_noise_class',
              'utqg_traction', 'utqg_temperature', 'utqg_treadwear',
              'eu_label_evidence', 'utqg_sidewall_evidence',
              'performance_verification_provenance', 'performance_verified_by', 'performance_verified_at'
            )
            AND is_nullable = 'YES'
        ) = 12
        AND (
          SELECT count(*)
          FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'product_tire_specs'
            AND column_name IN ('eu_label_applicability', 'utqg_applicability')
            AND is_nullable = 'NO'
            AND column_default = '''unknown''::text'
        ) = 2
        AND EXISTS (
          SELECT 1 FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'product_tire_specs'
            AND column_name = 'performance_verification_state'
            AND is_nullable = 'NO'
            AND column_default = '''unverified''::text'
        ),
        'performance_metadata_nullable',
        'performance ratings stay nullable and verification state defaults to unverified'
      ),
      (
        to_regclass('public.catalog_products_missing_performance') IS NOT NULL
        AND EXISTS (
          SELECT 1
          FROM pg_class
          WHERE oid = 'public.catalog_products_missing_performance'::regclass
            AND reloptions @> ARRAY['security_invoker=true']
        )
        AND has_table_privilege('authenticated', 'public.catalog_products_missing_performance', 'SELECT')
        AND NOT has_table_privilege('anon', 'public.catalog_products_missing_performance', 'SELECT')
        AND has_function_privilege(
          'authenticated',
          'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)',
          'EXECUTE'
        )
        AND NOT has_function_privilege(
          'anon',
          'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)',
          'EXECUTE'
        ),
        'performance_identification',
        'missing performance ratings are visible to authenticated users and confirmation is not anonymous'
      ),
      (
        EXISTS (
          SELECT 1 FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'product_tire_specs'
            AND column_name = 'business_id' AND is_nullable = 'NO'
        ),
        'spec_business_required',
        'specification business is required'
      ),
      (
        EXISTS (
          SELECT 1 FROM pg_class
          WHERE oid = 'public.product_tire_specs'::regclass
            AND relrowsecurity AND relforcerowsecurity
        )
        AND EXISTS (
          SELECT 1 FROM pg_class
          WHERE oid = 'public.brand_aliases'::regclass
            AND relrowsecurity AND relforcerowsecurity
        )
        AND EXISTS (
          SELECT 1 FROM pg_class
          WHERE oid = 'public.tire_models'::regclass
            AND relrowsecurity AND relforcerowsecurity
        )
        AND EXISTS (
          SELECT 1 FROM pg_class
          WHERE oid = 'public.tire_model_aliases'::regclass
            AND relrowsecurity AND relforcerowsecurity
        )
        AND EXISTS (
          SELECT 1 FROM pg_class
          WHERE oid = 'public.product_tire_spec_events'::regclass
            AND relrowsecurity AND relforcerowsecurity
        )
        AND EXISTS (
          SELECT 1 FROM pg_class
          WHERE oid = 'public.s42b2_catalog_tickets'::regclass
            AND relrowsecurity AND relforcerowsecurity
        ),
        'rls_forced',
        'row security is enabled and forced on every new catalog table'
      ),
      (
        NOT has_table_privilege('anon', 'public.product_tire_specs', 'INSERT')
        AND NOT has_table_privilege('anon', 'public.product_tire_specs', 'UPDATE')
        AND NOT has_table_privilege('anon', 'public.product_tire_specs', 'DELETE')
        AND NOT has_table_privilege('anon', 'public.product_tire_specs', 'SELECT')
        AND NOT has_table_privilege('anon', 'public.brand_aliases', 'SELECT')
        AND NOT has_table_privilege('anon', 'public.tire_models', 'INSERT'),
        'anon_denied',
        'anonymous role has no catalog privileges'
      ),
      (
        has_table_privilege('authenticated', 'public.brand_aliases', 'SELECT')
        AND NOT has_table_privilege('authenticated', 'public.brand_aliases', 'INSERT')
        AND NOT has_table_privilege('authenticated', 'public.tire_models', 'INSERT')
        AND NOT has_table_privilege('authenticated', 'public.tire_model_aliases', 'UPDATE')
        AND NOT has_table_privilege('authenticated', 'public.product_tire_spec_events', 'INSERT')
        AND NOT has_table_privilege('authenticated', 'public.product_tire_spec_events', 'UPDATE')
        AND NOT has_table_privilege('authenticated', 'public.product_tire_spec_events', 'DELETE'),
        'global_catalog_not_writable',
        'authenticated users can read shared catalog rows and cannot write them directly'
      ),
      (
        has_table_privilege('authenticated', 'public.product_tire_specs', 'SELECT')
        AND has_column_privilege('authenticated', 'public.product_tire_specs', 'width_mm', 'UPDATE')
        AND has_column_privilege('authenticated', 'public.product_tire_specs', 'verification_state', 'UPDATE')
        AND NOT has_column_privilege('authenticated', 'public.product_tire_specs', 'verified_by', 'UPDATE')
        AND NOT has_column_privilege('authenticated', 'public.product_tire_specs', 'verified_at', 'UPDATE')
        AND NOT has_column_privilege('authenticated', 'public.product_tire_specs', 'verification_provenance', 'UPDATE')
        AND has_table_privilege('service_role', 'public.product_tire_specs', 'SELECT')
        AND NOT has_table_privilege('service_role', 'public.product_tire_specs', 'INSERT'),
        'spec_grants',
        'authenticated writes are limited to granted columns and verification attribution stays protected'
      ),
      (
        EXISTS (
          SELECT 1 FROM pg_proc
          WHERE proname = 'product_tire_specs_before_write'
            AND prosecdef
            AND proconfig @> ARRAY['search_path=public']
        )
        AND EXISTS (
          SELECT 1 FROM pg_proc
          WHERE proname = 'register_brand_alias'
            AND prosecdef
            AND proconfig @> ARRAY['search_path=public']
        ),
        'definer_search_path',
        'authorization functions are security definer with a locked search path'
      ),
      (
        (SELECT count(*) FROM function_defs) = (SELECT count(*) FROM expected)
        AND NOT EXISTS (
          SELECT 1
          FROM function_defs AS installed
          FULL JOIN expected ON expected.signature = installed.signature
          WHERE installed.normalized_md5 IS DISTINCT FROM expected.normalized_md5
             OR installed.signature IS NULL
             OR expected.signature IS NULL
        ),
        'function_fingerprints',
        'normalized function fingerprints match the reviewed package'
      ),
      (
        to_regclass('public.s42b2_catalog_tickets') IS NOT NULL
        AND EXISTS (
          SELECT 1 FROM pg_class
          WHERE oid = 'public.s42b2_catalog_tickets'::regclass
            AND relrowsecurity AND relforcerowsecurity
        )
        AND NOT has_table_privilege('authenticated', 'public.s42b2_catalog_tickets', 'SELECT')
        AND NOT has_table_privilege('service_role', 'public.s42b2_catalog_tickets', 'SELECT')
        AND NOT has_table_privilege('service_role', 'public.s42b2_catalog_tickets', 'INSERT'),
        'confirmation_tickets_closed',
        'verification tickets have no application table privileges'
      ),
      (
        NOT has_table_privilege('authenticated', 'public.product_tire_specs', 'TRUNCATE')
        AND NOT has_table_privilege('service_role', 'public.product_tire_specs', 'TRUNCATE')
        AND NOT has_table_privilege('service_role', 'public.product_tire_spec_events', 'INSERT')
        AND NOT has_table_privilege('service_role', 'public.product_tire_spec_events', 'UPDATE')
        AND NOT has_table_privilege('service_role', 'public.product_tire_spec_events', 'DELETE')
        AND NOT has_table_privilege('service_role', 'public.product_tire_spec_events', 'TRUNCATE')
        AND NOT has_table_privilege('authenticated', 'public.brand_aliases', 'TRUNCATE')
        AND NOT has_table_privilege('service_role', 'public.tire_models', 'INSERT')
        AND NOT has_table_privilege('service_role', 'public.brand_aliases', 'INSERT'),
        'direct_writes_removed',
        'audit and shared catalog tables do not grant direct writes or truncate'
      ),
      (
        EXISTS (
          SELECT 1 FROM pg_trigger
          WHERE tgname = 'products_s42b2_brand_guard' AND tgrelid = 'public.products'::regclass AND NOT tgisinternal
        )
        AND EXISTS (
          SELECT 1 FROM pg_trigger
          WHERE tgname = 'brands_s42b2_name_guard' AND tgrelid = 'public.brands'::regclass AND NOT tgisinternal
        )
        AND EXISTS (
          SELECT 1 FROM pg_trigger
          WHERE tgname = 'tire_models_s42b2_brand_guard' AND tgrelid = 'public.tire_models'::regclass AND NOT tgisinternal
        )
        AND EXISTS (
          SELECT 1 FROM pg_trigger
          WHERE tgname = 'product_tire_spec_events_no_truncate' AND tgrelid = 'public.product_tire_spec_events'::regclass AND NOT tgisinternal
        ),
        'integrity_triggers',
        'manufacturer, name, and audit guards are installed'
      ),
      (
        (
          EXISTS (
            SELECT 1 FROM pg_constraint
            WHERE conname = 'products_s42b2_business_id_id_key'
              AND conrelid = 'public.products'::regclass
              AND pg_catalog.obj_description(oid, 'pg_constraint') = 's42b2-owned-product-identity-key'
          )
        )
        OR (
          NOT EXISTS (
            SELECT 1 FROM pg_constraint
            WHERE conname = 'products_s42b2_business_id_id_key'
              AND conrelid = 'public.products'::regclass
          )
          AND EXISTS (
            SELECT 1 FROM pg_constraint
            WHERE conrelid = 'public.products'::regclass
              AND contype IN ('u', 'p')
              AND pg_get_constraintdef(oid) LIKE '%(business_id, id)%'
          )
        ),
        'product_identity_recorded',
        'the product identity key is either pre-existing or marked as owned by this release'
      ),
      (
        has_function_privilege('authenticated', 'public.register_brand_alias(uuid,uuid,text)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.catalog_shared_can_write()', 'EXECUTE')
        AND NOT has_function_privilege('service_role', 'public.catalog_lock_product(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.product_tire_specs_before_write()', 'EXECUTE')
        AND NOT has_function_privilege('service_role', 'public.product_tire_specs_before_write()', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.product_tire_spec_audit()', 'EXECUTE')
        AND NOT has_function_privilege('service_role', 'public.products_s42b2_brand_guard()', 'EXECUTE')
        AND NOT has_function_privilege('authenticated', 'public.brand_alias_before_write()', 'EXECUTE')
        AND NOT has_function_privilege('service_role', 'public.catalog_actor_can_write(uuid)', 'EXECUTE')
        AND NOT has_function_privilege('anon', 'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'EXECUTE')
        AND has_table_privilege('authenticated', 'public.tire_model_aliases', 'SELECT')
        AND NOT has_table_privilege('authenticated', 'public.tire_model_aliases', 'INSERT')
        AND has_table_privilege('service_role', 'public.product_tire_spec_events', 'SELECT')
        AND NOT has_table_privilege('anon', 'public.s42b2_catalog_tickets', 'SELECT')
        AND NOT has_table_privilege('authenticated', 'public.product_tire_specs', 'TRUNCATE')
        AND NOT has_table_privilege('service_role', 'public.brand_aliases', 'TRUNCATE'),
        'function_privileges',
        'registration is callable, trigger functions are not, and inherited table grants are removed'
      )
  ) AS raw(ok, check_name, detail)
),
summary AS (
  SELECT COALESCE(
    jsonb_agg(jsonb_build_object('check', check_name, 'detail', detail) ORDER BY check_name)
      FILTER (WHERE NOT ok),
    '[]'::jsonb
  ) AS failures
  FROM checks
)
SELECT jsonb_build_object(
  'inspection', 's42b2-canonical-tire-catalog-verify',
  'status', CASE WHEN summary.failures = '[]'::jsonb THEN 'PASS' ELSE 'FAIL' END,
  'failures', summary.failures,
  'fingerprints', (
    SELECT COALESCE(jsonb_object_agg(signature, normalized_md5), '{}'::jsonb)
    FROM function_defs
  )
) AS verification
FROM summary;
