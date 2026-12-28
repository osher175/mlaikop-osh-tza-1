-- UNAPPLIED. Do not copy into supabase/migrations and do not run on production
-- until this package is reviewed and a current recovery point exists.
--
-- S7 manager editor correction.
-- Moves the shared product editor save onto one manager-gated RPC.
-- Closes leftover browser writes for specifications and thresholds.
-- Does not restore products table or protected-column UPDATE grants.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $preflight$
BEGIN
  IF to_regprocedure('public.manager_require_session(uuid)') IS NULL THEN
    RAISE EXCEPTION 'manager_require_session is missing';
  END IF;
  IF to_regprocedure('public.set_product_purchase_cost(uuid,uuid,numeric)') IS NULL THEN
    RAISE EXCEPTION 'set_product_purchase_cost is missing';
  END IF;
  IF to_regprocedure('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)') IS NULL THEN
    RAISE EXCEPTION 'catalog_set_product_manufacturer_at is missing';
  END IF;
  IF to_regprocedure('public.manager_save_product_editor(uuid,uuid,jsonb,uuid,jsonb,timestamp with time zone,integer,text,text)') IS NOT NULL THEN
    RAISE EXCEPTION 'manager_save_product_editor already exists';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger
    WHERE tgname = 'manager_products_browser_write'
      AND tgrelid = 'public.products'::regclass
  ) THEN
    RAISE EXCEPTION 'products browser write guard is missing';
  END IF;
END;
$preflight$;

