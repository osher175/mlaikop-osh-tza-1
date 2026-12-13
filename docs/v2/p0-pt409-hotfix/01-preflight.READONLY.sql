-- Read-only. Do not install, replace, or terminate anything.
-- Run this on production before 02-hotfix.UNAPPLIED.sql.
-- Diagnostic selects are first. The gate at the end raises when the live
-- function body is not the deployed S4.2B.2 / S4.2B.3.2 baseline.
--
-- PostgREST version is not stored in a catalog this script can read.
-- application_name on these backends is reported below. If it is only
-- "postgrest", the version stays unknown.
--
-- pg_stat_statements.calls counts statements that were recorded after
-- execution. A statement that raises can be omitted from `calls`. An absent
-- or low count for query id 6694817731656792701 does not prove the retry
-- loop is absent. Use the backend list and the set_config rate as well.

SELECT current_database() AS database_name,
       current_setting('server_version') AS postgres_version,
       current_setting('transaction_read_only') AS transaction_read_only;

SELECT version() AS postgres_version_string;

SELECT datname,
       age(datfrozenxid) AS database_xid_age,
       datfrozenxid::text AS datfrozenxid
FROM pg_database
WHERE datname = current_database();

SELECT name, setting
FROM pg_settings
WHERE name IN (
  'autovacuum_freeze_max_age',
  'vacuum_freeze_min_age',
  'vacuum_freeze_table_age',
  'autovacuum_multixact_freeze_max_age',
  'vacuum_multixact_freeze_min_age',
  'vacuum_multixact_freeze_table_age',
  'vacuum_failsafe_age'
)
ORDER BY name;

SELECT relation.relname,
       age(relation.relfrozenxid) AS table_xid_age,
       relation.relfrozenxid::text AS relfrozenxid
FROM pg_class AS relation
JOIN pg_namespace AS ns ON ns.oid = relation.relnamespace
WHERE ns.nspname = 'public'
  AND relation.relkind = 'r'
  AND relation.relfrozenxid <> 0
ORDER BY age(relation.relfrozenxid) DESC
LIMIT 30;

SELECT usename, application_name, state, count(*) AS backends
FROM pg_stat_activity
GROUP BY usename, application_name, state
ORDER BY usename, application_name, state;

SELECT pid,
       backend_start,
       application_name,
       state,
       wait_event_type,
       wait_event,
       xact_start,
       query_start,
       usename,
       left(query, 400) AS query
FROM pg_stat_activity
WHERE usename = 'authenticator'
  AND (
    query ILIKE '%catalog_set_product_manufacturer_at%'
    OR query ILIKE '%confirm_product_tire_specification_at%'
    OR query ILIKE '%confirm_product_tire_performance_at%'
    OR query ILIKE '%verify_product_tire_spec%'
  )
ORDER BY backend_start;

-- One sample can miss a backend that is between attempts. Re-run
-- 05-looping-backends.READONLY.sql before termination. Do not treat an
-- empty result here as proof that the loop has stopped.

SELECT signature,
       to_regprocedure(signature) IS NOT NULL AS installed,
       md5(replace(pg_get_functiondef(to_regprocedure(signature)), E'\r\n', E'\n')) AS exact_fingerprint,
       md5(regexp_replace(pg_get_functiondef(to_regprocedure(signature)), '[[:space:]]+', ' ', 'g')) AS b4_whitespace_fingerprint,
       owner.rolname AS owner,
       proc.prosecdef AS security_definer,
       proc.proconfig AS configuration
FROM (
  VALUES
    ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'),
    ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'),
    ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'),
    ('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)')
) AS required(signature)
JOIN pg_proc AS proc ON proc.oid = to_regprocedure(required.signature)
JOIN pg_roles AS owner ON owner.oid = proc.proowner
ORDER BY signature;

