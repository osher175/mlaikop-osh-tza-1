import { readFileSync } from 'node:fs';
import { spawn, spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const database = 'hi1_history_gate';
let password = '';
try {
  password = readFileSync(secretPath, 'utf8').trim();
} catch {
  console.log('ISOLATED_DB_UNAVAILABLE: local PostgreSQL password file is missing');
  process.exit(0);
}

const env = { ...process.env, PGPASSWORD: password };
const run = (args) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], {
  env,
  encoding: 'utf8',
});

const drop = run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (drop.status !== 0) {
  console.log('ISOLATED_DB_UNAVAILABLE: local PostgreSQL did not accept the connection');
  console.log(drop.stderr || drop.stdout);
  process.exit(0);
}
const created = run(['-d', 'postgres', '-c', `CREATE DATABASE ${database}`]);
if (created.status !== 0) {
  console.log(created.stderr || created.stdout);
  process.exit(1);
}

const applied = run([
  '-d', database,
  '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql',
  '-f', 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql',
  '-f', 'docs/v2/historical-inventory-preservation.isolated.ASSERT.sql',
]);
if (applied.status !== 0) {
  console.log(applied.stdout);
  console.log(applied.stderr);
  run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
  process.exit(applied.status || 1);
}

const race = await raceArchive(database);
const refused = run(['-d', database, '-f', 'docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql']);
const refusedOk = refused.status !== 0 && `${refused.stdout}\n${refused.stderr}`.includes('rollback refused');
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (!race.ok || !refusedOk) {
  console.log(race.detail);
  console.log(refused.stdout);
  console.log(refused.stderr);
  process.exit(1);
}

const cleanName = `${database}_rollback`;
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${cleanName}`]);
const cleanCreated = run(['-d', 'postgres', '-c', `CREATE DATABASE ${cleanName}`]);
if (cleanCreated.status !== 0) {
  console.log(cleanCreated.stderr || cleanCreated.stdout);
  process.exit(1);
}
const cleanApplied = run([
  '-d', cleanName,
  '-f', 'docs/v2/historical-inventory-preservation.isolated.FIXTURE.sql',
  '-f', 'docs/v2/historical-inventory-preservation.UNAPPLIED.sql',
  '-f', 'docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql',
]);
const cleanCheck = run(['-d', cleanName, '-c', `SELECT
  (SELECT COUNT(*) FROM public.products) = 5
  AND to_regclass('public.product_cost_events') IS NULL
  AND NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'products' AND column_name = 'archived_at'
  ) AS rollback_ok`]);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${cleanName}`]);
if (cleanApplied.status !== 0 || !cleanCheck.stdout.includes('t')) {
  console.log(cleanApplied.stdout);
  console.log(cleanApplied.stderr);
  console.log(cleanCheck.stdout);
  console.log(cleanCheck.stderr);
  process.exit(1);
}
console.log('HI.1 isolated database: PASS');

function psqlSql(db, sql) {
  return new Promise((resolve) => {
    const child = spawn(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-d', db, '-v', 'ON_ERROR_STOP=1'], { env });
    let out = '';
    let err = '';
    child.stdout.on('data', (chunk) => { out += chunk; });
    child.stderr.on('data', (chunk) => { err += chunk; });
    child.on('close', (code) => resolve({ code, out, err }));
    child.stdin.write(sql);
    child.stdin.end();
  });
}

async function raceArchive(db) {
  const holder = psqlSql(db, `
    INSERT INTO public.products (
      id, business_id, name, quantity, cost, price, created_by
    ) VALUES (
      '45000000-0000-0000-0000-000000000045',
      '10000000-0000-0000-0000-000000000001',
      'Race tire', 0, 1, 10, '11000000-0000-0000-0000-000000000011'
    );
    BEGIN;
    SELECT quantity FROM public.products WHERE id = '45000000-0000-0000-0000-000000000045' FOR UPDATE;
    SELECT pg_sleep(3);
    UPDATE public.products SET quantity = 3 WHERE id = '45000000-0000-0000-0000-000000000045';
    COMMIT;
  `);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const archived = await psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.archive_product('45000000-0000-0000-0000-000000000045', NULL);
  `);
  const held = await holder;
  const state = run(['-d', db, '-c', `SELECT quantity, archived_at IS NULL AS still_active
    FROM public.products WHERE id = '45000000-0000-0000-0000-000000000045'`]);
  const blocked = archived.code !== 0 && `${archived.out}\n${archived.err}`.includes('מלאי רשום');
  const visible = state.stdout.includes('3') && state.stdout.includes('t');

  run(['-d', db, '-c', `INSERT INTO public.products (
      id, business_id, name, quantity, cost, price, created_by
    ) VALUES (
      '45100000-0000-0000-0000-000000000045',
      '10000000-0000-0000-0000-000000000001',
      'Race archive', 0, 1, 10, '11000000-0000-0000-0000-000000000011'
    )`]);
  const archiver = psqlSql(db, `
    BEGIN;
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', true);
    SELECT public.archive_product('45100000-0000-0000-0000-000000000045', NULL);
    SELECT pg_sleep(3);
    COMMIT;
  `);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const stock = await psqlSql(db, `
    SELECT set_config('request.jwt.claim.sub', '11000000-0000-0000-0000-000000000011', false);
    SELECT public.execute_inventory_transaction(
      p_business_id := '10000000-0000-0000-0000-000000000001',
      p_user_id := '11000000-0000-0000-0000-000000000011',
      p_product_id := '45100000-0000-0000-0000-000000000045',
      p_action_type := 'add',
      p_quantity_changed := 1,
      p_purchase_unit_ils := 5
    );
  `);
  const archivedFirst = await archiver;
  const after = run(['-d', db, '-c', `SELECT quantity, archived_at IS NOT NULL AS archived
    FROM public.products WHERE id = '45100000-0000-0000-0000-000000000045'`]);
  const stockBlocked = stock.code !== 0;
  const archivedZero = after.stdout.includes('0') && after.stdout.includes('t');
  return {
    ok: held.code === 0 && blocked && visible && archivedFirst.code === 0 && stockBlocked && archivedZero,
    detail: `${held.err}\n${archived.err}\n${state.stdout}\n${stock.err}\n${after.stdout}`,
  };
}
