-- Read-only snapshot for 06-targeted-termination.UNAPPLIED.sql.
-- Do not terminate from this file.
--
-- Copy pid, backend_start, and application_name from the rows below into 06.
-- Re-run this file immediately before termination. A backend between attempts
-- can show idle, idle in transaction, or active. Sample more than once.
-- An empty result is not proof the loop is absent.
--
-- pg_stat_statements.calls can omit statements that raise. Query id
-- 6694817731656792701 having few or no calls does not prove the loop stopped.
-- The set_config rows are the API-context counter. Compare calls before and
-- after remediation; the rate is the change over a measured interval.

SELECT pid,
       backend_start,
       application_name,
       usename,
       state,
       wait_event_type,
       wait_event,
       xact_start,
       query_start,
       backend_xid::text AS backend_xid,
       left(query, 500) AS query
FROM pg_stat_activity
WHERE usename = 'authenticator'
  AND application_name = 'postgrest'
  AND (
    query ILIKE '%catalog_set_product_manufacturer_at%'
    OR query ILIKE '%confirm_product_tire_specification_at%'
    OR query ILIKE '%confirm_product_tire_performance_at%'
    OR query ILIKE '%verify_product_tire_spec%'
  )
ORDER BY backend_start;

SELECT datname, age(datfrozenxid) AS database_xid_age
FROM pg_database
WHERE datname = current_database();

SELECT name, setting
FROM pg_settings
WHERE name IN ('autovacuum_freeze_max_age', 'vacuum_failsafe_age')
ORDER BY name;

SELECT relation.relname, age(relation.relfrozenxid) AS table_xid_age
FROM pg_class AS relation
JOIN pg_namespace AS ns ON ns.oid = relation.relnamespace
WHERE ns.nspname = 'public'
  AND relation.relkind = 'r'
  AND relation.relname IN ('products', 'product_tire_specs', 'product_tire_spec_events', 'inventory_actions')
ORDER BY relation.relname;

DO $p0_rate$
DECLARE
  v_view regclass;
  v_row record;
  v_found boolean := false;
BEGIN
  v_view := COALESCE(
    to_regclass('extensions.pg_stat_statements'),
    to_regclass('public.pg_stat_statements'),
    to_regclass('pg_stat_statements')
  );
  IF v_view IS NULL THEN
    RAISE NOTICE 'P0 RATE: pg_stat_statements is not installed. Do not treat a missing counter as proof the loop is absent.';
    RETURN;
  END IF;
  FOR v_row IN EXECUTE format(
    'SELECT queryid::text AS queryid, calls, rows, round(total_exec_time::numeric, 2) AS total_exec_time, left(query, 180) AS query
     FROM %s
     WHERE queryid = 6694817731656792701
        OR query ILIKE ''%%set_config%%''
        OR query ILIKE ''%%catalog_set_product_manufacturer_at%%''
     ORDER BY calls DESC
     LIMIT 20',
    v_view
  )
  LOOP
    v_found := true;
    RAISE NOTICE 'P0 RATE: queryid=% calls=% rows=% total_ms=% query=%',
      v_row.queryid, v_row.calls, v_row.rows, v_row.total_exec_time, v_row.query;
  END LOOP;
  IF NOT v_found THEN
    RAISE NOTICE 'P0 RATE: query id 6694817731656792701 is not in pg_stat_statements. Failed statements may not increment calls.';
  END IF;
END
$p0_rate$;
