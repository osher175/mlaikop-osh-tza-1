-- S4.2B.2 canonical tire catalog — safe rollback.
-- Locks catalog tables before the emptiness check, then refuses while any
-- catalog row, audit event, or confirmation ticket exists. Drops only objects this release created.
-- Does not delete products, brands, sales, purchases, inventory, or report functions.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $lock$
BEGIN
  IF to_regclass('public.products') IS NOT NULL THEN
    LOCK TABLE public.products IN SHARE ROW EXCLUSIVE MODE;
  END IF;
  IF to_regclass('public.brands') IS NOT NULL THEN
    LOCK TABLE public.brands IN SHARE ROW EXCLUSIVE MODE;
  END IF;
  IF to_regclass('public.brand_aliases') IS NOT NULL THEN
    LOCK TABLE public.brand_aliases IN SHARE ROW EXCLUSIVE MODE;
  END IF;
  IF to_regclass('public.tire_models') IS NOT NULL THEN
    LOCK TABLE public.tire_models IN SHARE ROW EXCLUSIVE MODE;
  END IF;
  IF to_regclass('public.tire_model_aliases') IS NOT NULL THEN
    LOCK TABLE public.tire_model_aliases IN SHARE ROW EXCLUSIVE MODE;
  END IF;
  IF to_regclass('public.product_tire_specs') IS NOT NULL THEN
    LOCK TABLE public.product_tire_specs IN SHARE ROW EXCLUSIVE MODE;
  END IF;
  IF to_regclass('public.product_tire_spec_events') IS NOT NULL THEN
    LOCK TABLE public.product_tire_spec_events IN SHARE ROW EXCLUSIVE MODE;
  END IF;
  IF to_regclass('public.s42b2_catalog_tickets') IS NOT NULL THEN
    LOCK TABLE public.s42b2_catalog_tickets IN SHARE ROW EXCLUSIVE MODE;
  END IF;
END;
$lock$;

DO $guard$
BEGIN
  IF to_regclass('public.product_tire_specs') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.product_tire_specs) THEN
    RAISE EXCEPTION 'rollback refused: product tire specifications exist';
  END IF;
  IF to_regclass('public.product_tire_spec_events') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.product_tire_spec_events) THEN
    RAISE EXCEPTION 'rollback refused: tire specification audit events exist';
  END IF;
  IF to_regclass('public.tire_model_aliases') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.tire_model_aliases) THEN
    RAISE EXCEPTION 'rollback refused: tire model aliases exist';
  END IF;
  IF to_regclass('public.tire_models') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.tire_models) THEN
    RAISE EXCEPTION 'rollback refused: tire models exist';
  END IF;
  IF to_regclass('public.brand_aliases') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.brand_aliases) THEN
    RAISE EXCEPTION 'rollback refused: manufacturer aliases exist';
  END IF;
  IF to_regclass('public.s42b2_catalog_tickets') IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.s42b2_catalog_tickets) THEN
    RAISE EXCEPTION 'rollback refused: confirmation tickets exist';
  END IF;
END;
$guard$;

DROP VIEW IF EXISTS public.catalog_products_missing_performance;

DROP TRIGGER IF EXISTS products_s42b2_brand_guard ON public.products;
DROP TRIGGER IF EXISTS brands_s42b2_name_guard ON public.brands;
DROP TRIGGER IF EXISTS product_tire_specs_before_write ON public.product_tire_specs;
DROP TRIGGER IF EXISTS product_tire_specs_audit ON public.product_tire_specs;
DROP TRIGGER IF EXISTS product_tire_specs_no_truncate ON public.product_tire_specs;

ALTER TABLE public.product_tire_specs DROP COLUMN IF EXISTS tire_model_id;

DROP TABLE IF EXISTS public.s42b2_catalog_tickets;
DROP TABLE IF EXISTS public.product_tire_spec_events;
DROP TABLE IF EXISTS public.tire_model_aliases;
DROP TABLE IF EXISTS public.tire_models;
DROP TABLE IF EXISTS public.brand_aliases;

ALTER TABLE public.product_tire_specs
  DROP CONSTRAINT IF EXISTS product_tire_specs_width_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_aspect_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_rim_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_construction_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_load_index_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_speed_rating_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_oem_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_wet_grip_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_fuel_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_noise_db_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_noise_class_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_utqg_traction_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_utqg_temperature_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_utqg_treadwear_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_eu_applicability_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_utqg_applicability_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_performance_verification_check,
  DROP CONSTRAINT IF EXISTS product_tire_specs_verification_check;

