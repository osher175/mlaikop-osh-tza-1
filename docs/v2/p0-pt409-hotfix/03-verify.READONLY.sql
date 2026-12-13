-- Read-only. Run after 02-hotfix.UNAPPLIED.sql commits.
-- Confirms the four functions now raise PT409, keep their messages, and
-- match the fingerprints measured on the isolated baseline.
-- Does not terminate backends and does not install S4.2B.4.
--
-- A remaining authenticator backend is reported, not treated as a definition
-- failure. Re-read it with 05-looping-backends.READONLY.sql. The next
-- PostgREST attempt uses the replaced function.
--
-- pg_stat_statements.calls can omit a statement that raises. Query id
-- 6694817731656792701 staying low does not prove a loop is absent or present.

SELECT current_database() AS database_name,
       current_setting('server_version') AS postgres_version,
       current_setting('transaction_read_only') AS transaction_read_only;

SELECT signature,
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

SELECT pid,
       backend_start,
       application_name,
       state,
       usename,
       left(query, 240) AS query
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
    'SELECT queryid::text AS queryid, calls, left(query, 160) AS query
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
    RAISE NOTICE 'P0 STATS: queryid=% calls=% query=%', v_row.queryid, v_row.calls, v_row.query;
  END LOOP;
  IF NOT v_found THEN
    RAISE NOTICE 'P0 STATS: no matching statement rows. Do not treat that as proof the loop is absent.';
  END IF;
END
$p0_stats$;

DO $p0_verify$
DECLARE
  v_signature text;
  v_exact text;
  v_whitespace text;
  v_actual_exact text;
  v_actual_whitespace text;
  v_body text;
BEGIN
  FOR v_signature, v_exact, v_whitespace IN
    SELECT signature, exact_fingerprint, whitespace_fingerprint
    FROM (VALUES
      ('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)', '00142cd6a99b837ae859be72b6a02c97', '92e3587a5bb25c2d1f918cd8cc4e3b8e'),
      ('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)', '9aa915a32129573118b807f4ded8f18b', '47374a13083643f41b1950f4fd81d5e2'),
      ('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)', 'e32230bb572a56d2af3897e4933fc53c', '8a9b6fb962941d2978712bef6c9a8ca0'),
      ('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)', '88af21a9810eaff490ccd1c5fe4e925d', '0c05190934072cb24425ad35c30985a5')
    ) AS corrected(signature, exact_fingerprint, whitespace_fingerprint)
  LOOP
    IF to_regprocedure(v_signature) IS NULL THEN
      RAISE EXCEPTION 'VERIFY FAIL: % is not installed', v_signature;
    END IF;
    v_body := pg_get_functiondef(to_regprocedure(v_signature));
    v_actual_exact := md5(replace(v_body, E'\r\n', E'\n'));
    v_actual_whitespace := md5(regexp_replace(v_body, '[[:space:]]+', ' ', 'g'));
    IF v_actual_exact IS DISTINCT FROM v_exact THEN
      RAISE EXCEPTION 'VERIFY FAIL: % exact fingerprint % does not match %', v_signature, v_actual_exact, v_exact;
    END IF;
    IF v_actual_whitespace IS DISTINCT FROM v_whitespace THEN
      RAISE EXCEPTION 'VERIFY FAIL: % S4.2B.4 whitespace fingerprint % does not match %', v_signature, v_actual_whitespace, v_whitespace;
    END IF;
    IF position('PT409' IN v_body) = 0 OR position('40001' IN v_body) > 0 THEN
      RAISE EXCEPTION 'VERIFY FAIL: % does not raise PT409 exclusively for the former business conflict', v_signature;
    END IF;
    IF NOT EXISTS (
      SELECT 1
      FROM pg_proc AS proc
      WHERE proc.oid = to_regprocedure(v_signature)
        AND proc.prosecdef
        AND EXISTS (
          SELECT 1 FROM unnest(COALESCE(proc.proconfig, ARRAY[]::text[])) AS cfg
          WHERE cfg LIKE 'search_path=public%'
        )
    ) THEN
      RAISE EXCEPTION 'VERIFY FAIL: % is not security definer with search_path public', v_signature;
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
      RAISE EXCEPTION 'VERIFY FAIL: % grants differ from authenticated-only execute', v_signature;
    END IF;
  END LOOP;

  IF position('manufacturer changed before correction' IN pg_get_functiondef('public.catalog_set_product_manufacturer_at(uuid,uuid,uuid,uuid)'::regprocedure)) = 0
     OR position('specification changed before confirmation' IN pg_get_functiondef('public.confirm_product_tire_specification_at(uuid,uuid,uuid,integer,integer,numeric,text,integer,text,boolean,boolean,boolean,text,text,timestamptz)'::regprocedure)) = 0
     OR position('specification changed before confirmation' IN pg_get_functiondef('public.confirm_product_tire_performance_at(uuid,uuid,text,text,integer,text,text,text,text,text,integer,text,text,text,timestamptz)'::regprocedure)) = 0
     OR position('specification or brand changed before verification' IN pg_get_functiondef('public.verify_product_tire_spec(uuid,uuid,text,integer,integer,numeric,integer,integer,text,text[],text,timestamptz)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'VERIFY FAIL: a conflict message changed';
  END IF;
END
$p0_verify$;

SELECT 'VERIFY PASS' AS verify,
       'postgrest version unknown unless application_name includes a version' AS postgrest_version;
