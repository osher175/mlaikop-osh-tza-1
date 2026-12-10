import { readFileSync, writeFileSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';

const psql = 'C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe';
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const database = 's42b2_catalog_foundation';
const rollbackDatabase = 's42b2_catalog_rollback';
const root = 'D:\\MLAIKO\\mlaiko-hi1';

let password = '';
try {
  password = readFileSync(secretPath, 'utf8').trim();
} catch {
  console.log('ISOLATED_DB_UNAVAILABLE');
  process.exit(1);
}

const env = { ...process.env, PGPASSWORD: password, PGCLIENTENCODING: 'UTF8' };
const run = (args, input) => spawnSync(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], {
  env,
  encoding: 'utf8',
  input,
});

const rolesSql = () => `
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN;
  END IF;
END $$;
`;

const fail = (label, result) => {
  console.log(label);
  console.log(result.stdout || '');
  console.log(result.stderr || '');
  run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
  run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${rollbackDatabase}`]);
  run(['-d', 'postgres', '-c', 'DROP DATABASE IF EXISTS s42b2_catalog_crlf']);
  run(['-d', 'postgres', '-c', 'DROP DATABASE IF EXISTS s42b2_catalog_mismatch']);
  process.exit(1);
};

const start = (args) => {
  const child = spawn(psql, ['-h', '127.0.0.1', '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', ...args], { env });
  let stdout = '';
  let stderr = '';
  child.stdout.setEncoding('utf8');
  child.stderr.setEncoding('utf8');
  child.stdout.on('data', (chunk) => { stdout += chunk; });
  child.stderr.on('data', (chunk) => { stderr += chunk; });
  return new Promise((resolve) => {
    child.on('close', (status) => resolve({ status, stdout, stderr }));
  });
};

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const race = async (db, holdRelative, raceRelative) => {
  const held = start(['-d', db, '-f', lfFile(holdRelative)]);
  await sleep(500);
  const raced = run(['-d', db, '-f', lfFile(raceRelative)]);
  return { held: await held, raced };
};

const lfFile = (relativePath) => {
  const text = readFileSync(join(root, relativePath), 'utf8').replace(/\r\n/g, '\n');
  const path = join(mkdtempSync(join(tmpdir(), 's42b2-')), relativePath.split(/[/\\]/).pop());
  writeFileSync(path, text, 'utf8');
  return path;
};

const dropped = run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (dropped.status !== 0) {
  console.log('ISOLATED_DB_UNAVAILABLE');
  console.log(dropped.stderr || dropped.stdout);
  process.exit(1);
}
const created = run(['-d', 'postgres', '-c', `CREATE DATABASE ${database}`]);
if (created.status !== 0) fail('CREATE DATABASE failed', created);

const roles = run(['-d', database, '-c', rolesSql()]);
if (roles.status !== 0) fail('roles failed', roles);

const fixture = run(['-d', database, '-f', lfFile('scripts/s42b2-catalog-fixture.sql')]);
if (fixture.status !== 0) fail('fixture failed', fixture);
const baseline = run(['-d', database, '-f', lfFile('scripts/s42b2-production-baseline.sql')]);
if (baseline.status !== 0) fail('production baseline failed', baseline);

const preflight = run(['-d', database, '-f', lfFile('docs/v2/s42b2/01-preflight.READONLY.sql')]);
if (preflight.status !== 0) fail('preflight failed', preflight);
if (!preflight.stdout.includes('"status": "PASS"')) fail('preflight was not PASS', preflight);
console.log(preflight.stdout.trim());

const migration = run(['-d', database, '-f', lfFile('docs/v2/s42b2/02-migration.UNAPPLIED.sql')]);
if (migration.status !== 0) fail('migration failed', migration);

const proof = run(['-d', database, '-f', lfFile('scripts/s42b2-catalog-proof.sql')]);
if (proof.status !== 0) fail('proof failed', proof);
console.log(proof.stdout.trim());

const manufacturer = await race(
  database,
  'scripts/s42b2-catalog-hold-manufacturer.sql',
  'scripts/s42b2-catalog-race-model.sql',
);
if (manufacturer.held.status !== 0) fail('manufacturer hold failed', manufacturer.held);
const manufacturerText = `${manufacturer.raced.stdout || ''}\n${manufacturer.raced.stderr || ''}`;
if (!manufacturerText.includes('tire model belongs to a different manufacturer')) {
  fail('concurrent model assignment was not rejected', manufacturer.raced);
}
const consistent = run(['-d', database, '-c', `
  SELECT p.brand_id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee'
     AND s.verification_state = 'unverified'
     AND s.tire_model_id IS NULL AS consistent
  FROM public.products AS p
  JOIN public.product_tire_specs AS s ON s.product_id = p.id
  WHERE p.id = '15151515-1515-4151-8151-151515151515'
`]);
if (consistent.status !== 0 || !consistent.stdout.includes('t')) {
  fail('concurrent manufacturer change left an inconsistent specification', consistent);
}
console.log('concurrent_manufacturer_and_specification=REJECTED');

const alias = await race(
  database,
  'scripts/s42b2-catalog-hold-alias.sql',
  'scripts/s42b2-catalog-race-alias.sql',
);
if (alias.held.status !== 0) fail('alias hold failed', alias.held);
const aliasText = `${alias.raced.stdout || ''}\n${alias.raced.stderr || ''}`;
if (!aliasText.includes('normalized manufacturer alias is already owned')) {
  fail('concurrent alias registration was not rejected', alias.raced);
}
console.log('concurrent_alias_registration=REJECTED');

const refused = run(['-d', database, '-f', lfFile('docs/v2/s42b2/04-rollback.UNAPPLIED.sql')]);
const refusedText = `${refused.stdout || ''}\n${refused.stderr || ''}`;
if (refused.status === 0 || !refusedText.includes('rollback refused')) {
  fail('rollback did not refuse while catalog data existed', refused);
}
console.log('rollback_with_data=REFUSED');
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);

run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${rollbackDatabase}`]);
const rollbackCreated = run(['-d', 'postgres', '-c', `CREATE DATABASE ${rollbackDatabase}`]);
if (rollbackCreated.status !== 0) fail('rollback database failed', rollbackCreated);
if (run(['-d', rollbackDatabase, '-c', rolesSql()]).status !== 0) fail('rollback roles failed', { stdout: '', stderr: 'roles' });
if (run(['-d', rollbackDatabase, '-f', lfFile('scripts/s42b2-catalog-fixture.sql')]).status !== 0) {
  fail('rollback fixture failed', { stdout: '', stderr: 'fixture' });
}
if (run(['-d', rollbackDatabase, '-f', lfFile('scripts/s42b2-production-baseline.sql')]).status !== 0) {
  fail('rollback baseline failed', { stdout: '', stderr: 'baseline' });
}
if (run(['-d', rollbackDatabase, '-f', lfFile('docs/v2/s42b2/02-migration.UNAPPLIED.sql')]).status !== 0) {
  fail('rollback migration failed', { stdout: '', stderr: 'migration' });
}
const planted = run(['-d', rollbackDatabase, '-c', `
  INSERT INTO public.s42b2_catalog_tickets (product_id, actor_id, purpose)
  VALUES (
    '15151515-1515-4151-8151-151515151515',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    'reverify'
  )
`]);
if (planted.status !== 0) fail('confirmation ticket could not be planted', planted);
const ticketRollback = run(['-d', rollbackDatabase, '-f', lfFile('docs/v2/s42b2/04-rollback.UNAPPLIED.sql')]);
const ticketRollbackText = `${ticketRollback.stdout || ''}\n${ticketRollback.stderr || ''}`;
if (ticketRollback.status === 0 || !ticketRollbackText.includes('rollback refused: confirmation tickets exist')) {
  fail('rollback did not refuse while a confirmation ticket existed', ticketRollback);
}
const cleared = run(['-d', rollbackDatabase, '-c', 'DELETE FROM public.s42b2_catalog_tickets']);
if (cleared.status !== 0) fail('confirmation ticket could not be removed', cleared);
console.log('rollback_with_ticket=REFUSED');
const rollbackRace = await race(
  rollbackDatabase,
  'scripts/s42b2-catalog-hold-rollback.sql',
  'scripts/s42b2-catalog-race-insert.sql',
);
if (rollbackRace.held.status !== 0 || !rollbackRace.held.stdout.includes('t')) {
  fail('rollback lock did not keep the catalog empty', rollbackRace.held);
}
const rollbackRaceText = `${rollbackRace.raced.stdout || ''}\n${rollbackRace.raced.stderr || ''}`;
if (!rollbackRaceText.includes('canceling statement due to lock timeout')) {
  fail('catalog insert did not wait for the rollback lock', rollbackRace.raced);
}
console.log('rollback_race=LOCK_TIMEOUT');

