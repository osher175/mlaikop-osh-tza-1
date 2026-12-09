// Isolated proof of the HI.1 migration body.
// The production file keeps the 13 approved production fingerprints.
// This harness loads the disposable fixture, reads each fixture function's
// actual md5(pg_get_functiondef), and applies a temporary copy whose only
// difference is those 13 literals. There is no flag and no guard bypass.
// This is not a rehearsal of the production function bodies.

import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
let password = '';
try {
  password = readFileSync(secretPath, 'utf8').trim();
} catch {
  console.log('ISOLATED_DB_UNAVAILABLE: local PostgreSQL password file is missing');
  process.exit(0);
}

const env = { ...process.env, PGPASSWORD: password };
const run = (args, input) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], {
  env,
  encoding: 'utf8',
  input,
});
const fail = (label, result) => {
  console.log(label);
  console.log(result.stdout);
  console.log(result.stderr);
  process.exitCode = 1;
};

const migrationPath = 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql';
const original = readFileSync(migrationPath, 'utf8');
const tuples = [...original.matchAll(/\('([^']+)', '(public\.[^']+)', '([0-9a-f]{32})'\)/g)];
if (tuples.length !== 13) {
  console.log(`expected 13 fingerprint tuples, found ${tuples.length}`);
  process.exit(1);
}
const approved = new Map(tuples.map((match) => [match[2], match[3]]));
for (const hash of approved.values()) {
  if (original.split(hash).length !== 2) {
    console.log(`production fingerprint ${hash} is not unique in the migration`);
    process.exit(1);
  }
}

const work = mkdtempSync(join(tmpdir(), 'hi1-fixture-proof-'));
const activityDb = 'hi1_fixture_activity';
const restoreDb = 'hi1_fixture_restore';
const mismatchDb = 'hi1_fixture_mismatch';
const ownerRole = 'hi1_fixture_owner';
const granteeRole = 'hi1_fixture_grantee';

