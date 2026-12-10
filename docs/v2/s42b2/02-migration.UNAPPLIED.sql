-- S4.2B.2 canonical tire catalog foundation.
-- Additive and unapplied. Do not copy this file into supabase/migrations
-- until it is approved. Do not run it against production from this repository.
--
-- This is not docs/v2/import-upgrade/i2/03-catalog.UNAPPLIED.sql.
-- Products remain the product catalog. Brands remain the manufacturer.
-- No product is deleted, merged, renamed, or backfilled.
-- No report function is replaced.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF to_regclass('public.products') IS NULL
     OR to_regclass('public.brands') IS NULL
     OR to_regprocedure('public.is_business_member(uuid,uuid)') IS NULL
     OR to_regprocedure('public.is_active_business_actor(uuid,uuid)') IS NULL
     OR to_regprocedure('public.can_business_write(uuid)') IS NULL THEN
    RAISE EXCEPTION 'catalog preflight dependencies are missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated')
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon')
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    RAISE EXCEPTION 'catalog authorization roles are missing';
  END IF;
  IF to_regprocedure('public.has_role_or_higher(user_role,uuid)') IS NULL THEN
    RAISE EXCEPTION 'platform administrator helper is missing';
  END IF;
  IF to_regclass('public.brand_aliases') IS NOT NULL
     OR to_regclass('public.tire_models') IS NOT NULL
     OR to_regclass('public.tire_model_aliases') IS NOT NULL
     OR to_regclass('public.product_tire_spec_events') IS NOT NULL
     OR to_regclass('public.s42b2_catalog_tickets') IS NOT NULL
     OR to_regclass('public.catalog_products_missing_performance') IS NOT NULL THEN
    RAISE EXCEPTION 'canonical tire catalog is already installed';
  END IF;
  IF to_regclass('public.product_tire_specs') IS NULL
     OR to_regprocedure('public.product_tire_specs_guard()') IS NULL
     OR to_regprocedure('public.product_tire_specs_on_product_change()') IS NULL
     OR to_regprocedure('public.can_verify_product_tire_spec(uuid)') IS NULL
     OR to_regprocedure('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)') IS NULL
     OR to_regprocedure('public.import_upgrade_is_member(uuid)') IS NULL THEN
    RAISE EXCEPTION 'production tire specification baseline is missing';
  END IF;
  LOCK TABLE public.products IN SHARE ROW EXCLUSIVE MODE;
  LOCK TABLE public.brands IN SHARE ROW EXCLUSIVE MODE;
  LOCK TABLE public.product_tire_specs IN SHARE ROW EXCLUSIVE MODE;
  IF EXISTS (SELECT 1 FROM public.product_tire_specs) THEN
    RAISE EXCEPTION 'product_tire_specs already contains data';
  END IF;
  IF (
    SELECT array_agg(attribute.attname ORDER BY attribute.attnum)
    FROM pg_attribute AS attribute
    WHERE attribute.attrelid = 'public.product_tire_specs'::regclass
      AND attribute.attnum > 0
      AND NOT attribute.attisdropped
  ) IS DISTINCT FROM ARRAY[
    'product_id', 'business_id', 'model_name', 'width_mm', 'aspect_ratio', 'rim_inch',
    'load_index', 'speed_rating', 'extra_marks', 'manufacturer_marking', 'internal_sku',
    'manufacturer_sku', 'created_at', 'load_index_secondary', 'updated_at', 'verified_at', 'verified_by'
  ]::name[] THEN
    RAISE EXCEPTION 'product_tire_specs columns are not the production baseline';
  END IF;
  IF (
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
  ) IS DISTINCT FROM 5 THEN
    RAISE EXCEPTION 'production tire specification functions do not match the inspected baseline';
  END IF;
  IF (
    SELECT count(*)
    FROM pg_trigger
    WHERE NOT tgisinternal
      AND tgenabled = 'O'
      AND pg_get_triggerdef(oid) IN (
        'CREATE TRIGGER product_tire_specs_guard BEFORE INSERT OR UPDATE ON public.product_tire_specs FOR EACH ROW EXECUTE FUNCTION product_tire_specs_guard()',
        'CREATE TRIGGER product_tire_specs_guard_product_business BEFORE UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION product_tire_specs_on_product_change()',
        'CREATE TRIGGER product_tire_specs_invalidate_on_brand_change AFTER UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION product_tire_specs_on_product_change()'
      )
  ) IS DISTINCT FROM 3
     OR NOT has_column_privilege('authenticated', 'public.product_tire_specs', 'internal_sku', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.product_tire_specs', 'verified_at', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.product_tire_specs', 'verified_by', 'UPDATE')
     OR NOT (
       SELECT relrowsecurity AND relforcerowsecurity
       FROM pg_class
       WHERE oid = 'public.product_tire_specs'::regclass
     ) THEN
    RAISE EXCEPTION 'production tire specification triggers or privileges do not match the inspected baseline';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM pg_trigger
    WHERE NOT tgisinternal
      AND tgname IN (
        'brands_s42b2_name_guard',
        'products_s42b2_brand_guard',
        'tire_models_s42b2_name_guard',
        'tire_models_s42b2_brand_guard'
      )
  ) THEN
    RAISE EXCEPTION 'canonical tire catalog triggers are already installed';
  END IF;
END;
$guard$;

DO $functions$
DECLARE
  v_signature text;
BEGIN
  FOREACH v_signature IN ARRAY ARRAY[
    'public.catalog_normalize_name(text)',
    'public.catalog_format_manufacturer_model(text,text)',
    'public.catalog_format_load_speed(integer,text)',
    'public.catalog_actor_can_write(uuid)',
    'public.catalog_shared_can_write()',
    'public.catalog_lock_product(uuid)',
    'public.catalog_name_lock(text,text)',
    'public.brand_alias_before_write()',
    'public.brands_s42b2_name_guard()',
    'public.tire_model_alias_before_write()',
    'public.tire_models_s42b2_name_guard()',
    'public.tire_models_s42b2_brand_guard()',
    'public.product_tire_specs_before_write()',
    'public.products_s42b2_brand_guard()',
    'public.product_tire_spec_audit()',
    'public.product_tire_spec_events_freeze()',
    'public.catalog_refuse_truncate()',
    'public.resolve_manufacturer(text)',
    'public.register_brand_alias(uuid,uuid,text)',
    'public.register_tire_model(uuid,uuid,text)',
    'public.register_tire_model_alias(uuid,uuid,text)',
    'public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)',
    'public.catalog_set_product_manufacturer(uuid,uuid,uuid)',
    'public.catalog_identity_conflicts()',
    'public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)'
  ]
  LOOP
    IF to_regprocedure(v_signature) IS NOT NULL THEN
      RAISE EXCEPTION 'catalog function already exists: %', v_signature;
    END IF;
  END LOOP;
END;
$functions$;

-- A composite identity key lets a specification reference one product in one
-- business. It is implied by the existing primary key, so it cannot reject
-- a current product. An equivalent key is left untouched.
DO $identity$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.products'::regclass
      AND contype IN ('u', 'p')
      AND pg_get_constraintdef(oid) LIKE '%(business_id, id)%'
  ) THEN
    ALTER TABLE public.products
      ADD CONSTRAINT products_s42b2_business_id_id_key UNIQUE (business_id, id);
    COMMENT ON CONSTRAINT products_s42b2_business_id_id_key ON public.products IS
      's42b2-owned-product-identity-key';
  END IF;
END;
$identity$;