DROP INDEX IF EXISTS public.product_tire_specs_business_idx;
DROP INDEX IF EXISTS public.product_tire_specs_size_idx;
DROP INDEX IF EXISTS public.product_tire_specs_load_index_idx;
DROP INDEX IF EXISTS public.product_tire_specs_speed_rating_idx;
DROP INDEX IF EXISTS public.product_tire_specs_model_idx;

ALTER TABLE public.product_tire_specs
  DROP COLUMN IF EXISTS tire_model_id,
  DROP COLUMN IF EXISTS construction,
  DROP COLUMN IF EXISTS extra_load,
  DROP COLUMN IF EXISTS run_flat,
  DROP COLUMN IF EXISTS acoustic_foam,
  DROP COLUMN IF EXISTS oem_homologation,
  DROP COLUMN IF EXISTS wet_grip_class,
  DROP COLUMN IF EXISTS fuel_efficiency_class,
  DROP COLUMN IF EXISTS external_noise_db,
  DROP COLUMN IF EXISTS external_noise_class,
  DROP COLUMN IF EXISTS utqg_traction,
  DROP COLUMN IF EXISTS utqg_temperature,
  DROP COLUMN IF EXISTS utqg_treadwear,
  DROP COLUMN IF EXISTS eu_label_applicability,
  DROP COLUMN IF EXISTS utqg_applicability,
  DROP COLUMN IF EXISTS eu_label_evidence,
  DROP COLUMN IF EXISTS utqg_sidewall_evidence,
  DROP COLUMN IF EXISTS performance_verification_state,
  DROP COLUMN IF EXISTS performance_verification_provenance,
  DROP COLUMN IF EXISTS performance_verified_by,
  DROP COLUMN IF EXISTS performance_verified_at,
  DROP COLUMN IF EXISTS verification_state,
  DROP COLUMN IF EXISTS verification_provenance;

REVOKE SELECT ON TABLE public.product_tire_specs FROM service_role;

