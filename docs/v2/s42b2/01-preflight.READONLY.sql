-- S4.2B.2 canonical tire catalog — read-only production inspection.
-- Safe to run before any catalog change. It does not insert, update, delete,
-- create objects, or take a lock beyond an ordinary read.
--
-- Run this first. Continue to 02 only when status is PASS.
-- existing_product_identity_key and reports_aggregate_present are observations.
-- Either value is valid. This package does not modify report functions.

WITH checks AS (
  SELECT ok, check_name, detail
  FROM (
    VALUES
      (
        to_regclass('public.products') IS NOT NULL,
        'products',
        'public.products is the only product catalog'
      ),
      (
        to_regclass('public.brands') IS NOT NULL,
        'brands',
        'public.brands is the canonical manufacturer table'
      ),
      (
        EXISTS (
          SELECT 1
          FROM pg_constraint
          WHERE conrelid = 'public.products'::regclass
            AND contype = 'p'
            AND pg_get_constraintdef(oid) = 'PRIMARY KEY (id)'
        ),
        'products_primary_key',
        'products.id is the primary key'
      ),
      (
        EXISTS (
          SELECT 1
          FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'products'
            AND column_name = 'business_id' AND is_nullable = 'NO'
        ),
        'products_business_id',
        'products.business_id is required'
      ),
      (
        EXISTS (
          SELECT 1
          FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'products'
            AND column_name = 'brand_id'
        ),
        'products_brand_id',
        'products.brand_id remains the manufacturer relationship'
      ),
      (
        (
          SELECT count(*)
          FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'products'
            AND column_name IN ('name', 'barcode', 'quantity', 'cost', 'price')
        ) = 5,
        'product_operational_columns',
        'name, barcode, quantity, cost and price are present'
      ),
      (
        to_regprocedure('public.is_business_member(uuid,uuid)') IS NOT NULL,
        'is_business_member',
        'membership helper is installed'
      ),
      (
        to_regprocedure('public.is_active_business_actor(uuid,uuid)') IS NOT NULL,
        'is_active_business_actor',
        'active business actor helper is installed'
      ),
        (
          to_regprocedure('public.can_business_write(uuid)') IS NOT NULL,
          'can_business_write',
          'business write gate is installed'
        ),
        (
          to_regprocedure('public.has_role_or_higher(user_role,uuid)') IS NOT NULL,
          'has_role_or_higher',
          'platform administrator helper is installed'
        ),
        (
          to_regclass('public.tire_model_aliases') IS NULL
            AND to_regclass('public.product_tire_spec_events') IS NULL
            AND to_regclass('public.s42b2_catalog_tickets') IS NULL
            AND to_regclass('public.catalog_products_missing_performance') IS NULL
            AND to_regclass('public.tire_models') IS NULL
            AND to_regclass('public.brand_aliases') IS NULL,
          'remaining_catalog_objects_absent',
          'canonical catalog objects are not already installed'
        ),
      (
        to_regclass('public.product_tire_specs') IS NOT NULL
          AND (SELECT count(*) FROM public.product_tire_specs) = 0
          AND to_regprocedure('public.product_tire_specs_guard()') IS NOT NULL
          AND to_regprocedure('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)') IS NOT NULL
          AND to_regprocedure('public.product_tire_specs_on_product_change()') IS NOT NULL
          AND to_regprocedure('public.can_verify_product_tire_spec(uuid)') IS NOT NULL,
        'product_tire_specs_baseline',
        'the existing empty tire specification table and its functions are present'
      ),
      (
        (
          SELECT count(*)
          FROM (
            VALUES
              ('public.can_verify_product_tire_spec(uuid)', true, '539de3f2009a32ce562ea6a53c79e294', '{postgres=X/postgres,authenticated=X/postgres}'),
              ('public.import_upgrade_is_member(uuid)', false, '66a625074e3cde1b1cd11536b275289e', '{postgres=X/postgres,authenticated=X/postgres}'),
              ('public.product_tire_specs_guard()', false, '917a968b23f7d22c463f22e048cf2506', '{postgres=X/postgres,authenticated=X/postgres,service_role=X/postgres}'),
              ('public.product_tire_specs_on_product_change()', true, '84f988f9f1e6efbf6762f589c516c715', '{postgres=X/postgres}'),
              ('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)', true, '93130f1ef30cdb5e60673e8a1d357b14', '{postgres=X/postgres,authenticated=X/postgres}')
          ) AS expected(signature, security_definer, normalized_md5, acl)
          WHERE (SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure(expected.signature)) IS NOT DISTINCT FROM expected.security_definer
            AND md5(replace(pg_get_functiondef(to_regprocedure(expected.signature)), E'\r\n', E'\n')) = expected.normalized_md5
            AND (SELECT proacl::text FROM pg_proc WHERE oid = to_regprocedure(expected.signature)) = expected.acl
            AND (SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid = to_regprocedure(expected.signature)) = 'postgres'
            AND (SELECT proconfig FROM pg_proc WHERE oid = to_regprocedure(expected.signature)) @> ARRAY['search_path=public']
        ) = 5
        AND (
          SELECT count(*)
          FROM pg_trigger
          WHERE NOT tgisinternal
            AND tgenabled = 'O'
            AND pg_get_triggerdef(oid) IN (
              'CREATE TRIGGER product_tire_specs_guard BEFORE INSERT OR UPDATE ON public.product_tire_specs FOR EACH ROW EXECUTE FUNCTION product_tire_specs_guard()',
              'CREATE TRIGGER product_tire_specs_guard_product_business BEFORE UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION product_tire_specs_on_product_change()',
              'CREATE TRIGGER product_tire_specs_invalidate_on_brand_change AFTER UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION product_tire_specs_on_product_change()'
            )
        ) = 3
        AND has_column_privilege('authenticated', 'public.product_tire_specs', 'internal_sku', 'UPDATE')
        AND NOT has_column_privilege('authenticated', 'public.product_tire_specs', 'verified_at', 'UPDATE')
        AND NOT has_column_privilege('authenticated', 'public.product_tire_specs', 'verified_by', 'UPDATE')
        AND (
          SELECT relrowsecurity AND relforcerowsecurity
          FROM pg_class
          WHERE oid = 'public.product_tire_specs'::regclass
        ),
        'production_baseline_identity',
        'function bodies, owners, security, privileges, and enabled triggers match the inspected production baseline'
      )
  ) AS raw(ok, check_name, detail)
),
summary AS (
  SELECT COALESCE(
    jsonb_agg(jsonb_build_object('check', check_name, 'detail', detail))
      FILTER (WHERE NOT ok),
    '[]'::jsonb
  ) AS failures
  FROM checks
)
SELECT jsonb_build_object(
  'inspection', 's42b2-canonical-tire-catalog-preflight',
  'status', CASE WHEN summary.failures = '[]'::jsonb THEN 'PASS' ELSE 'FAIL' END,
  'failures', summary.failures,
  'existing_product_identity_key', (
    SELECT pg_get_constraintdef(oid)
    FROM pg_constraint
    WHERE conrelid = to_regclass('public.products')
      AND contype = 'u'
      AND pg_get_constraintdef(oid) LIKE '%(business_id, id)%'
    LIMIT 1
  ),
  'reports_aggregate_present',
    to_regprocedure('public.reports_aggregate(uuid,timestamp with time zone,timestamp with time zone)') IS NOT NULL,
  'brand_authenticated_write_policies', COALESCE((
    SELECT jsonb_agg(policyname ORDER BY policyname)
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'brands'
      AND cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  ), '[]'::jsonb),
  'ambiguous_manufacturer_names', COALESCE((
    SELECT jsonb_agg(jsonb_build_object('normalized_name', normalized_name, 'names', names))
    FROM (
      SELECT lower(regexp_replace(btrim(name), '[[:space:]]+', ' ', 'g')) AS normalized_name,
             jsonb_agg(name ORDER BY name) AS names
      FROM public.brands
      GROUP BY lower(regexp_replace(btrim(name), '[[:space:]]+', ' ', 'g'))
      HAVING count(*) > 1
    ) AS grouped
  ), '[]'::jsonb)
) AS preflight
FROM summary;