SELECT signature,
       has_function_privilege('authenticated', signature, 'EXECUTE') AS authenticated_execute,
       has_function_privilege('anon', signature, 'EXECUTE') AS anon_execute,
       has_function_privilege('service_role', signature, 'EXECUTE') AS service_role_execute,
       EXISTS (
         SELECT 1
         FROM aclexplode(proc.proacl) AS acl
         WHERE acl.grantee = 0
       ) AS public_has_privilege
FROM (
  VALUES
    ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'),
    ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'),
    ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'),
    ('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)')
) AS required(signature)
JOIN pg_proc AS proc ON proc.oid = to_regprocedure(required.signature)
ORDER BY signature;

-- Statement statistics. Failed executions may be missing from `calls`.
DO $p0_stats$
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
    RAISE NOTICE 'P0 STATS: pg_stat_statements is not installed. A missing counter is not evidence that the loop is absent.';
    RETURN;
  END IF;
  RAISE NOTICE 'P0 STATS: using %. Failed statements may not increment calls.', v_view;
  FOR v_row IN EXECUTE format(
    'SELECT queryid::text AS queryid, calls, rows, round(total_exec_time::numeric, 2) AS total_exec_time, left(query, 180) AS query
     FROM %s
     WHERE queryid = 6694817731656792701
        OR query ILIKE ''%%set_config%%''
        OR query ILIKE ''%%catalog_set_product_manufacturer_at%%''
        OR query ILIKE ''%%confirm_product_tire_specification_at%%''
        OR query ILIKE ''%%confirm_product_tire_performance_at%%''
        OR query ILIKE ''%%verify_product_tire_spec%%''
     ORDER BY calls DESC
     LIMIT 40',
    v_view
  )
  LOOP
    v_found := true;
    RAISE NOTICE 'P0 STATS: queryid=% calls=% rows=% total_ms=% query=%',
      v_row.queryid, v_row.calls, v_row.rows, v_row.total_exec_time, v_row.query;
  END LOOP;
  IF NOT v_found THEN
    RAISE NOTICE 'P0 STATS: no matching statement rows. Do not treat that as proof the loop is absent.';
  END IF;
END
$p0_stats$;

DO $p0_gate$
DECLARE
  v_signature text;
  v_expected text;
  v_actual text;
BEGIN
  FOR v_signature, v_expected IN
    SELECT signature, fingerprint
    FROM (VALUES
      ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', 'd51f18a4236c5c6bd44ca74a041e733a'),
      ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)', 'b33e23a4ce25ec82a89fa3fe080751cf'),
      ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)', '5a30694a735e74c0737c415c0e7fac6b'),
      ('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)', 'd9881b1a85daba2afae8b4c638e8ab92')
    ) AS deployed(signature, fingerprint)
  LOOP
    IF to_regprocedure(v_signature) IS NULL THEN
      RAISE EXCEPTION 'PREFLIGHT FAIL: % is not installed', v_signature;
    END IF;
    v_actual := md5(replace(pg_get_functiondef(to_regprocedure(v_signature)), E'\r\n', E'\n'));
    IF v_actual IS DISTINCT FROM v_expected THEN
      RAISE EXCEPTION 'PREFLIGHT FAIL: % fingerprint % does not match deployed baseline %', v_signature, v_actual, v_expected;
    END IF;
    IF NOT has_function_privilege('authenticated', v_signature, 'EXECUTE')
       OR has_function_privilege('anon', v_signature, 'EXECUTE')
       OR has_function_privilege('service_role', v_signature, 'EXECUTE')
       OR EXISTS (
         SELECT 1
         FROM pg_proc AS proc
         CROSS JOIN LATERAL aclexplode(proc.proacl) AS acl
         WHERE proc.oid = to_regprocedure(v_signature)
           AND acl.grantee = 0
       ) THEN
      RAISE EXCEPTION 'PREFLIGHT FAIL: % grants differ from authenticated-only execute', v_signature;
    END IF;
  END LOOP;
END
$p0_gate$;

SELECT 'PREFLIGHT PASS' AS preflight,
       'postgrest version unknown unless application_name above includes a version' AS postgrest_version;