const rolled = run(['-d', rollbackDatabase, '-f', lfFile('docs/v2/s42b2/04-rollback.UNAPPLIED.sql')]);
if (rolled.status !== 0) fail('empty rollback failed', rolled);

const after = run(['-d', rollbackDatabase, '-f', lfFile('scripts/s42b2-catalog-after-rollback.sql')]);
if (after.status !== 0 || !after.stdout.includes('t')) fail('after rollback check failed', after);
console.log(after.stdout.trim());

const reapplied = run(['-d', rollbackDatabase, '-f', lfFile('docs/v2/s42b2/02-migration.UNAPPLIED.sql')]);
if (reapplied.status !== 0) fail('migration after rollback failed', reapplied);

const verify = run(['-d', rollbackDatabase, '-f', lfFile('docs/v2/s42b2/03-verify.READONLY.sql')]);
console.log(verify.stdout.trim());
if (verify.status !== 0 || !verify.stdout.includes('"status": "PASS"')) fail('verify failed', verify);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${rollbackDatabase}`]);

const crlfDatabase = 's42b2_catalog_crlf';
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${crlfDatabase}`]);
const crlfCreated = run(['-d', 'postgres', '-c', `CREATE DATABASE ${crlfDatabase}`]);
if (crlfCreated.status !== 0) fail('CRLF database failed', crlfCreated);
if (run(['-d', crlfDatabase, '-c', rolesSql()]).status !== 0) fail('CRLF roles failed', { stdout: '', stderr: 'roles' });
if (run(['-d', crlfDatabase, '-f', lfFile('scripts/s42b2-catalog-fixture.sql')]).status !== 0) {
  fail('CRLF fixture failed', { stdout: '', stderr: 'fixture' });
}
if (run(['-d', crlfDatabase, '-f', lfFile('scripts/s42b2-production-baseline.sql')]).status !== 0) {
  fail('CRLF baseline failed', { stdout: '', stderr: 'baseline' });
}
const crlfMigration = join(mkdtempSync(join(tmpdir(), 's42b2-')), 'migration-crlf.sql');
writeFileSync(
  crlfMigration,
  readFileSync(join(root, 'docs/v2/s42b2/02-migration.UNAPPLIED.sql'), 'utf8').replace(/\r?\n/g, '\r\n'),
  'utf8',
);
const crlfApplied = run(['-d', crlfDatabase, '-f', crlfMigration]);
if (crlfApplied.status !== 0) fail('CRLF migration failed', crlfApplied);
const crlfVerify = run(['-d', crlfDatabase, '-f', lfFile('docs/v2/s42b2/03-verify.READONLY.sql')]);
if (crlfVerify.status !== 0 || !crlfVerify.stdout.includes('"status": "PASS"')) fail('CRLF verify failed', crlfVerify);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${crlfDatabase}`]);
console.log('crlf_fingerprints=PASS');

const mismatchDatabase = 's42b2_catalog_mismatch';
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${mismatchDatabase}`]);
const mismatchCreated = run(['-d', 'postgres', '-c', `CREATE DATABASE ${mismatchDatabase}`]);
if (mismatchCreated.status !== 0) fail('mismatch database failed', mismatchCreated);
if (run(['-d', mismatchDatabase, '-c', rolesSql()]).status !== 0) fail('mismatch roles failed', { stdout: '', stderr: 'roles' });
if (run(['-d', mismatchDatabase, '-f', lfFile('scripts/s42b2-catalog-fixture.sql')]).status !== 0) {
  fail('mismatch fixture failed', { stdout: '', stderr: 'fixture' });
}
if (run(['-d', mismatchDatabase, '-f', lfFile('scripts/s42b2-production-baseline.sql')]).status !== 0) {
  fail('mismatch baseline failed', { stdout: '', stderr: 'baseline' });
}
const mismatchMigration = join(mkdtempSync(join(tmpdir(), 's42b2-')), 'migration-mismatch.sql');
writeFileSync(
  mismatchMigration,
  readFileSync(join(root, 'docs/v2/s42b2/02-migration.UNAPPLIED.sql'), 'utf8')
    .replace(/\r\n/g, '\n')
    .replace(
      'tire model belongs to a different manufacturer',
      'tire model belongs to another manufacturer',
    ),
  'utf8',
);
const mismatchApplied = run(['-d', mismatchDatabase, '-f', mismatchMigration]);
const mismatchText = `${mismatchApplied.stdout || ''}\n${mismatchApplied.stderr || ''}`;
if (mismatchApplied.status === 0 || !mismatchText.includes('catalog fingerprint mismatch')) {
  fail('semantic mismatch did not abort', mismatchApplied);
}
const leftover = run(['-d', mismatchDatabase, '-c', `SELECT to_regclass('public.product_tire_specs') IS NOT NULL AND to_regclass('public.tire_models') IS NULL AS baseline_kept`]);
if (leftover.status !== 0 || !leftover.stdout.includes('t')) fail('semantic mismatch left a catalog behind', leftover);
run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${mismatchDatabase}`]);
console.log('semantic_mismatch=ABORTED');
console.log('ISOLATED_DB_PASS');