CREATE FUNCTION public.catalog_normalize_name(p_value text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $function$
  SELECT NULLIF(
    regexp_replace(lower(btrim(coalesce(p_value, ''))), '[[:space:]]+', ' ', 'g'),
    ''
  );
$function$;

CREATE FUNCTION public.catalog_format_manufacturer_model(p_manufacturer text, p_model text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $function$
  SELECT CASE
    WHEN NULLIF(btrim(p_manufacturer), '') IS NULL THEN NULL
    WHEN NULLIF(btrim(p_model), '') IS NULL THEN btrim(p_manufacturer)
    ELSE btrim(p_manufacturer) || ' ' || btrim(p_model)
  END;
$function$;

CREATE FUNCTION public.catalog_format_load_speed(p_load_index integer, p_speed_rating text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $function$
  SELECT CASE
    WHEN p_load_index IS NULL OR p_speed_rating IS NULL THEN NULL
    ELSE p_load_index::text || p_speed_rating
  END;
$function$;

CREATE FUNCTION public.catalog_actor_can_write(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT auth.role() = 'service_role'
    OR (
      auth.uid() IS NOT NULL
      AND public.is_active_business_actor(p_business_id, auth.uid()) IS TRUE
      AND public.can_business_write(p_business_id) IS TRUE
    );
$function$;

REVOKE ALL ON FUNCTION public.catalog_normalize_name(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.catalog_format_manufacturer_model(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.catalog_format_load_speed(integer, text) FROM PUBLIC, anon;
CREATE FUNCTION public.catalog_shared_can_write()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT auth.role() = 'service_role'
    OR (
      auth.uid() IS NOT NULL
      AND public.has_role_or_higher('admin'::public.user_role, auth.uid()) IS TRUE
    );
$function$;

CREATE FUNCTION public.catalog_lock_product(p_product_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('s42b2-product'), hashtext(p_product_id::text));
END;
$function$;

CREATE FUNCTION public.catalog_name_lock(p_namespace text, p_name text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext(p_namespace), hashtext(p_name));
END;
$function$;

REVOKE ALL ON FUNCTION public.catalog_actor_can_write(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.catalog_shared_can_write() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.catalog_lock_product(uuid) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.catalog_name_lock(text, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.catalog_normalize_name(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.catalog_format_manufacturer_model(text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.catalog_format_load_speed(integer, text) TO authenticated, service_role;

CREATE TABLE public.brand_aliases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES public.brands (id) ON DELETE RESTRICT,
  alias_name text NOT NULL,
  normalized_alias text GENERATED ALWAYS AS (public.catalog_normalize_name(alias_name)) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT brand_aliases_name_present CHECK (
    alias_name = btrim(alias_name)
    AND alias_name = regexp_replace(alias_name, '[[:space:]]+', ' ', 'g')
    AND char_length(alias_name) BETWEEN 1 AND 80
  ),
  CONSTRAINT brand_aliases_normalized_present CHECK (normalized_alias IS NOT NULL),
  CONSTRAINT brand_aliases_normalized_alias_key UNIQUE (normalized_alias)
);

COMMENT ON TABLE public.brand_aliases IS
  'Alternate manufacturer names, including Hebrew and English, each owned by one brands row. Existing brands and product assignments are not merged or rewritten.';

CREATE TABLE public.tire_models (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  brand_id uuid NOT NULL REFERENCES public.brands (id) ON DELETE RESTRICT,
  model_name text NOT NULL,
  normalized_name text GENERATED ALWAYS AS (public.catalog_normalize_name(model_name)) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT tire_models_name_present CHECK (
    model_name = btrim(model_name)
    AND model_name = regexp_replace(model_name, '[[:space:]]+', ' ', 'g')
    AND char_length(model_name) BETWEEN 1 AND 80
  ),
  CONSTRAINT tire_models_normalized_present CHECK (normalized_name IS NOT NULL),
  CONSTRAINT tire_models_brand_name_key UNIQUE (brand_id, normalized_name),
  CONSTRAINT tire_models_id_brand_key UNIQUE (id, brand_id)
);

COMMENT ON TABLE public.tire_models IS
  'Canonical tire model. Exactly one manufacturer. Display formatting must place the manufacturer before the model.';

CREATE INDEX tire_models_brand_idx ON public.tire_models (brand_id);

CREATE TABLE public.tire_model_aliases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tire_model_id uuid NOT NULL,
  brand_id uuid NOT NULL,
  alias_name text NOT NULL,
  normalized_alias text GENERATED ALWAYS AS (public.catalog_normalize_name(alias_name)) STORED,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT tire_model_aliases_model_brand_fkey
    FOREIGN KEY (tire_model_id, brand_id)
    REFERENCES public.tire_models (id, brand_id)
    ON DELETE RESTRICT,
  CONSTRAINT tire_model_aliases_name_present CHECK (
    alias_name = btrim(alias_name)
    AND alias_name = regexp_replace(alias_name, '[[:space:]]+', ' ', 'g')
    AND char_length(alias_name) BETWEEN 1 AND 80
  ),
  CONSTRAINT tire_model_aliases_normalized_present CHECK (normalized_alias IS NOT NULL),
  CONSTRAINT tire_model_aliases_brand_alias_key UNIQUE (brand_id, normalized_alias)
);

COMMENT ON TABLE public.tire_model_aliases IS
  'Alternate model names owned by one model of one manufacturer. The same spelling may exist under a different manufacturer.';

ALTER TABLE public.product_tire_specs
  ADD COLUMN tire_model_id uuid REFERENCES public.tire_models (id) ON DELETE RESTRICT,
  ADD COLUMN construction text,
  ADD COLUMN extra_load boolean,
  ADD COLUMN run_flat boolean,
  ADD COLUMN acoustic_foam boolean,
  ADD COLUMN oem_homologation text,
  ADD COLUMN wet_grip_class text,
  ADD COLUMN fuel_efficiency_class text,
  ADD COLUMN external_noise_db integer,
  ADD COLUMN external_noise_class text,
  ADD COLUMN utqg_traction text,
  ADD COLUMN utqg_temperature text,
  ADD COLUMN utqg_treadwear integer,
  ADD COLUMN eu_label_applicability text NOT NULL DEFAULT 'unknown',
  ADD COLUMN utqg_applicability text NOT NULL DEFAULT 'unknown',
  ADD COLUMN eu_label_evidence text,
  ADD COLUMN utqg_sidewall_evidence text,
  ADD COLUMN performance_verification_state text NOT NULL DEFAULT 'unverified',
  ADD COLUMN performance_verification_provenance text,
  ADD COLUMN performance_verified_by uuid,
  ADD COLUMN performance_verified_at timestamptz,
  ADD COLUMN verification_state text NOT NULL DEFAULT 'unverified',
  ADD COLUMN verification_provenance text;

ALTER TABLE public.product_tire_specs
  ADD CONSTRAINT product_tire_specs_width_check CHECK (width_mm IS NULL OR width_mm BETWEEN 1 AND 999),
  ADD CONSTRAINT product_tire_specs_aspect_check CHECK (aspect_ratio IS NULL OR aspect_ratio BETWEEN 1 AND 100),
  ADD CONSTRAINT product_tire_specs_rim_check CHECK (rim_inch IS NULL OR (rim_inch > 0 AND rim_inch < 100)),
  ADD CONSTRAINT product_tire_specs_construction_check CHECK (construction IS NULL OR construction IN ('R', 'D', 'B')),
  ADD CONSTRAINT product_tire_specs_load_index_check CHECK (load_index IS NULL OR load_index BETWEEN 1 AND 279),
  ADD CONSTRAINT product_tire_specs_speed_rating_check CHECK (
    speed_rating IS NULL
    OR speed_rating ~ '^(A[1-8]|[BCDEFGJKLMNPQRSTUHVWY]|\(Y\))$'
  ),
  ADD CONSTRAINT product_tire_specs_oem_check CHECK (
    oem_homologation IS NULL
    OR (
      char_length(oem_homologation) BETWEEN 1 AND 32
      AND oem_homologation = btrim(oem_homologation)
    )
  ),
  ADD CONSTRAINT product_tire_specs_wet_grip_check CHECK (
    wet_grip_class IS NULL OR wet_grip_class IN ('A', 'B', 'C', 'D', 'E')
  ),
  ADD CONSTRAINT product_tire_specs_fuel_check CHECK (
    fuel_efficiency_class IS NULL OR fuel_efficiency_class IN ('A', 'B', 'C', 'D', 'E')
  ),
  ADD CONSTRAINT product_tire_specs_noise_db_check CHECK (
    external_noise_db IS NULL OR external_noise_db BETWEEN 50 AND 99
  ),
  ADD CONSTRAINT product_tire_specs_noise_class_check CHECK (
    external_noise_class IS NULL OR external_noise_class IN ('A', 'B', 'C')
  ),
  ADD CONSTRAINT product_tire_specs_utqg_traction_check CHECK (
    utqg_traction IS NULL OR utqg_traction IN ('AA', 'A', 'B', 'C')
  ),
  ADD CONSTRAINT product_tire_specs_utqg_temperature_check CHECK (
    utqg_temperature IS NULL OR utqg_temperature IN ('A', 'B', 'C')
  ),
  ADD CONSTRAINT product_tire_specs_utqg_treadwear_check CHECK (
    utqg_treadwear IS NULL OR utqg_treadwear BETWEEN 1 AND 1000
  ),
  ADD CONSTRAINT product_tire_specs_eu_applicability_check CHECK (
    eu_label_applicability IN ('unknown', 'applicable', 'not_applicable')
    AND (
      (
        eu_label_applicability IN ('unknown', 'not_applicable')
        AND wet_grip_class IS NULL
        AND fuel_efficiency_class IS NULL
        AND external_noise_db IS NULL
        AND external_noise_class IS NULL
        AND eu_label_evidence IS NULL
      )
      OR (
        eu_label_applicability = 'applicable'
        AND (eu_label_evidence IS NULL OR eu_label_evidence = 'label')
      )
    )
  ),
  ADD CONSTRAINT product_tire_specs_utqg_applicability_check CHECK (
    utqg_applicability IN ('unknown', 'applicable', 'not_applicable')
    AND (
      (
        utqg_applicability IN ('unknown', 'not_applicable')
        AND utqg_traction IS NULL
        AND utqg_temperature IS NULL
        AND utqg_treadwear IS NULL
        AND utqg_sidewall_evidence IS NULL
      )
      OR (
        utqg_applicability = 'applicable'
        AND (utqg_sidewall_evidence IS NULL OR utqg_sidewall_evidence = 'sidewall')
      )
    )
  ),
  ADD CONSTRAINT product_tire_specs_performance_verification_check CHECK (
    (
      performance_verification_state = 'unverified'
      AND performance_verification_provenance IS NULL
      AND performance_verified_by IS NULL
      AND performance_verified_at IS NULL
    )
    OR (
      performance_verification_state IN ('partial', 'verified')
      AND performance_verification_provenance = 'authorized_user'
      AND performance_verified_by IS NOT NULL
      AND performance_verified_at IS NOT NULL
    )
  ),
  ADD CONSTRAINT product_tire_specs_verification_check CHECK (
    (
      verification_state = 'unverified'
      AND verification_provenance IS NULL
      AND verified_by IS NULL
      AND verified_at IS NULL
    )
    OR (
      verification_state IN ('partial', 'verified')
      AND verification_provenance = 'authorized_user'
      AND verified_by IS NOT NULL
      AND verified_at IS NOT NULL
    )
  );

COMMENT ON TABLE public.product_tire_specs IS
  'One technical specification for an existing product. The manufacturer is products.brand_id and is not stored again here. Unknown values stay NULL. partial and verified record an authorized confirmation of the stored values; neither state grants customer vehicle fitment. A product name is never parsed into a verified specification.';
COMMENT ON COLUMN public.product_tire_specs.load_index IS
  'Stored separately from speed_rating so each can be filtered. Combined display is catalog_format_load_speed, for example 98Y.';
COMMENT ON COLUMN public.product_tire_specs.speed_rating IS
  'Stored separately from load_index. Combined text such as 98Y is rejected here.';
COMMENT ON COLUMN public.product_tire_specs.wet_grip_class IS
  'EU tyre label wet grip class A–E. NULL means unknown. It is not derived from UTQG traction.';
COMMENT ON COLUMN public.product_tire_specs.fuel_efficiency_class IS
  'EU tyre label fuel efficiency class A–E. NULL means unknown.';
COMMENT ON COLUMN public.product_tire_specs.external_noise_db IS
  'EU label external rolling noise in decibels. NULL means unknown. Zero is rejected.';
COMMENT ON COLUMN public.product_tire_specs.external_noise_class IS
  'EU label external rolling noise class A–C. NULL means unknown.';
COMMENT ON COLUMN public.product_tire_specs.utqg_traction IS
  'UTQG traction AA, A, B, or C. NULL means unknown. It is not derived from EU wet grip.';
COMMENT ON COLUMN public.product_tire_specs.utqg_temperature IS
  'UTQG temperature A, B, or C. NULL means unknown.';
COMMENT ON COLUMN public.product_tire_specs.utqg_treadwear IS
  'UTQG treadwear grade. NULL means unknown. Zero is rejected.';
COMMENT ON COLUMN public.product_tire_specs.eu_label_applicability IS
  'unknown means not entered. not_applicable is an explicit classification and stores no rating. applicable ratings stay NULL until entered.';
COMMENT ON COLUMN public.product_tire_specs.utqg_applicability IS
  'unknown means not entered. not_applicable is an explicit classification and stores no UTQG rating.';
COMMENT ON COLUMN public.product_tire_specs.eu_label_evidence IS
  'Manual EU label evidence. label when the EU ratings were read from the label. Independent of UTQG sidewall evidence.';
COMMENT ON COLUMN public.product_tire_specs.utqg_sidewall_evidence IS
  'Manual UTQG sidewall evidence. sidewall when the UTQG ratings were read from the sidewall. Independent of EU label evidence.';
COMMENT ON COLUMN public.product_tire_specs.performance_verification_state IS
  'Confirmation of entered performance ratings only. not_applicable groups remain NULL and are not verified numbers. Independent of technical fitment verification.';

CREATE INDEX product_tire_specs_business_idx ON public.product_tire_specs (business_id);
CREATE INDEX product_tire_specs_size_idx ON public.product_tire_specs (width_mm, aspect_ratio, rim_inch);
CREATE INDEX product_tire_specs_load_index_idx ON public.product_tire_specs (load_index);
CREATE INDEX product_tire_specs_speed_rating_idx ON public.product_tire_specs (speed_rating);
CREATE INDEX product_tire_specs_model_idx ON public.product_tire_specs (tire_model_id);

CREATE TABLE public.product_tire_spec_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id uuid NOT NULL,
  business_id uuid NOT NULL,
  action text NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
  old_row jsonb,
  new_row jsonb,
  actor_id uuid,
  previous_brand_id uuid,
  new_brand_id uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.product_tire_spec_events IS
  'Append-only history of product tire specification changes, including verification and its invalidation.';
COMMENT ON COLUMN public.product_tire_spec_events.previous_brand_id IS
  'Manufacturer before a correction. NULL for ordinary specification changes.';
COMMENT ON COLUMN public.product_tire_spec_events.new_brand_id IS
  'Manufacturer after a correction. NULL for ordinary specification changes.';

CREATE INDEX product_tire_spec_events_product_idx
  ON public.product_tire_spec_events (business_id, product_id, created_at);

CREATE FUNCTION public.brand_alias_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_norm text := public.catalog_normalize_name(NEW.alias_name);
BEGIN
  IF v_norm IS NULL THEN
    RAISE EXCEPTION 'invalid manufacturer alias' USING ERRCODE = '22023';
  END IF;
  PERFORM public.catalog_name_lock('s42b2-mfr', v_norm);
  IF EXISTS (
    SELECT 1
    FROM public.brands AS brand
    WHERE public.catalog_normalize_name(brand.name) = v_norm
      AND brand.id IS DISTINCT FROM NEW.brand_id
  ) THEN
    RAISE EXCEPTION 'normalized manufacturer alias is already another manufacturer name'
      USING ERRCODE = '23505';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.tire_model_alias_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_brand_id uuid;
  v_norm text := public.catalog_normalize_name(NEW.alias_name);
BEGIN
  IF v_norm IS NULL THEN
    RAISE EXCEPTION 'invalid tire model alias' USING ERRCODE = '22023';
  END IF;
  SELECT brand_id INTO v_brand_id
  FROM public.tire_models
  WHERE id = NEW.tire_model_id;
  IF v_brand_id IS NULL THEN
    RAISE EXCEPTION 'tire model does not exist' USING ERRCODE = '23503';
  END IF;
  IF NEW.brand_id IS NOT NULL AND NEW.brand_id IS DISTINCT FROM v_brand_id THEN
    RAISE EXCEPTION 'model alias manufacturer does not match the model' USING ERRCODE = '23514';
  END IF;
  NEW.brand_id := v_brand_id;
  PERFORM public.catalog_name_lock('s42b2-model', v_brand_id::text || ':' || v_norm);
  IF EXISTS (
    SELECT 1
    FROM public.tire_models AS model
    WHERE model.brand_id = v_brand_id
      AND public.catalog_normalize_name(model.model_name) = v_norm
      AND model.id IS DISTINCT FROM NEW.tire_model_id
  ) THEN
    RAISE EXCEPTION 'normalized model alias is already another model name'
      USING ERRCODE = '23505';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.product_tire_specs_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_business_id uuid;
  v_brand_id uuid;
  v_model_brand_id uuid;
  v_technical_changed boolean := false;
  v_known boolean;
  v_reverify_ticket boolean := false;
  v_performance_changed boolean := false;
  v_performance_ticket boolean := false;
  v_performance_any boolean := false;
  v_eu_resolved boolean := false;
  v_utqg_resolved boolean := false;
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public.catalog_lock_product(OLD.product_id);
    IF public.catalog_actor_can_write(OLD.business_id) IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  PERFORM public.catalog_lock_product(NEW.product_id);
  SELECT product.business_id, product.brand_id
    INTO v_business_id, v_brand_id
  FROM public.products AS product
  WHERE product.id = NEW.product_id
  FOR UPDATE;

  IF v_business_id IS NULL THEN
    RAISE EXCEPTION 'product does not exist' USING ERRCODE = '23503';
  END IF;
  IF NEW.business_id IS DISTINCT FROM v_business_id THEN
    RAISE EXCEPTION 'tire specification business does not match the product' USING ERRCODE = '23514';
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.product_id IS DISTINCT FROM OLD.product_id THEN
    RAISE EXCEPTION 'product identity cannot change' USING ERRCODE = '23514';
  END IF;

  IF NEW.tire_model_id IS NOT NULL THEN
    SELECT model.brand_id INTO v_model_brand_id
    FROM public.tire_models AS model
    WHERE model.id = NEW.tire_model_id
    FOR UPDATE;
    IF v_model_brand_id IS NULL THEN
      RAISE EXCEPTION 'tire model does not exist' USING ERRCODE = '23503';
    END IF;
    IF v_brand_id IS NULL OR v_model_brand_id IS DISTINCT FROM v_brand_id THEN
      RAISE EXCEPTION 'tire model belongs to a different manufacturer' USING ERRCODE = '23514';
    END IF;
    IF NEW.model_name IS NULL THEN
      SELECT model.model_name INTO NEW.model_name
      FROM public.tire_models AS model
      WHERE model.id = NEW.tire_model_id;
    ELSIF public.catalog_normalize_name(NEW.model_name) IS DISTINCT FROM (
      SELECT public.catalog_normalize_name(model.model_name)
      FROM public.tire_models AS model
      WHERE model.id = NEW.tire_model_id
    ) THEN
      RAISE EXCEPTION 'model name does not match the canonical tire model' USING ERRCODE = '23514';
    END IF;
  END IF;
  IF NEW.extra_load IS TRUE AND NOT ('xl' = ANY(COALESCE(NEW.extra_marks, ARRAY[]::text[])))
     OR NEW.extra_load IS FALSE AND 'xl' = ANY(COALESCE(NEW.extra_marks, ARRAY[]::text[]))
     OR NEW.run_flat IS TRUE AND NOT ('run_flat' = ANY(COALESCE(NEW.extra_marks, ARRAY[]::text[])))
     OR NEW.run_flat IS FALSE AND 'run_flat' = ANY(COALESCE(NEW.extra_marks, ARRAY[]::text[]))
     OR NEW.acoustic_foam IS TRUE AND NOT ('foam' = ANY(COALESCE(NEW.extra_marks, ARRAY[]::text[])))
     OR NEW.acoustic_foam IS FALSE AND 'foam' = ANY(COALESCE(NEW.extra_marks, ARRAY[]::text[]))
     OR (
       NEW.oem_homologation IS NOT NULL
       AND NEW.manufacturer_marking IS NOT NULL
       AND NEW.oem_homologation IS DISTINCT FROM NEW.manufacturer_marking
     ) THEN
    RAISE EXCEPTION 'structured variant fields contradict the retained legacy marks' USING ERRCODE = '23514';
  END IF;

  IF public.catalog_actor_can_write(NEW.business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF NEW.verification_provenance IS NOT NULL
     AND NEW.verification_provenance IS DISTINCT FROM 'authorized_user' THEN
    RAISE EXCEPTION 'verification provenance is not an authorized confirmation' USING ERRCODE = '23514';
  END IF;
  IF NEW.performance_verification_provenance IS NOT NULL
     AND NEW.performance_verification_provenance IS DISTINCT FROM 'authorized_user' THEN
    RAISE EXCEPTION 'performance provenance is not an authorized confirmation' USING ERRCODE = '23514';
  END IF;

  v_performance_ticket := EXISTS (
    SELECT 1
    FROM public.s42b2_catalog_tickets AS ticket
    WHERE ticket.product_id = NEW.product_id
      AND ticket.purpose = 'reverify_performance'
      AND ticket.actor_id IS NOT DISTINCT FROM auth.uid()
  );

  IF TG_OP = 'UPDATE' THEN
    v_technical_changed :=
      NEW.tire_model_id IS DISTINCT FROM OLD.tire_model_id
      OR NEW.width_mm IS DISTINCT FROM OLD.width_mm
      OR NEW.aspect_ratio IS DISTINCT FROM OLD.aspect_ratio
      OR NEW.model_name IS DISTINCT FROM OLD.model_name
      OR NEW.rim_inch IS DISTINCT FROM OLD.rim_inch
      OR NEW.construction IS DISTINCT FROM OLD.construction
      OR NEW.load_index IS DISTINCT FROM OLD.load_index
      OR NEW.load_index_secondary IS DISTINCT FROM OLD.load_index_secondary
      OR NEW.speed_rating IS DISTINCT FROM OLD.speed_rating
      OR NEW.extra_load IS DISTINCT FROM OLD.extra_load
      OR NEW.run_flat IS DISTINCT FROM OLD.run_flat
      OR NEW.acoustic_foam IS DISTINCT FROM OLD.acoustic_foam
      OR NEW.oem_homologation IS DISTINCT FROM OLD.oem_homologation
      OR NEW.extra_marks IS DISTINCT FROM OLD.extra_marks
      OR NEW.manufacturer_marking IS DISTINCT FROM OLD.manufacturer_marking;
    v_reverify_ticket := EXISTS (
      SELECT 1
      FROM public.s42b2_catalog_tickets AS ticket
      WHERE ticket.product_id = NEW.product_id
        AND ticket.purpose = 'reverify'
        AND ticket.actor_id IS NOT DISTINCT FROM auth.uid()
    );
    IF v_technical_changed AND OLD.verification_state IN ('partial', 'verified') THEN
      IF NEW.verification_state = 'unverified' THEN
        NEW.verification_provenance := NULL;
        NEW.verified_by := NULL;
        NEW.verified_at := NULL;
      ELSIF v_reverify_ticket AND NEW.verification_state IN ('partial', 'verified') THEN
        NULL;
      ELSE
        RAISE EXCEPTION 'technical change to a verified specification requires explicit confirmation'
          USING ERRCODE = '23514';
      END IF;
    ELSIF NOT v_reverify_ticket
          AND NOT v_technical_changed
          AND NEW.verification_state IS NOT DISTINCT FROM OLD.verification_state THEN
      NEW.verification_provenance := OLD.verification_provenance;
      NEW.verified_by := OLD.verified_by;
      NEW.verified_at := OLD.verified_at;
    END IF;

    v_performance_changed :=
      NEW.wet_grip_class IS DISTINCT FROM OLD.wet_grip_class
      OR NEW.fuel_efficiency_class IS DISTINCT FROM OLD.fuel_efficiency_class
      OR NEW.external_noise_db IS DISTINCT FROM OLD.external_noise_db
      OR NEW.external_noise_class IS DISTINCT FROM OLD.external_noise_class
      OR NEW.utqg_traction IS DISTINCT FROM OLD.utqg_traction
      OR NEW.utqg_temperature IS DISTINCT FROM OLD.utqg_temperature
      OR NEW.utqg_treadwear IS DISTINCT FROM OLD.utqg_treadwear
      OR NEW.eu_label_applicability IS DISTINCT FROM OLD.eu_label_applicability
      OR NEW.utqg_applicability IS DISTINCT FROM OLD.utqg_applicability
      OR NEW.eu_label_evidence IS DISTINCT FROM OLD.eu_label_evidence
      OR NEW.utqg_sidewall_evidence IS DISTINCT FROM OLD.utqg_sidewall_evidence;
    IF v_technical_changed AND OLD.performance_verification_state IN ('partial', 'verified') THEN
      NEW.performance_verification_state := 'unverified';
      NEW.performance_verification_provenance := NULL;
      NEW.performance_verified_by := NULL;
      NEW.performance_verified_at := NULL;
    ELSIF v_performance_changed AND OLD.performance_verification_state IN ('partial', 'verified') THEN
      IF NEW.performance_verification_state = 'unverified' AND NOT v_performance_ticket THEN
        NEW.performance_verification_provenance := NULL;
        NEW.performance_verified_by := NULL;
        NEW.performance_verified_at := NULL;
      ELSIF v_performance_ticket AND NEW.performance_verification_state IN ('partial', 'verified') THEN
        NULL;
      ELSE
        RAISE EXCEPTION 'performance change to a verified rating requires explicit confirmation'
          USING ERRCODE = '23514';
      END IF;
    ELSIF NOT v_performance_ticket
          AND NOT v_performance_changed
          AND NEW.performance_verification_state IS NOT DISTINCT FROM OLD.performance_verification_state THEN
      NEW.performance_verification_provenance := OLD.performance_verification_provenance;
      NEW.performance_verified_by := OLD.performance_verified_by;
      NEW.performance_verified_at := OLD.performance_verified_at;
    END IF;
    NEW.created_at := OLD.created_at;
    NEW.updated_at := clock_timestamp();
  END IF;

  v_known :=
    NEW.tire_model_id IS NOT NULL
    OR NEW.width_mm IS NOT NULL
    OR NEW.aspect_ratio IS NOT NULL
    OR NEW.model_name IS NOT NULL
    OR NEW.rim_inch IS NOT NULL
    OR NEW.construction IS NOT NULL
    OR NEW.load_index IS NOT NULL
    OR NEW.load_index_secondary IS NOT NULL
    OR NEW.speed_rating IS NOT NULL
    OR NEW.extra_load IS NOT NULL
    OR NEW.run_flat IS NOT NULL
    OR NEW.acoustic_foam IS NOT NULL
    OR NEW.oem_homologation IS NOT NULL;

  IF NEW.verification_state = 'unverified' THEN
    NEW.verification_provenance := NULL;
    NEW.verified_by := NULL;
    NEW.verified_at := NULL;
  ELSIF NEW.verification_state IN ('partial', 'verified') THEN
    IF NOT v_known THEN
      RAISE EXCEPTION 'empty specification cannot be verified' USING ERRCODE = '23514';
    END IF;
    IF TG_OP = 'INSERT'
       OR OLD.verification_state IS DISTINCT FROM NEW.verification_state
       OR v_reverify_ticket THEN
      IF auth.uid() IS NULL
         OR public.can_verify_product_tire_spec(NEW.business_id) IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
      END IF;
      NEW.verification_provenance := 'authorized_user';
      NEW.verified_by := auth.uid();
      NEW.verified_at := clock_timestamp();
    END IF;
  ELSE
    RAISE EXCEPTION 'unsupported verification state' USING ERRCODE = '23514';
  END IF;

  v_performance_any :=
    NEW.eu_label_applicability IS DISTINCT FROM 'unknown'
    OR NEW.utqg_applicability IS DISTINCT FROM 'unknown'
    OR NEW.wet_grip_class IS NOT NULL
    OR NEW.fuel_efficiency_class IS NOT NULL
    OR NEW.external_noise_db IS NOT NULL
    OR NEW.external_noise_class IS NOT NULL
    OR NEW.utqg_traction IS NOT NULL
    OR NEW.utqg_temperature IS NOT NULL
    OR NEW.utqg_treadwear IS NOT NULL;
  v_eu_resolved :=
    (
      NEW.eu_label_applicability = 'not_applicable'
      AND NEW.wet_grip_class IS NULL
      AND NEW.fuel_efficiency_class IS NULL
      AND NEW.external_noise_db IS NULL
      AND NEW.external_noise_class IS NULL
    )
    OR (
      NEW.eu_label_applicability = 'applicable'
      AND NEW.wet_grip_class IS NOT NULL
      AND NEW.fuel_efficiency_class IS NOT NULL
      AND NEW.external_noise_db IS NOT NULL
      AND NEW.external_noise_class IS NOT NULL
      AND NEW.eu_label_evidence = 'label'
    );
  v_utqg_resolved :=
    (
      NEW.utqg_applicability = 'not_applicable'
      AND NEW.utqg_traction IS NULL
      AND NEW.utqg_temperature IS NULL
      AND NEW.utqg_treadwear IS NULL
    )
    OR (
      NEW.utqg_applicability = 'applicable'
      AND NEW.utqg_traction IS NOT NULL
      AND NEW.utqg_temperature IS NOT NULL
      AND NEW.utqg_treadwear IS NOT NULL
      AND NEW.utqg_sidewall_evidence = 'sidewall'
    );

  IF NEW.performance_verification_state IN ('partial', 'verified') THEN
    IF NEW.eu_label_applicability = 'applicable'
       AND (NEW.wet_grip_class IS NOT NULL OR NEW.fuel_efficiency_class IS NOT NULL
            OR NEW.external_noise_db IS NOT NULL OR NEW.external_noise_class IS NOT NULL)
       AND NEW.eu_label_evidence IS DISTINCT FROM 'label' THEN
      RAISE EXCEPTION 'EU label evidence is required for entered EU ratings' USING ERRCODE = '23514';
    END IF;
    IF NEW.utqg_applicability = 'applicable'
       AND (NEW.utqg_traction IS NOT NULL OR NEW.utqg_temperature IS NOT NULL
            OR NEW.utqg_treadwear IS NOT NULL)
       AND NEW.utqg_sidewall_evidence IS DISTINCT FROM 'sidewall' THEN
      RAISE EXCEPTION 'UTQG sidewall evidence is required for entered UTQG ratings' USING ERRCODE = '23514';
    END IF;
  END IF;

  IF NEW.performance_verification_state = 'unverified' THEN
    NEW.performance_verification_provenance := NULL;
    NEW.performance_verified_by := NULL;
    NEW.performance_verified_at := NULL;
  ELSIF NEW.performance_verification_state = 'partial' THEN
    IF NOT v_performance_any THEN
      RAISE EXCEPTION 'empty performance metadata cannot be verified' USING ERRCODE = '23514';
    END IF;
    IF v_eu_resolved AND v_utqg_resolved THEN
      RAISE EXCEPTION 'complete performance review must be verified' USING ERRCODE = '23514';
    END IF;
    IF TG_OP = 'INSERT'
       OR v_performance_ticket
       OR OLD.performance_verification_state IS DISTINCT FROM NEW.performance_verification_state THEN
      IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'verification requires an acting user' USING ERRCODE = '42501';
      END IF;
      NEW.performance_verification_provenance := 'authorized_user';
      NEW.performance_verified_by := auth.uid();
      NEW.performance_verified_at := clock_timestamp();
    END IF;
  ELSIF NEW.performance_verification_state = 'verified' THEN
    IF NOT v_eu_resolved OR NOT v_utqg_resolved THEN
      RAISE EXCEPTION 'unknown performance value cannot be verified' USING ERRCODE = '23514';
    END IF;
    IF TG_OP = 'INSERT'
       OR v_performance_ticket
       OR OLD.performance_verification_state IS DISTINCT FROM NEW.performance_verification_state THEN
      IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'verification requires an acting user' USING ERRCODE = '42501';
      END IF;
      NEW.performance_verification_provenance := 'authorized_user';
      NEW.performance_verified_by := auth.uid();
      NEW.performance_verified_at := clock_timestamp();
    END IF;
  ELSE
    RAISE EXCEPTION 'unsupported performance verification state' USING ERRCODE = '23514';
  END IF;

  IF v_reverify_ticket THEN
    DELETE FROM public.s42b2_catalog_tickets
    WHERE product_id = NEW.product_id
      AND purpose = 'reverify'
      AND actor_id IS NOT DISTINCT FROM auth.uid();
    IF NOT FOUND THEN
      RAISE EXCEPTION 'confirmation ticket was not consumed' USING ERRCODE = '55000';
    END IF;
  END IF;

  IF v_performance_ticket THEN
    DELETE FROM public.s42b2_catalog_tickets
    WHERE product_id = NEW.product_id
      AND purpose = 'reverify_performance'
      AND actor_id IS NOT DISTINCT FROM auth.uid();
    IF NOT FOUND THEN
      RAISE EXCEPTION 'performance confirmation ticket was not consumed' USING ERRCODE = '55000';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.product_tire_spec_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_previous_brand_id uuid;
  v_new_brand_id uuid;
BEGIN
  SELECT ticket.previous_brand_id, ticket.next_brand_id
    INTO v_previous_brand_id, v_new_brand_id
  FROM public.s42b2_catalog_tickets AS ticket
  WHERE ticket.product_id = COALESCE(NEW.product_id, OLD.product_id)
    AND ticket.purpose = 'invalidate_manufacturer'
    AND ticket.actor_id IS NOT DISTINCT FROM auth.uid();

  INSERT INTO public.product_tire_spec_events (
    product_id, business_id, action, old_row, new_row, actor_id,
    previous_brand_id, new_brand_id
  )
  VALUES (
    COALESCE(NEW.product_id, OLD.product_id),
    COALESCE(NEW.business_id, OLD.business_id),
    TG_OP,
    CASE WHEN TG_OP = 'INSERT' THEN NULL ELSE to_jsonb(OLD) END,
    CASE WHEN TG_OP = 'DELETE' THEN NULL ELSE to_jsonb(NEW) END,
    auth.uid(),
    v_previous_brand_id,
    v_new_brand_id
  );
  RETURN COALESCE(NEW, OLD);
END;
$function$;

CREATE FUNCTION public.resolve_manufacturer(p_name text)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_norm text := public.catalog_normalize_name(p_name);
  v_brand_id uuid;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' AND auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Not authorized' USING ERRCODE = '42501';
  END IF;
  IF v_norm IS NULL THEN
    RETURN NULL;
  END IF;

  BEGIN
    SELECT brand.id INTO STRICT v_brand_id
    FROM public.brands AS brand
    WHERE public.catalog_normalize_name(brand.name) = v_norm;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      v_brand_id := NULL;
    WHEN TOO_MANY_ROWS THEN
      RAISE EXCEPTION 'manufacturer name is ambiguous' USING ERRCODE = '23505';
  END;

  IF v_brand_id IS NOT NULL THEN
    RETURN v_brand_id;
  END IF;

  SELECT alias.brand_id INTO v_brand_id
  FROM public.brand_aliases AS alias
  WHERE alias.normalized_alias = v_norm;
  RETURN v_brand_id;
END;
$function$;

CREATE FUNCTION public.register_brand_alias(
  p_business_id uuid,
  p_brand_id uuid,
  p_alias text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_norm text;
  v_owner uuid;
BEGIN
  IF public.catalog_shared_can_write() IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'shared catalog registration requires a platform administrator' USING ERRCODE = '42501';
  END IF;
  IF p_alias IS NULL
     OR char_length(p_alias) > 80
     OR p_alias <> btrim(p_alias)
     OR p_alias <> regexp_replace(p_alias, '[[:space:]]+', ' ', 'g') THEN
    RAISE EXCEPTION 'invalid manufacturer alias' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.brands WHERE id = p_brand_id) THEN
    RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';
  END IF;

  v_norm := public.catalog_normalize_name(p_alias);
  INSERT INTO public.brand_aliases (brand_id, alias_name)
  VALUES (p_brand_id, p_alias)
  ON CONFLICT (normalized_alias) DO NOTHING;

  SELECT brand_id INTO v_owner
  FROM public.brand_aliases
  WHERE normalized_alias = v_norm;
  IF v_owner IS DISTINCT FROM p_brand_id THEN
    RAISE EXCEPTION 'normalized manufacturer alias is already owned' USING ERRCODE = '23505';
  END IF;
  RETURN v_owner;
END;
$function$;

CREATE FUNCTION public.register_tire_model(
  p_business_id uuid,
  p_brand_id uuid,
  p_name text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_norm text;
  v_model_id uuid;
BEGIN
  IF public.catalog_shared_can_write() IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'shared catalog registration requires a platform administrator' USING ERRCODE = '42501';
  END IF;
  IF p_name IS NULL
     OR char_length(p_name) > 80
     OR p_name <> btrim(p_name)
     OR p_name <> regexp_replace(p_name, '[[:space:]]+', ' ', 'g') THEN
    RAISE EXCEPTION 'invalid tire model name' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.brands WHERE id = p_brand_id) THEN
    RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';
  END IF;

  v_norm := public.catalog_normalize_name(p_name);
  PERFORM public.catalog_name_lock('s42b2-model', p_brand_id::text || ':' || v_norm);
  SELECT id INTO v_model_id
  FROM public.tire_models
  WHERE brand_id = p_brand_id
    AND public.catalog_normalize_name(model_name) = v_norm;
  IF v_model_id IS NOT NULL THEN
    RETURN v_model_id;
  END IF;

  BEGIN
    INSERT INTO public.tire_models (brand_id, model_name)
    VALUES (p_brand_id, p_name)
    RETURNING id INTO v_model_id;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_model_id
    FROM public.tire_models
    WHERE brand_id = p_brand_id
      AND public.catalog_normalize_name(model_name) = v_norm;
    IF v_model_id IS NULL THEN
      RAISE;
    END IF;
  END;
  RETURN v_model_id;
END;
$function$;

CREATE FUNCTION public.register_tire_model_alias(
  p_business_id uuid,
  p_tire_model_id uuid,
  p_alias text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_brand_id uuid;
  v_norm text;
  v_owner uuid;
BEGIN
  IF public.catalog_shared_can_write() IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'shared catalog registration requires a platform administrator' USING ERRCODE = '42501';
  END IF;
  IF p_alias IS NULL
     OR char_length(p_alias) > 80
     OR p_alias <> btrim(p_alias)
     OR p_alias <> regexp_replace(p_alias, '[[:space:]]+', ' ', 'g') THEN
    RAISE EXCEPTION 'invalid tire model alias' USING ERRCODE = '22023';
  END IF;

  SELECT brand_id INTO v_brand_id
  FROM public.tire_models
  WHERE id = p_tire_model_id;
  IF v_brand_id IS NULL THEN
    RAISE EXCEPTION 'tire model does not exist' USING ERRCODE = '23503';
  END IF;

  v_norm := public.catalog_normalize_name(p_alias);
  INSERT INTO public.tire_model_aliases (tire_model_id, brand_id, alias_name)
  VALUES (p_tire_model_id, v_brand_id, p_alias)
  ON CONFLICT (brand_id, normalized_alias) DO NOTHING;

  SELECT tire_model_id INTO v_owner
  FROM public.tire_model_aliases
  WHERE brand_id = v_brand_id
    AND normalized_alias = v_norm;
  IF v_owner IS DISTINCT FROM p_tire_model_id THEN
    RAISE EXCEPTION 'normalized model alias is already owned' USING ERRCODE = '23505';
  END IF;
  RETURN v_owner;
END;
$function$;

REVOKE ALL ON FUNCTION public.brand_alias_before_write() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.tire_model_alias_before_write() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.product_tire_specs_before_write() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.product_tire_spec_audit() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.resolve_manufacturer(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.register_brand_alias(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.register_tire_model(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.register_tire_model_alias(uuid, uuid, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.resolve_manufacturer(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_brand_alias(uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_tire_model(uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_tire_model_alias(uuid, uuid, text) TO authenticated, service_role;

CREATE TABLE public.s42b2_catalog_tickets (
  product_id uuid PRIMARY KEY,
  actor_id uuid,
  purpose text NOT NULL CHECK (purpose IN ('reverify', 'reverify_performance', 'invalidate_manufacturer')),
  previous_brand_id uuid,
  next_brand_id uuid,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT s42b2_catalog_tickets_reverify_has_no_brand CHECK (
    purpose = 'invalidate_manufacturer'
    OR (previous_brand_id IS NULL AND next_brand_id IS NULL)
  )
);

COMMENT ON TABLE public.s42b2_catalog_tickets IS
  'Single-use authorization for one specification confirmation or manufacturer correction. A successful operation deletes its ticket before commit.';

ALTER TABLE public.s42b2_catalog_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.s42b2_catalog_tickets FORCE ROW LEVEL SECURITY;
REVOKE ALL ON public.s42b2_catalog_tickets FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.brands_s42b2_name_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_norm text := public.catalog_normalize_name(NEW.name);
  v_previous text := CASE
    WHEN TG_OP = 'UPDATE' THEN public.catalog_normalize_name(OLD.name)
    ELSE NULL
  END;
BEGIN
  IF v_norm IS NULL THEN
    RAISE EXCEPTION 'invalid manufacturer name' USING ERRCODE = '22023';
  END IF;
  IF TG_OP = 'UPDATE' AND v_previous IS NOT DISTINCT FROM v_norm THEN
    RETURN NEW;
  END IF;
  PERFORM public.catalog_name_lock('s42b2-mfr', v_norm);
  IF EXISTS (
    SELECT 1
    FROM public.brands AS brand
    WHERE public.catalog_normalize_name(brand.name) = v_norm
      AND brand.id IS DISTINCT FROM NEW.id
  ) THEN
    RAISE EXCEPTION 'manufacturer name is already used' USING ERRCODE = '23505';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.brand_aliases AS alias
    WHERE alias.normalized_alias = v_norm
      AND alias.brand_id IS DISTINCT FROM NEW.id
  ) THEN
    RAISE EXCEPTION 'manufacturer name collides with an existing alias' USING ERRCODE = '23505';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.tire_models_s42b2_name_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_norm text := public.catalog_normalize_name(NEW.model_name);
  v_previous text := CASE
    WHEN TG_OP = 'UPDATE' THEN public.catalog_normalize_name(OLD.model_name)
    ELSE NULL
  END;
BEGIN
  IF v_norm IS NULL THEN
    RAISE EXCEPTION 'invalid tire model name' USING ERRCODE = '22023';
  END IF;
  IF TG_OP = 'UPDATE'
     AND v_previous IS NOT DISTINCT FROM v_norm
     AND OLD.brand_id IS NOT DISTINCT FROM NEW.brand_id THEN
    RETURN NEW;
  END IF;
  PERFORM public.catalog_name_lock('s42b2-model', NEW.brand_id::text || ':' || v_norm);
  IF EXISTS (
    SELECT 1
    FROM public.tire_models AS model
    WHERE model.brand_id = NEW.brand_id
      AND public.catalog_normalize_name(model.model_name) = v_norm
      AND model.id IS DISTINCT FROM NEW.id
  ) THEN
    RAISE EXCEPTION 'tire model name is already used for this manufacturer' USING ERRCODE = '23505';
  END IF;
  IF to_regclass('public.tire_model_aliases') IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.tire_model_aliases AS alias
    WHERE alias.brand_id = NEW.brand_id
      AND alias.normalized_alias = v_norm
      AND alias.tire_model_id IS DISTINCT FROM NEW.id
  ) THEN
    RAISE EXCEPTION 'tire model name collides with an existing alias' USING ERRCODE = '23505';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.tire_models_s42b2_brand_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.brand_id IS DISTINCT FROM OLD.brand_id THEN
    RAISE EXCEPTION 'tire model manufacturer cannot be changed' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.products_s42b2_brand_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_model_id uuid;
  v_model_brand_id uuid;
  v_state text;
  v_performance_state text;
BEGIN
  IF NEW.business_id IS DISTINCT FROM OLD.business_id
     AND EXISTS (
       SELECT 1 FROM public.product_tire_specs WHERE product_id = OLD.id
     ) THEN
    RAISE EXCEPTION 'product business cannot change while a tire specification exists'
      USING ERRCODE = '23514';
  END IF;
  IF NEW.brand_id IS NOT DISTINCT FROM OLD.brand_id THEN
    DELETE FROM public.s42b2_catalog_tickets
    WHERE product_id = NEW.id
      AND purpose = 'invalidate_manufacturer';
    RETURN NEW;
  END IF;
  PERFORM public.catalog_lock_product(NEW.id);
  SELECT spec.tire_model_id, spec.verification_state, spec.performance_verification_state
    INTO v_model_id, v_state, v_performance_state
  FROM public.product_tire_specs AS spec
  WHERE spec.product_id = NEW.id
  FOR UPDATE;
  IF NOT FOUND THEN
    DELETE FROM public.s42b2_catalog_tickets
    WHERE product_id = NEW.id
      AND purpose = 'invalidate_manufacturer';
    RETURN NEW;
  END IF;
  IF v_model_id IS NOT NULL THEN
    SELECT model.brand_id INTO v_model_brand_id
    FROM public.tire_models AS model
    WHERE model.id = v_model_id
    FOR UPDATE;
    IF v_model_brand_id IS DISTINCT FROM NEW.brand_id THEN
      RAISE EXCEPTION 'product manufacturer conflicts with the assigned tire model'
        USING ERRCODE = '23514';
    END IF;
  END IF;
  IF v_state IN ('partial', 'verified') THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.s42b2_catalog_tickets AS ticket
      WHERE ticket.product_id = NEW.id
        AND ticket.purpose = 'invalidate_manufacturer'
        AND ticket.actor_id IS NOT DISTINCT FROM auth.uid()
        AND ticket.previous_brand_id IS NOT DISTINCT FROM OLD.brand_id
        AND ticket.next_brand_id IS NOT DISTINCT FROM NEW.brand_id
    ) THEN
      RAISE EXCEPTION 'changing a verified manufacturer requires explicit correction'
        USING ERRCODE = '23514';
    END IF;
    UPDATE public.product_tire_specs
    SET verification_state = 'unverified',
        performance_verification_state = 'unverified'
    WHERE product_id = NEW.id;
  ELSIF v_performance_state IN ('partial', 'verified') THEN
    UPDATE public.product_tire_specs
    SET performance_verification_state = 'unverified'
    WHERE product_id = NEW.id;
  ELSE
    UPDATE public.product_tire_specs
    SET updated_at = clock_timestamp()
    WHERE product_id = NEW.id;
  END IF;
  DELETE FROM public.s42b2_catalog_tickets
  WHERE product_id = NEW.id
    AND purpose = 'invalidate_manufacturer'
    AND actor_id IS NOT DISTINCT FROM auth.uid();
  IF v_state IN ('partial', 'verified') AND NOT FOUND THEN
    RAISE EXCEPTION 'manufacturer correction ticket was not consumed' USING ERRCODE = '55000';
  END IF;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.product_tire_spec_events_freeze()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  RAISE EXCEPTION 'specification audit history is append-only' USING ERRCODE = '42501';
END;
$function$;

CREATE FUNCTION public.catalog_refuse_truncate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  RAISE EXCEPTION 'catalog truncate is not permitted' USING ERRCODE = '42501';
END;
$function$;

CREATE FUNCTION public.catalog_identity_conflicts()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'manufacturer_names', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'normalized_name', grouped.normalized_name,
        'brand_ids', grouped.brand_ids,
        'brand_names', grouped.brand_names
      ))
      FROM (
        SELECT public.catalog_normalize_name(brand.name) AS normalized_name,
               jsonb_agg(brand.id ORDER BY brand.name) AS brand_ids,
               jsonb_agg(brand.name ORDER BY brand.name) AS brand_names
        FROM public.brands AS brand
        GROUP BY public.catalog_normalize_name(brand.name)
        HAVING count(*) > 1
      ) AS grouped
    ), '[]'::jsonb),
    'manufacturer_alias_collisions', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'normalized_name', alias.normalized_alias,
        'alias_brand_id', alias.brand_id,
        'other_brand_id', brand.id
      ))
      FROM public.brand_aliases AS alias
      JOIN public.brands AS brand
        ON public.catalog_normalize_name(brand.name) = alias.normalized_alias
       AND brand.id IS DISTINCT FROM alias.brand_id
    ), '[]'::jsonb),
    'model_alias_collisions', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'brand_id', alias.brand_id,
        'normalized_name', alias.normalized_alias,
        'alias_model_id', alias.tire_model_id,
        'other_model_id', model.id
      ))
      FROM public.tire_model_aliases AS alias
      JOIN public.tire_models AS model
        ON model.brand_id = alias.brand_id
       AND model.normalized_name = alias.normalized_alias
       AND model.id IS DISTINCT FROM alias.tire_model_id
    ), '[]'::jsonb)
  );
$function$;

CREATE FUNCTION public.confirm_product_tire_specification(
  p_business_id uuid,
  p_product_id uuid,
  p_tire_model_id uuid,
  p_width_mm integer,
  p_aspect_ratio integer,
  p_rim_inch numeric,
  p_construction text,
  p_load_index integer,
  p_speed_rating text,
  p_extra_load boolean,
  p_run_flat boolean,
  p_acoustic_foam boolean,
  p_oem_homologation text,
  p_verification_state text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'verification requires an acting user' USING ERRCODE = '42501';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  PERFORM 1
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product does not exist' USING ERRCODE = '23503';
  END IF;
  INSERT INTO public.s42b2_catalog_tickets (product_id, actor_id, purpose)
  VALUES (p_product_id, auth.uid(), 'reverify');
  UPDATE public.product_tire_specs
  SET tire_model_id = p_tire_model_id,
      width_mm = p_width_mm,
      aspect_ratio = p_aspect_ratio,
      rim_inch = p_rim_inch,
      construction = p_construction,
      load_index = p_load_index,
      speed_rating = p_speed_rating,
      extra_load = p_extra_load,
      run_flat = p_run_flat,
      acoustic_foam = p_acoustic_foam,
      oem_homologation = p_oem_homologation,
      verification_state = p_verification_state,
      verification_provenance = CASE
        WHEN p_verification_state = 'unverified' THEN NULL
        ELSE 'authorized_user'
      END
  WHERE product_id = p_product_id
    AND business_id = p_business_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.s42b2_catalog_tickets
    WHERE product_id = p_product_id
      AND purpose = 'reverify'
  ) THEN
    RAISE EXCEPTION 'confirmation ticket was not consumed' USING ERRCODE = '55000';
  END IF;
END;
$function$;

CREATE FUNCTION public.catalog_set_product_manufacturer(
  p_business_id uuid,
  p_product_id uuid,
  p_brand_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_current_brand_id uuid;
BEGIN
  IF public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF p_brand_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.brands WHERE id = p_brand_id) THEN
    RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  SELECT brand_id INTO v_current_brand_id
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product does not exist' USING ERRCODE = '23503';
  END IF;
  IF v_current_brand_id IS NOT DISTINCT FROM p_brand_id THEN
    RETURN;
  END IF;
  INSERT INTO public.s42b2_catalog_tickets (
    product_id, actor_id, purpose, previous_brand_id, next_brand_id
  )
  VALUES (
    p_product_id, auth.uid(), 'invalidate_manufacturer', v_current_brand_id, p_brand_id
  );
  UPDATE public.products
  SET brand_id = p_brand_id
  WHERE id = p_product_id
    AND business_id = p_business_id;
  IF EXISTS (
    SELECT 1
    FROM public.s42b2_catalog_tickets
    WHERE product_id = p_product_id
  ) THEN
    RAISE EXCEPTION 'manufacturer correction ticket was not consumed' USING ERRCODE = '55000';
  END IF;
END;
$function$;

CREATE FUNCTION public.confirm_product_tire_performance(
  p_business_id uuid,
  p_product_id uuid,
  p_wet_grip_class text,
  p_fuel_efficiency_class text,
  p_external_noise_db integer,
  p_external_noise_class text,
  p_eu_label_applicability text,
  p_eu_label_evidence text,
  p_utqg_traction text,
  p_utqg_temperature text,
  p_utqg_treadwear integer,
  p_utqg_applicability text,
  p_utqg_sidewall_evidence text,
  p_performance_verification_state text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'verification requires an acting user' USING ERRCODE = '42501';
  END IF;
  IF p_performance_verification_state IS NULL
     OR p_performance_verification_state NOT IN ('unverified', 'partial', 'verified') THEN
    RAISE EXCEPTION 'unsupported performance verification state' USING ERRCODE = '23514';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  PERFORM 1
  FROM public.products
  WHERE id = p_product_id AND business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product does not exist' USING ERRCODE = '23503';
  END IF;
  INSERT INTO public.s42b2_catalog_tickets (product_id, actor_id, purpose)
  VALUES (p_product_id, auth.uid(), 'reverify_performance');
  UPDATE public.product_tire_specs
  SET wet_grip_class = p_wet_grip_class,
      fuel_efficiency_class = p_fuel_efficiency_class,
      external_noise_db = p_external_noise_db,
      external_noise_class = p_external_noise_class,
      eu_label_applicability = p_eu_label_applicability,
      eu_label_evidence = p_eu_label_evidence,
      utqg_traction = p_utqg_traction,
      utqg_temperature = p_utqg_temperature,
      utqg_treadwear = p_utqg_treadwear,
      utqg_applicability = p_utqg_applicability,
      utqg_sidewall_evidence = p_utqg_sidewall_evidence,
      performance_verification_state = p_performance_verification_state,
      performance_verification_provenance = CASE
        WHEN p_performance_verification_state = 'unverified' THEN NULL
        ELSE 'authorized_user'
      END
  WHERE product_id = p_product_id
    AND business_id = p_business_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.s42b2_catalog_tickets
    WHERE product_id = p_product_id
      AND purpose = 'reverify_performance'
  ) THEN
    RAISE EXCEPTION 'performance confirmation ticket was not consumed' USING ERRCODE = '55000';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.brands_s42b2_name_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.tire_models_s42b2_name_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.tire_models_s42b2_brand_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.products_s42b2_brand_guard() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.product_tire_spec_events_freeze() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.catalog_refuse_truncate() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.catalog_identity_conflicts() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.confirm_product_tire_specification(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.catalog_set_product_manufacturer(uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.confirm_product_tire_performance(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.catalog_identity_conflicts() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_specification(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.catalog_set_product_manufacturer(uuid, uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_performance(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text) TO authenticated, service_role;

CREATE TRIGGER brand_aliases_before_write
  BEFORE INSERT OR UPDATE ON public.brand_aliases
  FOR EACH ROW EXECUTE FUNCTION public.brand_alias_before_write();

CREATE TRIGGER tire_model_aliases_before_write
  BEFORE INSERT OR UPDATE ON public.tire_model_aliases
  FOR EACH ROW EXECUTE FUNCTION public.tire_model_alias_before_write();

DROP TRIGGER IF EXISTS product_tire_specs_guard ON public.product_tire_specs;
DROP TRIGGER IF EXISTS product_tire_specs_guard_product_business ON public.products;
DROP TRIGGER IF EXISTS product_tire_specs_invalidate_on_brand_change ON public.products;

CREATE TRIGGER product_tire_specs_before_write
  BEFORE INSERT OR UPDATE OR DELETE ON public.product_tire_specs
  FOR EACH ROW EXECUTE FUNCTION public.product_tire_specs_before_write();

CREATE TRIGGER product_tire_specs_audit
  AFTER INSERT OR UPDATE OR DELETE ON public.product_tire_specs
  FOR EACH ROW EXECUTE FUNCTION public.product_tire_spec_audit();

CREATE TRIGGER brands_s42b2_name_guard
  BEFORE INSERT OR UPDATE OF name ON public.brands
  FOR EACH ROW EXECUTE FUNCTION public.brands_s42b2_name_guard();

CREATE TRIGGER products_s42b2_brand_guard
  BEFORE UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.products_s42b2_brand_guard();

CREATE TRIGGER tire_models_s42b2_name_guard
  BEFORE INSERT OR UPDATE OF model_name ON public.tire_models
  FOR EACH ROW EXECUTE FUNCTION public.tire_models_s42b2_name_guard();

CREATE TRIGGER tire_models_s42b2_brand_guard
  BEFORE UPDATE OF brand_id ON public.tire_models
  FOR EACH ROW EXECUTE FUNCTION public.tire_models_s42b2_brand_guard();

CREATE TRIGGER product_tire_spec_events_no_update
  BEFORE UPDATE OR DELETE ON public.product_tire_spec_events
  FOR EACH ROW EXECUTE FUNCTION public.product_tire_spec_events_freeze();

CREATE TRIGGER product_tire_spec_events_no_truncate
  BEFORE TRUNCATE ON public.product_tire_spec_events
  FOR EACH STATEMENT EXECUTE FUNCTION public.product_tire_spec_events_freeze();

CREATE TRIGGER brand_aliases_no_truncate
  BEFORE TRUNCATE ON public.brand_aliases
  FOR EACH STATEMENT EXECUTE FUNCTION public.catalog_refuse_truncate();

CREATE TRIGGER tire_models_no_truncate
  BEFORE TRUNCATE ON public.tire_models
  FOR EACH STATEMENT EXECUTE FUNCTION public.catalog_refuse_truncate();

CREATE TRIGGER tire_model_aliases_no_truncate
  BEFORE TRUNCATE ON public.tire_model_aliases
  FOR EACH STATEMENT EXECUTE FUNCTION public.catalog_refuse_truncate();

CREATE TRIGGER product_tire_specs_no_truncate
  BEFORE TRUNCATE ON public.product_tire_specs
  FOR EACH STATEMENT EXECUTE FUNCTION public.catalog_refuse_truncate();

CREATE TRIGGER s42b2_catalog_tickets_no_truncate
  BEFORE TRUNCATE ON public.s42b2_catalog_tickets
  FOR EACH STATEMENT EXECUTE FUNCTION public.catalog_refuse_truncate();

ALTER TABLE public.brand_aliases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tire_models ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tire_model_aliases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_tire_specs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_tire_spec_events ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.brand_aliases FORCE ROW LEVEL SECURITY;
ALTER TABLE public.tire_models FORCE ROW LEVEL SECURITY;
ALTER TABLE public.tire_model_aliases FORCE ROW LEVEL SECURITY;
ALTER TABLE public.product_tire_specs FORCE ROW LEVEL SECURITY;
ALTER TABLE public.product_tire_spec_events FORCE ROW LEVEL SECURITY;

CREATE POLICY brand_aliases_select_authenticated
  ON public.brand_aliases FOR SELECT TO authenticated
  USING (true);

CREATE POLICY tire_models_select_authenticated
  ON public.tire_models FOR SELECT TO authenticated
  USING (true);

CREATE POLICY tire_model_aliases_select_authenticated
  ON public.tire_model_aliases FOR SELECT TO authenticated
  USING (true);

CREATE POLICY product_tire_spec_events_select_member
  ON public.product_tire_spec_events FOR SELECT TO authenticated
  USING (public.is_business_member(business_id));

REVOKE ALL ON TABLE
  public.brand_aliases,
  public.tire_models,
  public.tire_model_aliases,
  public.product_tire_spec_events,
  public.s42b2_catalog_tickets
  FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT ON public.brand_aliases TO authenticated, service_role;
GRANT SELECT ON public.tire_models TO authenticated, service_role;
GRANT SELECT ON public.tire_model_aliases TO authenticated, service_role;
GRANT SELECT ON public.product_tire_specs TO service_role;
GRANT INSERT (
  tire_model_id, construction, extra_load, run_flat, acoustic_foam, oem_homologation,
  wet_grip_class, fuel_efficiency_class, external_noise_db, external_noise_class,
  utqg_traction, utqg_temperature, utqg_treadwear,
  eu_label_applicability, utqg_applicability, eu_label_evidence, utqg_sidewall_evidence,
  verification_state, performance_verification_state
) ON TABLE public.product_tire_specs TO authenticated;
GRANT UPDATE (
  tire_model_id, construction, extra_load, run_flat, acoustic_foam, oem_homologation,
  wet_grip_class, fuel_efficiency_class, external_noise_db, external_noise_class,
  utqg_traction, utqg_temperature, utqg_treadwear,
  eu_label_applicability, utqg_applicability, eu_label_evidence, utqg_sidewall_evidence,
  verification_state, performance_verification_state
) ON TABLE public.product_tire_specs TO authenticated;
GRANT SELECT ON public.product_tire_spec_events TO authenticated, service_role;

CREATE VIEW public.catalog_products_missing_performance
WITH (security_invoker = true) AS
SELECT product.business_id, product.id AS product_id
FROM public.products AS product
JOIN public.product_tire_specs AS spec ON spec.product_id = product.id
WHERE NOT (
  (
    spec.eu_label_applicability = 'not_applicable'
    OR (
      spec.eu_label_applicability = 'applicable'
      AND spec.wet_grip_class IS NOT NULL
      AND spec.fuel_efficiency_class IS NOT NULL
      AND spec.external_noise_db IS NOT NULL
      AND spec.external_noise_class IS NOT NULL
      AND spec.eu_label_evidence = 'label'
    )
  )
  AND (
    spec.utqg_applicability = 'not_applicable'
    OR (
      spec.utqg_applicability = 'applicable'
      AND spec.utqg_traction IS NOT NULL
      AND spec.utqg_temperature IS NOT NULL
      AND spec.utqg_treadwear IS NOT NULL
      AND spec.utqg_sidewall_evidence = 'sidewall'
    )
  )
);

COMMENT ON VIEW public.catalog_products_missing_performance IS
  'Tire specifications whose applicable performance ratings are still unknown. Products without a tire specification are not included. A not-applicable rating is not missing and is not a stored rating.';

REVOKE ALL ON TABLE public.catalog_products_missing_performance FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.catalog_products_missing_performance TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.verify_product_tire_spec(
  p_product_id uuid,
  p_expected_brand_id uuid,
  p_expected_model_name text,
  p_expected_width_mm integer,
  p_expected_aspect_ratio integer,
  p_expected_rim_inch numeric,
  p_expected_load_index integer,
  p_expected_load_index_secondary integer,
  p_expected_speed_rating text,
  p_expected_extra_marks text[],
  p_expected_manufacturer_marking text,
  p_expected_updated_at timestamptz
)
RETURNS timestamptz
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_business uuid;
  v_locked_business uuid;
  v_brand uuid;
  v_verified timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'verification requires an authenticated user' USING ERRCODE = '42501';
  END IF;
  SELECT business_id INTO v_business
  FROM public.products
  WHERE id = p_product_id;
  IF v_business IS NULL
     OR public.import_upgrade_is_member(v_business) IS DISTINCT FROM true
     OR public.can_business_write(v_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  SELECT business_id, brand_id INTO v_locked_business, v_brand
  FROM public.products
  WHERE id = p_product_id AND business_id = v_business
  FOR UPDATE;
  IF v_locked_business IS DISTINCT FROM v_business
     OR public.import_upgrade_is_member(v_locked_business) IS DISTINCT FROM true
     OR public.can_business_write(v_locked_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_locked_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;
  PERFORM 1
  FROM public.product_tire_specs
  WHERE product_id = p_product_id AND business_id = v_locked_business
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'specification does not exist and was not verified' USING ERRCODE = '23514';
  END IF;
  IF v_brand IS DISTINCT FROM p_expected_brand_id
     OR EXISTS (
       SELECT 1 FROM public.product_tire_specs AS spec
       WHERE spec.product_id = p_product_id
         AND (
           spec.model_name IS DISTINCT FROM p_expected_model_name
           OR spec.width_mm IS DISTINCT FROM p_expected_width_mm
           OR spec.aspect_ratio IS DISTINCT FROM p_expected_aspect_ratio
           OR spec.rim_inch IS DISTINCT FROM p_expected_rim_inch
           OR spec.load_index IS DISTINCT FROM p_expected_load_index
           OR spec.load_index_secondary IS DISTINCT FROM p_expected_load_index_secondary
           OR spec.speed_rating IS DISTINCT FROM p_expected_speed_rating
           OR spec.extra_marks IS DISTINCT FROM p_expected_extra_marks
           OR spec.manufacturer_marking IS DISTINCT FROM p_expected_manufacturer_marking
           OR spec.updated_at IS DISTINCT FROM p_expected_updated_at
           OR spec.width_mm IS NULL
           OR spec.aspect_ratio IS NULL
           OR spec.rim_inch IS NULL
         )
     ) THEN
    RAISE EXCEPTION 'specification or brand changed before verification' USING ERRCODE = '40001';
  END IF;
  INSERT INTO public.s42b2_catalog_tickets (product_id, actor_id, purpose)
  VALUES (p_product_id, auth.uid(), 'reverify');
  UPDATE public.product_tire_specs
  SET verification_state = 'verified'
  WHERE product_id = p_product_id
    AND business_id = v_locked_business
    AND model_name IS NOT DISTINCT FROM p_expected_model_name
    AND width_mm IS NOT DISTINCT FROM p_expected_width_mm
    AND aspect_ratio IS NOT DISTINCT FROM p_expected_aspect_ratio
    AND rim_inch IS NOT DISTINCT FROM p_expected_rim_inch
    AND load_index IS NOT DISTINCT FROM p_expected_load_index
    AND load_index_secondary IS NOT DISTINCT FROM p_expected_load_index_secondary
    AND speed_rating IS NOT DISTINCT FROM p_expected_speed_rating
    AND extra_marks IS NOT DISTINCT FROM p_expected_extra_marks
    AND manufacturer_marking IS NOT DISTINCT FROM p_expected_manufacturer_marking
    AND updated_at IS NOT DISTINCT FROM p_expected_updated_at
  RETURNING verified_at INTO v_verified;
  IF v_verified IS NULL OR EXISTS (
    SELECT 1 FROM public.s42b2_catalog_tickets WHERE product_id = p_product_id
  ) THEN
    RAISE EXCEPTION 'specification or brand changed before verification' USING ERRCODE = '40001';
  END IF;
  RETURN v_verified;
END;
$function$;

DO $fingerprint$
DECLARE
  v_signature text;
  v_expected text;
  v_raw text;
  v_normalized text;
BEGIN
  FOR v_signature, v_expected IN
    SELECT signature, normalized_md5
    FROM (
      VALUES
        ('public.brand_alias_before_write()', '459f18a8bb9b89235853dad8bf3cca33'),
        ('public.brands_s42b2_name_guard()', 'a63f49662fd1f616c5947a94ff568a6c'),
        ('public.catalog_actor_can_write(uuid)', '3a45f601fc7fab169e771924a9254e3c'),
        ('public.catalog_format_load_speed(integer,text)', '4d0cdc2db02e8b974f378014c55542f2'),
        ('public.catalog_format_manufacturer_model(text,text)', '8ba6c9a230e3419939a715bb7b904767'),
        ('public.catalog_identity_conflicts()', '4670d8d0af64e8a26b8486730ca11058'),
        ('public.catalog_lock_product(uuid)', '40d6f6e5d5b22dd06008af06482e9c7a'),
        ('public.catalog_name_lock(text,text)', '28c0a9485bbf2aa29b09ee22a9d88f8e'),
        ('public.catalog_normalize_name(text)', '29b2071d91ac5f4387db923019474f36'),
        ('public.catalog_refuse_truncate()', '4c52a86bff48a515f6bef64e75989733'),
        ('public.catalog_set_product_manufacturer(uuid,uuid,uuid)', '5f31cbccc674e9ebdf7c4e34f450717e'),
        ('public.catalog_shared_can_write()', '0b5aa6ccb9dd3be7645bb48a8723e89b'),
        ('public.confirm_product_tire_performance(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text)', '1997f8e0c5f7701d065b7ad4cb33f575'),
        ('public.confirm_product_tire_specification(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text)', 'c92bb3ac664df893034aff30be05ea4d'),
        ('public.product_tire_spec_audit()', 'f1b3d11bb9fd9767722d2eb908ffd172'),
        ('public.product_tire_spec_events_freeze()', '2d8fbd93ffd13635ff2155851daf0a7d'),
        ('public.product_tire_specs_before_write()', 'a55457d64fd070d3a9a632409d4dc538'),
        ('public.products_s42b2_brand_guard()', 'e3f80b55c7b411aac6ab858ca0f78015'),
        ('public.register_brand_alias(uuid,uuid,text)', 'a51cf81e5496a5948c3aa12a03efe401'),
        ('public.register_tire_model(uuid,uuid,text)', 'dbbc2eea403ac16192746658feabe2b6'),
        ('public.register_tire_model_alias(uuid,uuid,text)', '5748cd343cc0881ce8ab88ca0aa81132'),
        ('public.resolve_manufacturer(text)', '0be7988cf4d33839e6e87f967c6b2484'),
        ('public.tire_model_alias_before_write()', '5f1206f8a5b71a875ff941322ca42c47'),
        ('public.tire_models_s42b2_brand_guard()', '649296c15fa3d9ca431db9240416abfa'),
        ('public.tire_models_s42b2_name_guard()', '9eb8a19caf05612cb4d7c772efce370a')
    ) AS expected(signature, normalized_md5)
  LOOP
    v_raw := md5(pg_get_functiondef(v_signature::regprocedure));
    v_normalized := md5(replace(pg_get_functiondef(v_signature::regprocedure), E'\r\n', E'\n'));
    IF v_normalized IS DISTINCT FROM v_expected THEN
      RAISE EXCEPTION 'catalog fingerprint mismatch for % raw=% normalized=% expected=%',
        v_signature, v_raw, v_normalized, v_expected;
    END IF;
  END LOOP;
END;
$fingerprint$;

COMMIT;
