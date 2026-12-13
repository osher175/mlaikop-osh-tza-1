-- UNAPPLIED. Do not execute until 02-hotfix.UNAPPLIED.sql has committed
-- and 05-looping-backends.READONLY.sql has been read in this incident.
--
-- This file does not restart Supabase and does not terminate every
-- authenticator connection. As shipped, approval is withheld, so running it
-- changes nothing.
--
-- Operator edits, both required:
-- 1. Change v_approval from 'withheld' to 'approved'.
-- 2. Insert only the pid, backend_start, and application_name rows copied
--    from the latest 05 snapshot. Leave no extra rows.

DO $p0_terminate$
DECLARE
  v_approval text := 'withheld';
  v_listed integer;
  v_matched integer;
  r record;
BEGIN
  IF v_approval IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'termination refused: approval is withheld';
  END IF;

  CREATE TEMP TABLE p0_targets (
    pid integer NOT NULL,
    backend_start timestamptz NOT NULL,
    application_name text NOT NULL,
    PRIMARY KEY (pid)
  ) ON COMMIT DROP;

  -- INSERT INTO p0_targets (pid, backend_start, application_name)
  -- VALUES
  --   (0, 'epoch', 'postgrest');

  SELECT count(*) INTO v_listed FROM p0_targets;
  IF v_listed = 0 THEN
    RAISE EXCEPTION 'termination refused: no backends were listed';
  END IF;

  SELECT count(*) INTO v_matched
  FROM p0_targets AS target
  JOIN pg_stat_activity AS activity ON activity.pid = target.pid
  WHERE activity.backend_start = target.backend_start
    AND activity.application_name = target.application_name
    AND activity.application_name = 'postgrest'
    AND activity.usename = 'authenticator'
    AND (
      activity.query ILIKE '%catalog_set_product_manufacturer_at%'
      OR activity.query ILIKE '%confirm_product_tire_specification_at%'
      OR activity.query ILIKE '%confirm_product_tire_performance_at%'
      OR activity.query ILIKE '%verify_product_tire_spec%'
    );

  IF v_matched IS DISTINCT FROM v_listed THEN
    RAISE EXCEPTION 'termination refused: % of % listed backends matched pid, backend_start, application_name postgrest, authenticator, and an affected RPC', v_matched, v_listed;
  END IF;

  FOR r IN
    SELECT activity.pid
    FROM p0_targets AS target
    JOIN pg_stat_activity AS activity ON activity.pid = target.pid
    WHERE activity.backend_start = target.backend_start
      AND activity.application_name = 'postgrest'
      AND activity.usename = 'authenticator'
      AND (
        activity.query ILIKE '%catalog_set_product_manufacturer_at%'
        OR activity.query ILIKE '%confirm_product_tire_specification_at%'
        OR activity.query ILIKE '%confirm_product_tire_performance_at%'
        OR activity.query ILIKE '%verify_product_tire_spec%'
      )
  LOOP
    PERFORM pg_terminate_backend(r.pid);
  END LOOP;
END
$p0_terminate$;