CREATE OR REPLACE FUNCTION public.manager_save_product_editor(
  p_business_id uuid,
  p_product_id uuid,
  p_product jsonb DEFAULT '{}'::jsonb,
  p_expected_brand_id uuid DEFAULT NULL,
  p_spec jsonb DEFAULT NULL,
  p_expected_spec_updated_at timestamp with time zone DEFAULT NULL,
  p_low_stock_threshold integer DEFAULT NULL,
  p_technical_verification text DEFAULT NULL,
  p_performance_verification text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_product public.products%ROWTYPE;
  v_spec public.product_tire_specs%ROWTYPE;
  v_spec_exists boolean := false;
  v_key text;
  v_requested_brand uuid;
  v_brand_changed boolean := false;
  v_cost numeric;
  v_allowed_product text[] := ARRAY[
    'name', 'barcode', 'price', 'cost', 'location', 'expiration_date', 'image',
    'product_category_id', 'enable_whatsapp_supplier_notification', 'brand_id'
  ];
  v_allowed_spec text[] := ARRAY[
    'tire_model_id', 'model_name', 'width_mm', 'aspect_ratio', 'rim_inch', 'construction',
    'load_index', 'load_index_secondary', 'speed_rating', 'extra_load', 'run_flat',
    'acoustic_foam', 'oem_homologation', 'extra_marks', 'manufacturer_marking',
    'internal_sku', 'manufacturer_sku', 'wet_grip_class', 'fuel_efficiency_class',
    'external_noise_db', 'external_noise_class', 'eu_label_applicability', 'eu_label_evidence',
    'utqg_traction', 'utqg_temperature', 'utqg_treadwear', 'utqg_applicability',
    'utqg_sidewall_evidence', 'verification_state', 'performance_verification_state'
  ];
  v_technical_owned text[] := ARRAY[
    'tire_model_id', 'width_mm', 'aspect_ratio', 'rim_inch', 'construction', 'load_index',
    'speed_rating', 'extra_load', 'run_flat', 'acoustic_foam', 'oem_homologation'
  ];
  v_write_spec jsonb;
  v_threshold integer;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;
  IF p_business_id IS NULL OR p_product_id IS NULL THEN
    RAISE EXCEPTION 'business and product are required' USING ERRCODE = '22023';
  END IF;

  PERFORM public.manager_require_session(p_business_id);

  IF public.is_business_member(p_business_id, v_uid) IS DISTINCT FROM true
     OR public.can_business_write(p_business_id) IS DISTINCT FROM true
     OR public.catalog_actor_can_write(p_business_id) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';
  END IF;

  IF p_product IS NULL OR jsonb_typeof(p_product) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'product payload must be an object' USING ERRCODE = '22023';
  END IF;
  IF p_spec IS NOT NULL AND jsonb_typeof(p_spec) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'specification payload must be an object' USING ERRCODE = '22023';
  END IF;
  IF p_technical_verification IS NOT NULL
     AND p_technical_verification NOT IN ('partial', 'verified') THEN
    RAISE EXCEPTION 'unsupported technical verification state' USING ERRCODE = '22023';
  END IF;
  IF p_performance_verification IS NOT NULL
     AND p_performance_verification NOT IN ('partial', 'verified') THEN
    RAISE EXCEPTION 'unsupported performance verification state' USING ERRCODE = '22023';
  END IF;
  IF p_low_stock_threshold IS NOT NULL AND p_low_stock_threshold < 0 THEN
    RAISE EXCEPTION 'invalid low stock threshold' USING ERRCODE = '22023';
  END IF;

  FOR v_key IN SELECT jsonb_object_keys(p_product)
  LOOP
    IF v_key = 'quantity' THEN
      RAISE EXCEPTION 'quantity stays on the inventory contract' USING ERRCODE = '22023';
    END IF;
    IF NOT (v_key = ANY (v_allowed_product)) THEN
      RAISE EXCEPTION 'unsupported product field' USING ERRCODE = '22023';
    END IF;
  END LOOP;

  IF p_spec IS NOT NULL THEN
    FOR v_key IN SELECT jsonb_object_keys(p_spec)
    LOOP
      IF NOT (v_key = ANY (v_allowed_spec)) THEN
        RAISE EXCEPTION 'unsupported specification field' USING ERRCODE = '22023';
      END IF;
    END LOOP;
  END IF;

  PERFORM public.catalog_lock_product(p_product_id);

  SELECT *
    INTO v_product
  FROM public.products
  WHERE id = p_product_id
    AND business_id = p_business_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'product does not exist' USING ERRCODE = '23503';
  END IF;

  SELECT *
    INTO v_spec
  FROM public.product_tire_specs
  WHERE product_id = p_product_id
    AND business_id = p_business_id
  FOR UPDATE;
  v_spec_exists := FOUND;

  IF p_product ? 'name' THEN
    IF NULLIF(btrim(p_product->>'name'), '') IS NULL THEN
      RAISE EXCEPTION 'product name is required' USING ERRCODE = '22023';
    END IF;
  END IF;

  UPDATE public.products
  SET
    name = CASE WHEN p_product ? 'name' THEN btrim(p_product->>'name') ELSE name END,
    barcode = CASE WHEN p_product ? 'barcode' THEN NULLIF(btrim(p_product->>'barcode'), '') ELSE barcode END,
    price = CASE WHEN p_product ? 'price' THEN NULLIF(p_product->>'price', '')::numeric ELSE price END,
    location = CASE WHEN p_product ? 'location' THEN NULLIF(btrim(p_product->>'location'), '') ELSE location END,
    expiration_date = CASE WHEN p_product ? 'expiration_date' THEN NULLIF(p_product->>'expiration_date', '')::date ELSE expiration_date END,
    image = CASE WHEN p_product ? 'image' THEN NULLIF(p_product->>'image', '') ELSE image END,
    product_category_id = CASE WHEN p_product ? 'product_category_id' THEN NULLIF(p_product->>'product_category_id', '')::uuid ELSE product_category_id END,
    enable_whatsapp_supplier_notification = CASE
      WHEN p_product ? 'enable_whatsapp_supplier_notification'
        THEN COALESCE((p_product->>'enable_whatsapp_supplier_notification')::boolean, false)
      ELSE enable_whatsapp_supplier_notification
    END,
    updated_at = CASE WHEN p_product = '{}'::jsonb THEN updated_at ELSE now() END
  WHERE id = p_product_id
    AND business_id = p_business_id;

  IF p_product ? 'cost' AND NULLIF(p_product->>'cost', '') IS NOT NULL THEN
    v_cost := (p_product->>'cost')::numeric;
    PERFORM public.set_product_purchase_cost(p_business_id, p_product_id, v_cost);
  END IF;

  IF v_spec_exists
     AND p_spec IS NOT NULL
     AND (p_expected_spec_updated_at IS NULL
          OR v_spec.updated_at IS DISTINCT FROM p_expected_spec_updated_at) THEN
    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';
  END IF;

  IF p_product ? 'brand_id' THEN
    v_requested_brand := NULLIF(p_product->>'brand_id', '')::uuid;
    v_brand_changed := v_product.brand_id IS DISTINCT FROM v_requested_brand;
    IF v_brand_changed THEN
      IF v_product.brand_id IS DISTINCT FROM p_expected_brand_id THEN
        RAISE EXCEPTION 'manufacturer changed before correction' USING ERRCODE = 'PT409';
      END IF;
      IF v_spec_exists THEN
        PERFORM public.catalog_set_product_manufacturer_at(
          p_business_id, p_product_id, v_requested_brand, p_expected_brand_id
        );
        SELECT * INTO v_spec
        FROM public.product_tire_specs
        WHERE product_id = p_product_id
          AND business_id = p_business_id
        FOR UPDATE;
      ELSE
        IF v_requested_brand IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.brands WHERE id = v_requested_brand) THEN
          RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';
        END IF;
        UPDATE public.products
        SET brand_id = v_requested_brand,
            updated_at = now()
        WHERE id = p_product_id
          AND business_id = p_business_id;
      END IF;
    END IF;
  END IF;

  v_write_spec := p_spec;
  IF p_technical_verification IS NOT NULL AND v_write_spec IS NOT NULL THEN
    v_write_spec := v_write_spec - v_technical_owned;
  END IF;

  IF v_write_spec IS NOT NULL AND v_write_spec <> '{}'::jsonb THEN
    IF v_spec_exists THEN
      IF v_spec.updated_at IS NULL THEN
        RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';
      END IF;
      UPDATE public.product_tire_specs
      SET
        tire_model_id = CASE WHEN v_write_spec ? 'tire_model_id' THEN NULLIF(v_write_spec->>'tire_model_id', '')::uuid ELSE tire_model_id END,
        model_name = CASE WHEN v_write_spec ? 'model_name' THEN NULLIF(v_write_spec->>'model_name', '') ELSE model_name END,
        width_mm = CASE WHEN v_write_spec ? 'width_mm' THEN NULLIF(v_write_spec->>'width_mm', '')::integer ELSE width_mm END,
        aspect_ratio = CASE WHEN v_write_spec ? 'aspect_ratio' THEN NULLIF(v_write_spec->>'aspect_ratio', '')::integer ELSE aspect_ratio END,
        rim_inch = CASE WHEN v_write_spec ? 'rim_inch' THEN NULLIF(v_write_spec->>'rim_inch', '')::numeric ELSE rim_inch END,
        construction = CASE WHEN v_write_spec ? 'construction' THEN NULLIF(v_write_spec->>'construction', '') ELSE construction END,
        load_index = CASE WHEN v_write_spec ? 'load_index' THEN NULLIF(v_write_spec->>'load_index', '')::integer ELSE load_index END,
        load_index_secondary = CASE WHEN v_write_spec ? 'load_index_secondary' THEN NULLIF(v_write_spec->>'load_index_secondary', '')::integer ELSE load_index_secondary END,
        speed_rating = CASE WHEN v_write_spec ? 'speed_rating' THEN NULLIF(v_write_spec->>'speed_rating', '') ELSE speed_rating END,
        extra_load = CASE WHEN v_write_spec ? 'extra_load' THEN (v_write_spec->>'extra_load')::boolean ELSE extra_load END,
        run_flat = CASE WHEN v_write_spec ? 'run_flat' THEN (v_write_spec->>'run_flat')::boolean ELSE run_flat END,
        acoustic_foam = CASE WHEN v_write_spec ? 'acoustic_foam' THEN (v_write_spec->>'acoustic_foam')::boolean ELSE acoustic_foam END,
        oem_homologation = CASE WHEN v_write_spec ? 'oem_homologation' THEN NULLIF(v_write_spec->>'oem_homologation', '') ELSE oem_homologation END,
        extra_marks = CASE
          WHEN v_write_spec ? 'extra_marks' THEN
            CASE WHEN jsonb_typeof(v_write_spec->'extra_marks') = 'array'
              THEN ARRAY(SELECT jsonb_array_elements_text(v_write_spec->'extra_marks'))
              ELSE NULL
            END
          ELSE extra_marks
        END,
        manufacturer_marking = CASE WHEN v_write_spec ? 'manufacturer_marking' THEN NULLIF(v_write_spec->>'manufacturer_marking', '') ELSE manufacturer_marking END,
        internal_sku = CASE WHEN v_write_spec ? 'internal_sku' THEN NULLIF(v_write_spec->>'internal_sku', '') ELSE internal_sku END,
        manufacturer_sku = CASE WHEN v_write_spec ? 'manufacturer_sku' THEN NULLIF(v_write_spec->>'manufacturer_sku', '') ELSE manufacturer_sku END,
        wet_grip_class = CASE WHEN v_write_spec ? 'wet_grip_class' THEN NULLIF(v_write_spec->>'wet_grip_class', '') ELSE wet_grip_class END,
        fuel_efficiency_class = CASE WHEN v_write_spec ? 'fuel_efficiency_class' THEN NULLIF(v_write_spec->>'fuel_efficiency_class', '') ELSE fuel_efficiency_class END,
        external_noise_db = CASE WHEN v_write_spec ? 'external_noise_db' THEN NULLIF(v_write_spec->>'external_noise_db', '')::integer ELSE external_noise_db END,
        external_noise_class = CASE WHEN v_write_spec ? 'external_noise_class' THEN NULLIF(v_write_spec->>'external_noise_class', '') ELSE external_noise_class END,
        eu_label_applicability = CASE WHEN v_write_spec ? 'eu_label_applicability' THEN COALESCE(NULLIF(v_write_spec->>'eu_label_applicability', ''), 'unknown') ELSE eu_label_applicability END,
        eu_label_evidence = CASE WHEN v_write_spec ? 'eu_label_evidence' THEN NULLIF(v_write_spec->>'eu_label_evidence', '') ELSE eu_label_evidence END,
        utqg_traction = CASE WHEN v_write_spec ? 'utqg_traction' THEN NULLIF(v_write_spec->>'utqg_traction', '') ELSE utqg_traction END,
        utqg_temperature = CASE WHEN v_write_spec ? 'utqg_temperature' THEN NULLIF(v_write_spec->>'utqg_temperature', '') ELSE utqg_temperature END,
        utqg_treadwear = CASE WHEN v_write_spec ? 'utqg_treadwear' THEN NULLIF(v_write_spec->>'utqg_treadwear', '')::integer ELSE utqg_treadwear END,
        utqg_applicability = CASE WHEN v_write_spec ? 'utqg_applicability' THEN COALESCE(NULLIF(v_write_spec->>'utqg_applicability', ''), 'unknown') ELSE utqg_applicability END,
        utqg_sidewall_evidence = CASE WHEN v_write_spec ? 'utqg_sidewall_evidence' THEN NULLIF(v_write_spec->>'utqg_sidewall_evidence', '') ELSE utqg_sidewall_evidence END,
        verification_state = CASE WHEN v_write_spec ? 'verification_state' THEN COALESCE(NULLIF(v_write_spec->>'verification_state', ''), verification_state) ELSE verification_state END,
        performance_verification_state = CASE WHEN v_write_spec ? 'performance_verification_state' THEN COALESCE(NULLIF(v_write_spec->>'performance_verification_state', ''), performance_verification_state) ELSE performance_verification_state END
      WHERE product_id = p_product_id
        AND business_id = p_business_id
        AND updated_at = v_spec.updated_at;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';
      END IF;
    ELSE
      IF p_expected_spec_updated_at IS NOT NULL THEN
        RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';
      END IF;
      INSERT INTO public.product_tire_specs (
        product_id, business_id, tire_model_id, model_name, width_mm, aspect_ratio, rim_inch,
        construction, load_index, load_index_secondary, speed_rating, extra_load, run_flat,
        acoustic_foam, oem_homologation, extra_marks, manufacturer_marking, internal_sku,
        manufacturer_sku, wet_grip_class, fuel_efficiency_class, external_noise_db,
        external_noise_class, eu_label_applicability, eu_label_evidence, utqg_traction,
        utqg_temperature, utqg_treadwear, utqg_applicability, utqg_sidewall_evidence
      ) VALUES (
        p_product_id,
        p_business_id,
        NULLIF(v_write_spec->>'tire_model_id', '')::uuid,
        NULLIF(v_write_spec->>'model_name', ''),
        NULLIF(v_write_spec->>'width_mm', '')::integer,
        NULLIF(v_write_spec->>'aspect_ratio', '')::integer,
        NULLIF(v_write_spec->>'rim_inch', '')::numeric,
        NULLIF(v_write_spec->>'construction', ''),
        NULLIF(v_write_spec->>'load_index', '')::integer,
        NULLIF(v_write_spec->>'load_index_secondary', '')::integer,
        NULLIF(v_write_spec->>'speed_rating', ''),
        CASE WHEN v_write_spec ? 'extra_load' THEN (v_write_spec->>'extra_load')::boolean ELSE NULL END,
        CASE WHEN v_write_spec ? 'run_flat' THEN (v_write_spec->>'run_flat')::boolean ELSE NULL END,
        CASE WHEN v_write_spec ? 'acoustic_foam' THEN (v_write_spec->>'acoustic_foam')::boolean ELSE NULL END,
        NULLIF(v_write_spec->>'oem_homologation', ''),
        CASE WHEN jsonb_typeof(v_write_spec->'extra_marks') = 'array'
          THEN ARRAY(SELECT jsonb_array_elements_text(v_write_spec->'extra_marks'))
          ELSE NULL
        END,
        NULLIF(v_write_spec->>'manufacturer_marking', ''),
        NULLIF(v_write_spec->>'internal_sku', ''),
        NULLIF(v_write_spec->>'manufacturer_sku', ''),
        NULLIF(v_write_spec->>'wet_grip_class', ''),
        NULLIF(v_write_spec->>'fuel_efficiency_class', ''),
        NULLIF(v_write_spec->>'external_noise_db', '')::integer,
        NULLIF(v_write_spec->>'external_noise_class', ''),
        COALESCE(NULLIF(v_write_spec->>'eu_label_applicability', ''), 'unknown'),
        NULLIF(v_write_spec->>'eu_label_evidence', ''),
        NULLIF(v_write_spec->>'utqg_traction', ''),
        NULLIF(v_write_spec->>'utqg_temperature', ''),
        NULLIF(v_write_spec->>'utqg_treadwear', '')::integer,
        COALESCE(NULLIF(v_write_spec->>'utqg_applicability', ''), 'unknown'),
        NULLIF(v_write_spec->>'utqg_sidewall_evidence', '')
      );
      v_spec_exists := true;
    END IF;
  ELSIF p_technical_verification IS NOT NULL AND NOT v_spec_exists THEN
    INSERT INTO public.product_tire_specs (product_id, business_id)
    VALUES (p_product_id, p_business_id);
    v_spec_exists := true;
  END IF;

  IF p_technical_verification IS NOT NULL THEN
    SELECT * INTO v_spec
    FROM public.product_tire_specs
    WHERE product_id = p_product_id
      AND business_id = p_business_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
    END IF;
    PERFORM public.confirm_product_tire_specification_at(
      p_business_id,
      p_product_id,
      CASE WHEN p_spec ? 'tire_model_id' THEN NULLIF(p_spec->>'tire_model_id', '')::uuid ELSE v_spec.tire_model_id END,
      CASE WHEN p_spec ? 'width_mm' THEN NULLIF(p_spec->>'width_mm', '')::integer ELSE v_spec.width_mm END,
      CASE WHEN p_spec ? 'aspect_ratio' THEN NULLIF(p_spec->>'aspect_ratio', '')::integer ELSE v_spec.aspect_ratio END,
      CASE WHEN p_spec ? 'rim_inch' THEN NULLIF(p_spec->>'rim_inch', '')::numeric ELSE v_spec.rim_inch END,
      CASE WHEN p_spec ? 'construction' THEN NULLIF(p_spec->>'construction', '') ELSE v_spec.construction END,
      CASE WHEN p_spec ? 'load_index' THEN NULLIF(p_spec->>'load_index', '')::integer ELSE v_spec.load_index END,
      CASE WHEN p_spec ? 'speed_rating' THEN NULLIF(p_spec->>'speed_rating', '') ELSE v_spec.speed_rating END,
      CASE WHEN p_spec ? 'extra_load' THEN (p_spec->>'extra_load')::boolean ELSE v_spec.extra_load END,
      CASE WHEN p_spec ? 'run_flat' THEN (p_spec->>'run_flat')::boolean ELSE v_spec.run_flat END,
      CASE WHEN p_spec ? 'acoustic_foam' THEN (p_spec->>'acoustic_foam')::boolean ELSE v_spec.acoustic_foam END,
      CASE WHEN p_spec ? 'oem_homologation' THEN NULLIF(p_spec->>'oem_homologation', '') ELSE v_spec.oem_homologation END,
      p_technical_verification,
      v_spec.updated_at
    );
  END IF;

  IF p_performance_verification IS NOT NULL THEN
    SELECT * INTO v_spec
    FROM public.product_tire_specs
    WHERE product_id = p_product_id
      AND business_id = p_business_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'tire specification does not exist' USING ERRCODE = '23503';
    END IF;
    PERFORM public.confirm_product_tire_performance_at(
      p_business_id,
      p_product_id,
      v_spec.wet_grip_class,
      v_spec.fuel_efficiency_class,
      v_spec.external_noise_db,
      v_spec.external_noise_class,
      v_spec.eu_label_applicability,
      v_spec.eu_label_evidence,
      v_spec.utqg_traction,
      v_spec.utqg_temperature,
      v_spec.utqg_treadwear,
      v_spec.utqg_applicability,
      v_spec.utqg_sidewall_evidence,
      p_performance_verification,
      v_spec.updated_at
    );
  END IF;

  IF p_low_stock_threshold IS NOT NULL THEN
    INSERT INTO public.product_thresholds (
      product_id, business_id, low_stock_threshold, updated_at
    ) VALUES (
      p_product_id, p_business_id, p_low_stock_threshold, now()
    )
    ON CONFLICT (product_id) DO UPDATE
    SET low_stock_threshold = EXCLUDED.low_stock_threshold,
        business_id = EXCLUDED.business_id,
        updated_at = now();
  END IF;

  SELECT brand_id INTO v_requested_brand
  FROM public.products
  WHERE id = p_product_id
    AND business_id = p_business_id;

  SELECT * INTO v_spec
  FROM public.product_tire_specs
  WHERE product_id = p_product_id
    AND business_id = p_business_id;

  SELECT low_stock_threshold INTO v_threshold
  FROM public.product_thresholds
  WHERE product_id = p_product_id
    AND business_id = p_business_id;

  RETURN jsonb_build_object(
    'product_id', p_product_id,
    'brand_id', v_requested_brand,
    'spec', CASE WHEN v_spec.product_id IS NULL THEN NULL ELSE to_jsonb(v_spec) END,
    'low_stock_threshold', v_threshold
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.manager_save_product_editor(uuid, uuid, jsonb, uuid, jsonb, timestamp with time zone, integer, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.manager_save_product_editor(uuid, uuid, jsonb, uuid, jsonb, timestamp with time zone, integer, text, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.catalog_set_product_manufacturer_at(p_business_id uuid, p_product_id uuid, p_brand_id uuid, p_expected_brand_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE

  v_brand_id uuid;

BEGIN
  PERFORM public.manager_require_session(p_business_id);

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

    RAISE EXCEPTION 'manufacturer changed before correction' USING ERRCODE = 'PT409';

  END IF;

  PERFORM public.catalog_set_product_manufacturer(p_business_id, p_product_id, p_brand_id);

END;

$function$;

CREATE OR REPLACE FUNCTION public.confirm_product_tire_specification_at(p_business_id uuid, p_product_id uuid, p_tire_model_id uuid, p_width_mm integer, p_aspect_ratio integer, p_rim_inch numeric, p_construction text, p_load_index integer, p_speed_rating text, p_extra_load boolean, p_run_flat boolean, p_acoustic_foam boolean, p_oem_homologation text, p_verification_state text, p_expected_updated_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE

  v_updated_at timestamptz;

BEGIN
  PERFORM public.manager_require_session(p_business_id);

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

    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';

  END IF;

  PERFORM public.confirm_product_tire_specification(

    p_business_id, p_product_id, p_tire_model_id, p_width_mm, p_aspect_ratio, p_rim_inch,

    p_construction, p_load_index, p_speed_rating, p_extra_load, p_run_flat, p_acoustic_foam,

    p_oem_homologation, p_verification_state

  );

END;

$function$;

CREATE OR REPLACE FUNCTION public.confirm_product_tire_performance_at(p_business_id uuid, p_product_id uuid, p_wet_grip_class text, p_fuel_efficiency_class text, p_external_noise_db integer, p_external_noise_class text, p_eu_label_applicability text, p_eu_label_evidence text, p_utqg_traction text, p_utqg_temperature text, p_utqg_treadwear integer, p_utqg_applicability text, p_utqg_sidewall_evidence text, p_performance_verification_state text, p_expected_updated_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE

  v_updated_at timestamptz;

BEGIN
  PERFORM public.manager_require_session(p_business_id);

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

    RAISE EXCEPTION 'specification changed before confirmation' USING ERRCODE = 'PT409';

  END IF;

  PERFORM public.confirm_product_tire_performance(

    p_business_id, p_product_id, p_wet_grip_class, p_fuel_efficiency_class, p_external_noise_db,

    p_external_noise_class, p_eu_label_applicability, p_eu_label_evidence, p_utqg_traction,

    p_utqg_temperature, p_utqg_treadwear, p_utqg_applicability, p_utqg_sidewall_evidence,

    p_performance_verification_state

  );

END;

$function$;

CREATE OR REPLACE FUNCTION public.register_catalog_manufacturer(p_business_id uuid, p_name text, p_aliases text[] DEFAULT ARRAY[]::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE

  v_name text;

  v_norm text;

  v_by_name uuid;

  v_by_alias uuid;

  v_brand_id uuid;

  v_outcome text;

  v_alias text;

  v_alias_norm text;

  v_owner uuid;

  v_canonical text;

BEGIN
  PERFORM public.manager_require_session(p_business_id);

  IF public.catalog_manager_may_register(p_business_id) IS DISTINCT FROM true THEN

    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';

  END IF;



  v_name := regexp_replace(btrim(coalesce(p_name, '')), '[[:space:]]+', ' ', 'g');

  IF v_name = '' OR char_length(v_name) > 80 THEN

    RAISE EXCEPTION 'invalid manufacturer name' USING ERRCODE = '22023';

  END IF;

  v_norm := public.catalog_normalize_name(v_name);

  IF v_norm IS NULL THEN

    RAISE EXCEPTION 'invalid manufacturer name' USING ERRCODE = '22023';

  END IF;



  PERFORM public.catalog_name_lock('s42b2-mfr', v_norm);



  BEGIN

    SELECT brand.id INTO STRICT v_by_name

    FROM public.brands AS brand

    WHERE public.catalog_normalize_name(brand.name) = v_norm;

  EXCEPTION

    WHEN NO_DATA_FOUND THEN

      v_by_name := NULL;

    WHEN TOO_MANY_ROWS THEN

      RAISE EXCEPTION 'manufacturer name is ambiguous' USING ERRCODE = '23505';

  END;



  SELECT alias.brand_id INTO v_by_alias

  FROM public.brand_aliases AS alias

  WHERE alias.normalized_alias = v_norm;



  IF v_by_name IS NOT NULL AND v_by_alias IS NOT NULL AND v_by_name IS DISTINCT FROM v_by_alias THEN

    RAISE EXCEPTION 'manufacturer name is ambiguous' USING ERRCODE = '23505';

  END IF;



  v_brand_id := COALESCE(v_by_name, v_by_alias);

  v_outcome := 'resolved';

  IF v_brand_id IS NULL THEN

    BEGIN

      INSERT INTO public.brands (id, name, tier)

      VALUES (gen_random_uuid(), v_name, 'C')

      RETURNING id INTO v_brand_id;

      v_outcome := 'created';

    EXCEPTION

      WHEN unique_violation THEN

        BEGIN

          SELECT brand.id INTO STRICT v_brand_id

          FROM public.brands AS brand

          WHERE public.catalog_normalize_name(brand.name) = v_norm;

        EXCEPTION

          WHEN NO_DATA_FOUND THEN

            RAISE;

          WHEN TOO_MANY_ROWS THEN

            RAISE EXCEPTION 'manufacturer name is ambiguous' USING ERRCODE = '23505';

        END;

        v_outcome := 'resolved';

    END;

  END IF;



  SELECT brand.name INTO v_canonical

  FROM public.brands AS brand

  WHERE brand.id = v_brand_id;

  IF v_canonical IS NULL THEN

    RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';

  END IF;



  FOREACH v_alias IN ARRAY COALESCE(p_aliases, ARRAY[]::text[]) LOOP

    v_alias := regexp_replace(btrim(coalesce(v_alias, '')), '[[:space:]]+', ' ', 'g');

    IF v_alias = '' THEN

      CONTINUE;

    END IF;

    IF char_length(v_alias) > 80 THEN

      RAISE EXCEPTION 'invalid manufacturer alias' USING ERRCODE = '22023';

    END IF;

    v_alias_norm := public.catalog_normalize_name(v_alias);

    IF v_alias_norm IS NULL THEN

      RAISE EXCEPTION 'invalid manufacturer alias' USING ERRCODE = '22023';

    END IF;

    IF v_alias_norm = public.catalog_normalize_name(v_canonical) THEN

      CONTINUE;

    END IF;

    PERFORM public.catalog_name_lock('s42b2-mfr', v_alias_norm);

    IF EXISTS (

      SELECT 1

      FROM public.brands AS brand

      WHERE public.catalog_normalize_name(brand.name) = v_alias_norm

        AND brand.id IS DISTINCT FROM v_brand_id

    ) OR EXISTS (

      SELECT 1

      FROM public.brand_aliases AS alias

      WHERE alias.normalized_alias = v_alias_norm

        AND alias.brand_id IS DISTINCT FROM v_brand_id

    ) THEN

      RAISE EXCEPTION 'normalized manufacturer alias is already owned' USING ERRCODE = '23505';

    END IF;

    SELECT alias.brand_id INTO v_owner

    FROM public.brand_aliases AS alias

    WHERE alias.normalized_alias = v_alias_norm;

    IF v_owner IS NOT NULL THEN

      CONTINUE;

    END IF;

    IF v_outcome IS DISTINCT FROM 'created' THEN

      RAISE EXCEPTION 'new alias cannot be attached to an existing identity' USING ERRCODE = '23514';

    END IF;

    INSERT INTO public.brand_aliases (brand_id, alias_name)

    VALUES (v_brand_id, v_alias);

  END LOOP;



  INSERT INTO public.catalog_registration_events (business_id, actor_id, entity_kind, entity_id, outcome)

  VALUES (p_business_id, auth.uid(), 'manufacturer', v_brand_id, v_outcome);



  RETURN jsonb_build_object('id', v_brand_id, 'outcome', v_outcome, 'name', v_canonical);

END;

$function$;

CREATE OR REPLACE FUNCTION public.register_catalog_tire_model(p_business_id uuid, p_brand_id uuid, p_name text, p_aliases text[] DEFAULT ARRAY[]::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

DECLARE

  v_name text;

  v_norm text;

  v_by_name uuid;

  v_by_alias uuid;

  v_model_id uuid;

  v_outcome text;

  v_alias text;

  v_alias_norm text;

  v_owner uuid;

  v_canonical text;

BEGIN
  PERFORM public.manager_require_session(p_business_id);

  IF public.catalog_manager_may_register(p_business_id) IS DISTINCT FROM true THEN

    RAISE EXCEPTION 'Not authorized for this business' USING ERRCODE = '42501';

  END IF;



  IF NOT EXISTS (SELECT 1 FROM public.brands WHERE id = p_brand_id) THEN

    RAISE EXCEPTION 'manufacturer does not exist' USING ERRCODE = '23503';

  END IF;



  v_name := regexp_replace(btrim(coalesce(p_name, '')), '[[:space:]]+', ' ', 'g');

  IF v_name = '' OR char_length(v_name) > 80 THEN

    RAISE EXCEPTION 'invalid tire model name' USING ERRCODE = '22023';

  END IF;

  v_norm := public.catalog_normalize_name(v_name);

  IF v_norm IS NULL THEN

    RAISE EXCEPTION 'invalid tire model name' USING ERRCODE = '22023';

  END IF;



  PERFORM public.catalog_name_lock('s42b2-model', p_brand_id::text || ':' || v_norm);



  SELECT model.id INTO v_by_name

  FROM public.tire_models AS model

  WHERE model.brand_id = p_brand_id

    AND public.catalog_normalize_name(model.model_name) = v_norm;



  SELECT alias.tire_model_id INTO v_by_alias

  FROM public.tire_model_aliases AS alias

  WHERE alias.brand_id = p_brand_id

    AND alias.normalized_alias = v_norm;



  IF v_by_name IS NOT NULL AND v_by_alias IS NOT NULL AND v_by_name IS DISTINCT FROM v_by_alias THEN

    RAISE EXCEPTION 'tire model name is ambiguous' USING ERRCODE = '23505';

  END IF;



  v_model_id := COALESCE(v_by_name, v_by_alias);

  v_outcome := 'resolved';

  IF v_model_id IS NULL THEN

    BEGIN

      INSERT INTO public.tire_models (brand_id, model_name)

      VALUES (p_brand_id, v_name)

      RETURNING id INTO v_model_id;

      v_outcome := 'created';

    EXCEPTION

      WHEN unique_violation THEN

        SELECT model.id INTO v_model_id

        FROM public.tire_models AS model

        WHERE model.brand_id = p_brand_id

          AND public.catalog_normalize_name(model.model_name) = v_norm;

        IF v_model_id IS NULL THEN

          RAISE;

        END IF;

        v_outcome := 'resolved';

    END;

  END IF;



  SELECT model.model_name INTO v_canonical

  FROM public.tire_models AS model

  WHERE model.id = v_model_id

    AND model.brand_id = p_brand_id;

  IF v_canonical IS NULL THEN

    RAISE EXCEPTION 'tire model belongs to a different manufacturer' USING ERRCODE = '23514';

  END IF;



  FOREACH v_alias IN ARRAY COALESCE(p_aliases, ARRAY[]::text[]) LOOP

    v_alias := regexp_replace(btrim(coalesce(v_alias, '')), '[[:space:]]+', ' ', 'g');

    IF v_alias = '' THEN

      CONTINUE;

    END IF;

    IF char_length(v_alias) > 80 THEN

      RAISE EXCEPTION 'invalid tire model alias' USING ERRCODE = '22023';

    END IF;

    v_alias_norm := public.catalog_normalize_name(v_alias);

    IF v_alias_norm IS NULL THEN

      RAISE EXCEPTION 'invalid tire model alias' USING ERRCODE = '22023';

    END IF;

    IF v_alias_norm = public.catalog_normalize_name(v_canonical) THEN

      CONTINUE;

    END IF;

    PERFORM public.catalog_name_lock('s42b2-model', p_brand_id::text || ':' || v_alias_norm);

    IF EXISTS (

      SELECT 1

      FROM public.tire_models AS model

      WHERE model.brand_id = p_brand_id

        AND public.catalog_normalize_name(model.model_name) = v_alias_norm

        AND model.id IS DISTINCT FROM v_model_id

    ) OR EXISTS (

      SELECT 1

      FROM public.tire_model_aliases AS alias

      WHERE alias.brand_id = p_brand_id

        AND alias.normalized_alias = v_alias_norm

        AND alias.tire_model_id IS DISTINCT FROM v_model_id

    ) THEN

      RAISE EXCEPTION 'normalized model alias is already owned' USING ERRCODE = '23505';

    END IF;

    SELECT alias.tire_model_id INTO v_owner

    FROM public.tire_model_aliases AS alias

    WHERE alias.brand_id = p_brand_id

      AND alias.normalized_alias = v_alias_norm;

    IF v_owner IS NOT NULL THEN

      CONTINUE;

    END IF;

    IF v_outcome IS DISTINCT FROM 'created' THEN

      RAISE EXCEPTION 'new alias cannot be attached to an existing identity' USING ERRCODE = '23514';

    END IF;

    INSERT INTO public.tire_model_aliases (tire_model_id, brand_id, alias_name)

    VALUES (v_model_id, p_brand_id, v_alias);

  END LOOP;



  INSERT INTO public.catalog_registration_events (business_id, actor_id, entity_kind, entity_id, outcome)

  VALUES (p_business_id, auth.uid(), 'tire_model', v_model_id, v_outcome);



  RETURN jsonb_build_object('id', v_model_id, 'outcome', v_outcome, 'name', v_canonical);

END;

$function$;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.product_tire_specs FROM PUBLIC, anon, authenticated;
REVOKE INSERT (
  acoustic_foam, aspect_ratio, business_id, construction, eu_label_applicability, eu_label_evidence,
  external_noise_class, external_noise_db, extra_load, extra_marks, fuel_efficiency_class, internal_sku,
  load_index, load_index_secondary, manufacturer_marking, manufacturer_sku, model_name, oem_homologation,
  performance_verification_state, product_id, rim_inch, run_flat, speed_rating, tire_model_id,
  utqg_applicability, utqg_sidewall_evidence, utqg_temperature, utqg_traction, utqg_treadwear,
  verification_state, wet_grip_class, width_mm
) ON TABLE public.product_tire_specs FROM authenticated;
REVOKE UPDATE (
  acoustic_foam, aspect_ratio, construction, eu_label_applicability, eu_label_evidence,
  external_noise_class, external_noise_db, extra_load, extra_marks, fuel_efficiency_class, internal_sku,
  load_index, load_index_secondary, manufacturer_marking, manufacturer_sku, model_name, oem_homologation,
  performance_verification_state, rim_inch, run_flat, speed_rating, tire_model_id,
  utqg_applicability, utqg_sidewall_evidence, utqg_temperature, utqg_traction, utqg_treadwear,
  verification_state, wet_grip_class, width_mm
) ON TABLE public.product_tire_specs FROM authenticated;
GRANT SELECT ON TABLE public.product_tire_specs TO authenticated;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.product_thresholds FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.product_thresholds TO authenticated;

COMMIT;