DROP FUNCTION IF EXISTS public.confirm_product_tire_performance(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text);
DROP FUNCTION IF EXISTS public.catalog_set_product_manufacturer(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public.confirm_product_tire_specification(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text);
DROP FUNCTION IF EXISTS public.catalog_identity_conflicts();
DROP FUNCTION IF EXISTS public.catalog_refuse_truncate();
DROP FUNCTION IF EXISTS public.product_tire_spec_events_freeze();
DROP FUNCTION IF EXISTS public.products_s42b2_brand_guard();
DROP FUNCTION IF EXISTS public.tire_models_s42b2_brand_guard();
DROP FUNCTION IF EXISTS public.tire_models_s42b2_name_guard();
DROP FUNCTION IF EXISTS public.brands_s42b2_name_guard();
DROP FUNCTION IF EXISTS public.register_tire_model_alias(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.register_tire_model(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.register_brand_alias(uuid, uuid, text);
DROP FUNCTION IF EXISTS public.resolve_manufacturer(text);
DROP FUNCTION IF EXISTS public.product_tire_spec_audit();
DROP FUNCTION IF EXISTS public.product_tire_specs_before_write();
DROP FUNCTION IF EXISTS public.tire_model_alias_before_write();
DROP FUNCTION IF EXISTS public.brand_alias_before_write();
DROP FUNCTION IF EXISTS public.catalog_name_lock(text, text);
DROP FUNCTION IF EXISTS public.catalog_lock_product(uuid);
DROP FUNCTION IF EXISTS public.catalog_shared_can_write();
DROP FUNCTION IF EXISTS public.catalog_actor_can_write(uuid);
DROP FUNCTION IF EXISTS public.catalog_format_load_speed(integer, text);
DROP FUNCTION IF EXISTS public.catalog_format_manufacturer_model(text, text);
DROP FUNCTION IF EXISTS public.catalog_normalize_name(text);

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
SET search_path = public
AS $fn$
DECLARE
  v_business uuid;
  v_locked_business uuid;
  v_brand uuid;
  v_spec public.product_tire_specs%ROWTYPE;
  v_verified timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'verification requires an authenticated user' USING ERRCODE = '42501';
  END IF;

  -- No row lock until this product's business passes membership, billing, and verification.
  -- The owner is exempt from forced row security, so these predicates are mandatory.
  SELECT business_id
    INTO v_business
  FROM public.products
  WHERE id = p_product_id;

  IF v_business IS NULL
     OR public.import_upgrade_is_member(v_business) IS DISTINCT FROM true
     OR public.can_business_write(v_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  -- Same product, then its specification. A business change after the unlocked read does not
  -- lock the new business: the locked read requires the business that was authorized.
  SELECT business_id, brand_id
    INTO v_locked_business, v_brand
  FROM public.products
  WHERE id = p_product_id
    AND business_id = v_business
  FOR UPDATE;

  IF v_locked_business IS DISTINCT FROM v_business
     OR public.import_upgrade_is_member(v_locked_business) IS DISTINCT FROM true
     OR public.can_business_write(v_locked_business) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(v_locked_business) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'access denied' USING ERRCODE = '42501';
  END IF;

  SELECT *
    INTO v_spec
  FROM public.product_tire_specs
  WHERE product_id = p_product_id
    AND business_id = v_locked_business
  FOR UPDATE;

  IF v_spec.product_id IS NULL THEN
    RAISE EXCEPTION 'specification does not exist and was not verified'
      USING ERRCODE = '23514';
  END IF;

  IF v_brand IS DISTINCT FROM p_expected_brand_id
     OR v_spec.model_name IS DISTINCT FROM p_expected_model_name
     OR v_spec.width_mm IS DISTINCT FROM p_expected_width_mm
     OR v_spec.aspect_ratio IS DISTINCT FROM p_expected_aspect_ratio
     OR v_spec.rim_inch IS DISTINCT FROM p_expected_rim_inch
     OR v_spec.load_index IS DISTINCT FROM p_expected_load_index
     OR v_spec.load_index_secondary IS DISTINCT FROM p_expected_load_index_secondary
     OR v_spec.speed_rating IS DISTINCT FROM p_expected_speed_rating
     OR v_spec.extra_marks IS DISTINCT FROM p_expected_extra_marks
     OR v_spec.manufacturer_marking IS DISTINCT FROM p_expected_manufacturer_marking
     OR v_spec.updated_at IS DISTINCT FROM p_expected_updated_at THEN
    RAISE EXCEPTION 'specification or brand changed before verification'
      USING ERRCODE = '40001';
  END IF;

  IF v_spec.width_mm IS NULL OR v_spec.aspect_ratio IS NULL OR v_spec.rim_inch IS NULL THEN
    RAISE EXCEPTION 'specification is missing dimensions and was not verified'
      USING ERRCODE = '23514';
  END IF;

  UPDATE public.product_tire_specs
  SET verified_at = now(),
      verified_by = auth.uid()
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
    AND width_mm IS NOT NULL
    AND aspect_ratio IS NOT NULL
    AND rim_inch IS NOT NULL
  RETURNING verified_at INTO v_verified;

  IF v_verified IS NULL THEN
    RAISE EXCEPTION 'specification or brand changed before verification'
      USING ERRCODE = '40001';
  END IF;
  RETURN v_verified;
END;
$fn$;


CREATE TRIGGER product_tire_specs_guard
  BEFORE INSERT OR UPDATE ON public.product_tire_specs
  FOR EACH ROW EXECUTE FUNCTION public.product_tire_specs_guard();
CREATE TRIGGER product_tire_specs_guard_product_business
  BEFORE UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.product_tire_specs_on_product_change();
CREATE TRIGGER product_tire_specs_invalidate_on_brand_change
  AFTER UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.product_tire_specs_on_product_change();

DO $identity$
DECLARE
  v_constraint oid;
  v_index oid;
  v_comment text;
BEGIN
  SELECT constraint_row.oid,
         constraint_row.conindid,
         pg_catalog.obj_description(constraint_row.oid, 'pg_constraint')
    INTO v_constraint, v_index, v_comment
  FROM pg_constraint AS constraint_row
  WHERE constraint_row.conname = 'products_s42b2_business_id_id_key'
    AND constraint_row.conrelid = 'public.products'::regclass;

  IF v_constraint IS NULL OR v_comment IS DISTINCT FROM 's42b2-owned-product-identity-key' THEN
    RETURN;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_constraint AS foreign_key
    WHERE foreign_key.contype = 'f'
      AND foreign_key.conindid = v_index
  ) THEN
    RAISE EXCEPTION 'rollback refused: product identity key is still referenced';
  END IF;

  ALTER TABLE public.products
    DROP CONSTRAINT products_s42b2_business_id_id_key;
END;
$identity$;

COMMIT;