const dropDatabases = () => {
  for (const name of [activityDb, restoreDb, mismatchDb]) {
    run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${name}`]);
  }
};

const signatureList = [...approved.keys()].map((signature) => `'${signature}'::regprocedure`).join(',\n  ');
const signatureValues = [...approved.keys()].map((signature) => `('${signature}')`).join(',\n    ');
const proofTableSql = `
CREATE TABLE public.hi1_fixture_proof_before AS
SELECT v.signature,
       md5(pg_get_functiondef(v.signature::regprocedure)) AS function_md5,
       pg_get_userbyid(p.proowner) AS owner_name,
       CASE WHEN p.proacl IS NULL THEN NULL ELSE (
         SELECT jsonb_agg(jsonb_build_object(
           'grantee', CASE WHEN x.grantee = 0 THEN 'public' ELSE pg_get_userbyid(x.grantee) END,
           'privilege', x.privilege_type,
           'grantable', x.is_grantable,
           'grantor', pg_get_userbyid(x.grantor)
         ) ORDER BY x.grantee, x.privilege_type, x.grantor)
         FROM aclexplode(p.proacl) AS x
       ) END AS acl
FROM (VALUES
    ${signatureValues}
) AS v(signature)
JOIN pg_proc p ON p.oid = v.signature::regprocedure
`;

const prepare = (database) => {
  const created = run(['-d', 'postgres', '-c', `CREATE DATABASE ${database}`]);
  if (created.status !== 0) {
    fail(`create ${database}`, created);
    return false;
  }
  const fixture = run(['-d', database, '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql']);
  if (fixture.status !== 0) {
    fail(`fixture ${database}`, fixture);
    return false;
  }
  const stamped = run(['-d', database, '-c', `
DO $$ BEGIN CREATE ROLE ${ownerRole} NOLOGIN SUPERUSER; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE ${granteeRole} NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE OR REPLACE FUNCTION public.record_legacy_sale(uuid, uuid, integer, numeric, uuid, text, uuid)
RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN RETURN '{}'::jsonb; END $$;
DO $$
DECLARE
  v_sig text;
BEGIN
  FOREACH v_sig IN ARRAY ARRAY[
    ${[...approved.keys()].map((signature) => `'${signature}'`).join(',\n    ')}
  ] LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO ${ownerRole}', v_sig);
    IF v_sig <> 'public.audit_products_changes()' THEN
      EXECUTE format('SET LOCAL ROLE ${ownerRole}');
      EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', v_sig);
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO ${granteeRole} WITH GRANT OPTION', v_sig);
      EXECUTE 'RESET ROLE';
    END IF;
  END LOOP;
END $$;
${proofTableSql}
`]);
  if (stamped.status !== 0) {
    fail(`stamp ${database}`, stamped);
    return false;
  }
  return true;
};

const substitute = (hashesBySignature) => {
  let sql = original;
  for (const [signature, approvedHash] of approved) {
    const fixtureHash = hashesBySignature.get(signature);
    if (!fixtureHash || !/^[0-9a-f]{32}$/.test(fixtureHash)) {
      throw new Error(`missing fixture fingerprint for ${signature}`);
    }
    const name = tuples.find((match) => match[2] === signature)[1];
    const from = `('${name}', '${signature}', '${approvedHash}')`;
    const to = `('${name}', '${signature}', '${fixtureHash}')`;
    if (!sql.includes(from)) throw new Error(`tuple not found for ${name}`);
    sql = sql.replace(from, to);
  }
  let roundTrip = sql;
  for (const [signature, approvedHash] of approved) {
    const fixtureHash = hashesBySignature.get(signature);
    const name = tuples.find((match) => match[2] === signature)[1];
    roundTrip = roundTrip.replace(
      `('${name}', '${signature}', '${fixtureHash}')`,
      `('${name}', '${signature}', '${approvedHash}')`,
    );
  }
  if (roundTrip !== original) throw new Error('fixture copy changed more than the 13 fingerprints');
  if (readFileSync(migrationPath, 'utf8') !== original) throw new Error('production migration file changed');
  return sql;
};

dropDatabases();
run(['-d', 'postgres', '-c', `DROP ROLE IF EXISTS ${granteeRole}`]);
run(['-d', 'postgres', '-c', `DROP ROLE IF EXISTS ${ownerRole}`]);
if (!prepare(activityDb)) process.exit(1);

const hashQuery = [...approved.keys()].map((signature) =>
  `SELECT '${signature}' || ' ' || md5(pg_get_functiondef('${signature}'::regprocedure))`).join(' UNION ALL ');
const hashRows = run(['-d', activityDb, '-t', '-A', '-c', hashQuery]);
if (hashRows.status !== 0) {
  fail('fixture fingerprints', hashRows);
  dropDatabases();
  process.exit(1);
}
const hashesBySignature = new Map();
for (const line of hashRows.stdout.split(/\r?\n/).filter(Boolean)) {
  const [signature, hash] = line.split(' ');
  hashesBySignature.set(signature, hash);
}
if (hashesBySignature.size !== 13) {
  console.log(hashRows.stdout);
  console.log(`expected 13 fixture fingerprints, found ${hashesBySignature.size}`);
  dropDatabases();
  process.exit(1);
}

let fixtureMigration;
try {
  fixtureMigration = substitute(hashesBySignature);
} catch (error) {
  console.log(error.message);
  dropDatabases();
  process.exit(1);
}
const fixtureMigrationPath = join(work, 'migration.sql');
const mismatchPath = join(work, 'mismatch.sql');
writeFileSync(fixtureMigrationPath, fixtureMigration);
const firstFixtureHash = hashesBySignature.values().next().value;
const flippedHash = firstFixtureHash.endsWith('0')
  ? `${firstFixtureHash.slice(0, 31)}1`
  : `${firstFixtureHash.slice(0, 31)}0`;
writeFileSync(mismatchPath, fixtureMigration.replace(firstFixtureHash, flippedHash));

const applied = run(['-d', activityDb, '-f', fixtureMigrationPath]);
if (applied.status !== 0) {
  fail('forward migration', applied);
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}
const asserted = run(['-d', activityDb, '-f', 'docs/v2/historical-inventory-preservation.isolated.ASSERT.sql']);
if (asserted.status !== 0) {
  fail('post-migration assertions', asserted);
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}
const refused = run(['-d', activityDb, '-f', 'docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql']);
const refusedText = `${refused.stdout}\n${refused.stderr}`;
const stillThere = run(['-d', activityDb, '-c', `SELECT
  (SELECT COUNT(*) FROM public.hi1_replaced_functions) = 13
  AND EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'archived_at'
  )
  AND (SELECT quantity_changed FROM public.inventory_actions WHERE id = '50000000-0000-0000-0000-000000000050') = 4
  AND (SELECT notes FROM public.inventory_actions WHERE id = '50000000-0000-0000-0000-000000000050') = 'opening'
  AND (SELECT COUNT(*) FROM public.inventory_actions) > 1
  AS kept`]);
if (refused.status === 0 || !refusedText.includes('rollback refused') || !stillThere.stdout.includes('t')) {
  fail('rollback after activity did not refuse atomically', { stdout: `${refused.stdout}\n${stillThere.stdout}`, stderr: `${refused.stderr}\n${stillThere.stderr}` });
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}

if (!prepare(restoreDb)) {
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}
const restoreHashes = run(['-d', restoreDb, '-t', '-A', '-c', hashQuery]);
const restoreMap = new Map(restoreHashes.stdout.split(/\r?\n/).filter(Boolean).map((line) => line.split(' ')));
let restoreSql;
try {
  restoreSql = substitute(restoreMap);
} catch (error) {
  console.log(error.message);
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}
const restorePath = join(work, 'restore-migration.sql');
writeFileSync(restorePath, restoreSql);
const restoreApplied = run(['-d', restoreDb, '-f', restorePath]);
if (restoreApplied.status !== 0) {
  fail('clean forward migration', restoreApplied);
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}
const openingBefore = run(['-d', restoreDb, '-t', '-A', '-c', `SELECT quantity_changed::text || ' ' || notes || ' ' || COALESCE(quantity_before::text, 'null')
  FROM public.inventory_actions WHERE id = '50000000-0000-0000-0000-000000000050'`]);
const restored = run(['-d', restoreDb, '-f', 'docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql']);
if (restored.status !== 0) {
  fail('clean rollback', restored);
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}
const compared = run(['-d', restoreDb, '-c', `
SELECT
  to_regclass('public.hi1_replaced_functions') IS NULL
  AND to_regclass('public.product_cost_events') IS NULL
  AND to_regprocedure('public.reverse_inventory_action(uuid,boolean)') IS NULL
  AND to_regprocedure('public.reverse_quick_sale(uuid,uuid,boolean)') IS NULL
  AND to_regprocedure('public.record_customer_return(uuid,uuid,integer,uuid,text,text,boolean)') IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'archived_at'
  )
  AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'inventory_actions' AND column_name = 'quantity_before'
  )
  AND (SELECT confdeltype FROM pg_constraint WHERE conname = 'inventory_actions_product_id_fkey') = 'c'
  AND (SELECT quantity FROM public.products WHERE id = '40000000-0000-0000-0000-000000000040') = 4
  AND (SELECT cost FROM public.products WHERE id = '40000000-0000-0000-0000-000000000040') = 10
  AND (SELECT cost FROM public.products WHERE id = '42000000-0000-0000-0000-000000000042') IS NULL
  AND (SELECT COUNT(*) FROM public.hi1_fixture_proof_before) = 13
  AND NOT EXISTS (
    SELECT 1
    FROM public.hi1_fixture_proof_before b
    JOIN pg_proc p ON p.oid = b.signature::regprocedure
    WHERE md5(pg_get_functiondef(p.oid)) IS DISTINCT FROM b.function_md5
       OR pg_get_userbyid(p.proowner) IS DISTINCT FROM b.owner_name
       OR b.acl IS DISTINCT FROM (
         CASE WHEN p.proacl IS NULL THEN NULL ELSE (
           SELECT jsonb_agg(jsonb_build_object(
             'grantee', CASE WHEN x.grantee = 0 THEN 'public' ELSE pg_get_userbyid(x.grantee) END,
             'privilege', x.privilege_type,
             'grantable', x.is_grantable,
             'grantor', pg_get_userbyid(x.grantor)
           ) ORDER BY x.grantee, x.privilege_type, x.grantor)
           FROM aclexplode(p.proacl) AS x
         ) END
       )
  ) AS restored_exactly
