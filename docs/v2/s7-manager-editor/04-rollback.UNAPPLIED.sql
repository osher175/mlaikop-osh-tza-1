-- UNAPPLIED. Isolated rollback for the S7 manager editor correction.
-- Restores the previous catalog mutation grants and function bodies.
-- Does not restore products table UPDATE or protected product column UPDATE.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.manager_save_product_editor(uuid, uuid, jsonb, uuid, jsonb, timestamp with time zone, integer, text, text);

CREATE OR REPLACE FUNCTION public.catalog_set_product_manufacturer_at(p_business_id uuid, p_product_id uuid, p_brand_id uuid, p_expected_brand_id uuid)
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

GRANT SELECT, DELETE ON TABLE public.product_tire_specs TO authenticated;
GRANT INSERT (
  acoustic_foam, aspect_ratio, business_id, construction, eu_label_applicability, eu_label_evidence,
  external_noise_class, external_noise_db, extra_load, extra_marks, fuel_efficiency_class, internal_sku,
  load_index, load_index_secondary, manufacturer_marking, manufacturer_sku, model_name, oem_homologation,
  performance_verification_state, product_id, rim_inch, run_flat, speed_rating, tire_model_id,
  utqg_applicability, utqg_sidewall_evidence, utqg_temperature, utqg_traction, utqg_treadwear,
  verification_state, wet_grip_class, width_mm
) ON TABLE public.product_tire_specs TO authenticated;
GRANT UPDATE (
  acoustic_foam, aspect_ratio, construction, eu_label_applicability, eu_label_evidence,
  external_noise_class, external_noise_db, extra_load, extra_marks, fuel_efficiency_class, internal_sku,
  load_index, load_index_secondary, manufacturer_marking, manufacturer_sku, model_name, oem_homologation,
  performance_verification_state, rim_inch, run_flat, speed_rating, tire_model_id,
  utqg_applicability, utqg_sidewall_evidence, utqg_temperature, utqg_traction, utqg_treadwear,
  verification_state, wet_grip_class, width_mm
) ON TABLE public.product_tire_specs TO authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.product_thresholds TO anon, authenticated;

COMMIT;
