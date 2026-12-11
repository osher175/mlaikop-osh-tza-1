-- S4.2B.3.3 rollback. Removes only the registration entry points.
-- Does not delete manufacturers, models, aliases, product associations,
-- or registration provenance recorded while the functions were installed.
-- Restores EXECUTE on create_brand_if_missing to authenticated and service_role.

BEGIN;

DO $s42b33_rollback_precondition$
BEGIN
  IF to_regprocedure('public.register_catalog_manufacturer(uuid,text,text[])') IS NULL
     OR to_regprocedure('public.register_catalog_tire_model(uuid,uuid,text,text[])') IS NULL
     OR to_regprocedure('public.catalog_manager_may_register(uuid)') IS NULL THEN
    RAISE EXCEPTION 'rollback precondition failed: registration functions are not installed';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM pg_proc
    WHERE oid IN (
      'public.register_catalog_manufacturer(uuid,text,text[])'::regprocedure,
      'public.register_catalog_tire_model(uuid,uuid,text,text[])'::regprocedure,
      'public.catalog_manager_may_register(uuid)'::regprocedure
    )
      AND proowner IS DISTINCT FROM (SELECT oid FROM pg_roles WHERE rolname = current_user)
  ) THEN
    RAISE EXCEPTION 'rollback precondition failed: migration role does not own the registration functions';
  END IF;
END;
$s42b33_rollback_precondition$;

DROP FUNCTION public.register_catalog_manufacturer(uuid, text, text[]);
DROP FUNCTION public.register_catalog_tire_model(uuid, uuid, text, text[]);
DROP FUNCTION public.catalog_manager_may_register(uuid);

DO $s42b33_restore_legacy_brand$
BEGIN
  IF to_regprocedure('public.create_brand_if_missing(uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'rollback precondition failed: create_brand_if_missing is missing';
  END IF;
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.create_brand_if_missing(uuid, text, text) TO authenticated, service_role';
END;
$s42b33_restore_legacy_brand$;

COMMIT;