`]);
const openingAfter = run(['-d', restoreDb, '-t', '-A', '-c', `SELECT quantity_changed::text || ' ' || notes || ' ' || 'column-dropped'
  FROM public.inventory_actions WHERE id = '50000000-0000-0000-0000-000000000050'`]);
if (!compared.stdout.includes('t') || openingBefore.stdout.trim() !== '4 opening null' || openingAfter.stdout.trim() !== '4 opening column-dropped') {
  fail('exact restoration', {
    stdout: `${compared.stdout}\nopening before ${openingBefore.stdout}\nopening after ${openingAfter.stdout}`,
    stderr: `${compared.stderr}\n${openingBefore.stderr}\n${openingAfter.stderr}`,
  });
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}

if (!prepare(mismatchDb)) {
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}
const mismatchMap = new Map(hashesBySignature);
const mismatched = run(['-d', mismatchDb, '-f', mismatchPath]);
const mismatchUnchanged = run(['-d', mismatchDb, '-c', `SELECT
  NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'archived_at'
  )
  AND (SELECT COUNT(*) FROM public.products) = 5 AS unchanged`]);
const productionFile = run(['-d', mismatchDb, '-f', migrationPath]);
const productionUnchanged = run(['-d', mismatchDb, '-c', `SELECT
  NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'archived_at'
  ) AS unchanged`]);
if (mismatched.status === 0 || !mismatchUnchanged.stdout.includes('t')
    || productionFile.status === 0 || !productionUnchanged.stdout.includes('t')
    || !`${productionFile.stderr}`.includes('complete_quick_sale is not the expected pre-HI.1 list-price snapshot')) {
  fail('fingerprint mismatch atomicity', {
    stdout: `${mismatched.stdout}\n${mismatchUnchanged.stdout}\n${productionFile.stdout}\n${productionUnchanged.stdout}`,
    stderr: `${mismatched.stderr}\n${productionFile.stderr}`,
  });
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}

const auditDb = run(['-d', 'postgres', '-c', 'DROP DATABASE IF EXISTS hi1_recovery_audit_probe']);
run(['-d', 'postgres', '-c', 'CREATE DATABASE hi1_recovery_audit_probe']);
run(['-d', 'hi1_recovery_audit_probe', '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql']);
run(['-d', 'hi1_recovery_audit_probe', '-c', `
DELETE FROM public.user_businesses WHERE business_id = '20000000-0000-0000-0000-000000000002';
DELETE FROM public.businesses WHERE id = '20000000-0000-0000-0000-000000000002';
`]);
const audit = run(['-d', 'hi1_recovery_audit_probe', '-f', 'docs/v2/historical-inventory-recovery-audit.READONLY.sql']);
run(['-d', 'postgres', '-c', 'DROP DATABASE IF EXISTS hi1_recovery_audit_probe']);
if (audit.status !== 0 || !audit.stdout.includes('ONE_BUSINESS') || !audit.stdout.includes('UNKNOWN')
    || !audit.stdout.includes('inventory_actions')) {
  fail('recovery audit parse', audit);
  dropDatabases();
  rmSync(work, { recursive: true, force: true });
  process.exit(1);
}

dropDatabases();
run(['-d', 'postgres', '-c', `DROP ROLE IF EXISTS ${granteeRole}`]);
run(['-d', 'postgres', '-c', `DROP ROLE IF EXISTS ${ownerRole}`]);
rmSync(work, { recursive: true, force: true });
if (process.exitCode) process.exit(process.exitCode);
console.log('HI.1 fixture proof: forward migration, assertions, refused rollback after activity, exact clean restoration, and fingerprint mismatch atomicity passed. This used fixture fingerprints, not the production function bodies.');
