-- UNAPPLIED. Do not execute unless a reviewed forward fix cannot be used.
--
-- WARNING: this script restores the original business-conflict SQLSTATE 40001.
-- On PostgREST builds before 16.0, that SQLSTATE is retried without a limit.
-- Restoring it reintroduces the production retry incident.
-- Prefer a forward fix after deployment. Do not treat this file as routine rollback.
--
-- It restores only these four function bodies and their authenticated execute grants.
-- It does not restart services and it does not terminate backends.

BEGIN;

CREATE OR REPLACE FUNCTION public.confirm_product_tire_specification_at(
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
  p_verification_state text,
  p_expected_updated_at timestamptz
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_updated_at timestamptz;
BEGIN
  IF auth.uid() IS NULL
     OR public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true
     OR public.can_verify_product_tire_spec(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF p_expected_updated_at IS NULL THEN
    RAISE EXCEPTION 'confirmation requires the loaded specification timestamp' USING ERRCODE = '22023';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  SELECT spec.updated_at
    INTO v_updated_at
  FROM public.product_tire_specs AS spec
  WHERE spec.product_id = p_product_id
    AND spec.business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
  END IF;
  IF v_updated_at IS DISTINCT FROM p_expected_updated_at THEN
    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = '40001';
  END IF;
  PERFORM public.confirm_product_tire_specification(
    p_business_id, p_product_id, p_tire_model_id, p_width_mm, p_aspect_ratio, p_rim_inch,
    p_construction, p_load_index, p_speed_rating, p_extra_load, p_run_flat, p_acoustic_foam,
    p_oem_homologation, p_verification_state
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.confirm_product_tire_performance_at(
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
  p_performance_verification_state text,
  p_expected_updated_at timestamptz
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_updated_at timestamptz;
BEGIN
  IF auth.uid() IS NULL
     OR public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  IF p_expected_updated_at IS NULL THEN
    RAISE EXCEPTION 'confirmation requires the loaded specification timestamp' USING ERRCODE = '22023';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  SELECT spec.updated_at
    INTO v_updated_at
  FROM public.product_tire_specs AS spec
  WHERE spec.product_id = p_product_id
    AND spec.business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
  END IF;
  IF v_updated_at IS DISTINCT FROM p_expected_updated_at THEN
    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = '40001';
  END IF;
  PERFORM public.confirm_product_tire_performance(
    p_business_id, p_product_id, p_wet_grip_class, p_fuel_efficiency_class, p_external_noise_db,
    p_external_noise_class, p_eu_label_applicability, p_eu_label_evidence, p_utqg_traction,
    p_utqg_temperature, p_utqg_treadwear, p_utqg_applicability, p_utqg_sidewall_evidence,
    p_performance_verification_state
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.catalog_set_product_manufacturer_at(
  p_business_id uuid,
  p_product_id uuid,
  p_brand_id uuid,
  p_expected_brand_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_brand_id uuid;
BEGIN
  IF auth.uid() IS NULL
     OR public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;
  PERFORM public.catalog_lock_product(p_product_id);
  SELECT product.brand_id
    INTO v_brand_id
  FROM public.products AS product
  WHERE product.id = p_product_id
    AND product.business_id = p_business_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'product does not exist' USING ERRCODE = '23503';
  END IF;
  IF v_brand_id IS DISTINCT FROM p_expected_brand_id THEN
    RAISE EXCEPTION 'manufacturer changed before correction' USING ERRCODE = '40001';
  END IF;
  PERFORM public.catalog_set_product_manufacturer(p_business_id, p_product_id, p_brand_id);
END;
$function$;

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

REVOKE ALL ON FUNCTION public.confirm_product_tire_specification_at(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text, timestamptz) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.confirm_product_tire_performance_at(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text, timestamptz) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.catalog_set_product_manufacturer_at(uuid, uuid, uuid, uuid) FROM PUBLIC, anon, service_role;
REVOKE ALL ON FUNCTION public.verify_product_tire_spec(uuid, uuid, text, integer, integer, numeric, integer, integer, text, text[], text, timestamptz) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_specification_at(uuid, uuid, uuid, integer, integer, numeric, text, integer, text, boolean, boolean, boolean, text, text, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_product_tire_performance_at(uuid, uuid, text, text, integer, text, text, text, text, text, integer, text, text, text, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.catalog_set_product_manufacturer_at(uuid, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.verify_product_tire_spec(uuid, uuid, text, integer, integer, numeric, integer, integer, text, text[], text, timestamptz) TO authenticated;

COMMIT;
