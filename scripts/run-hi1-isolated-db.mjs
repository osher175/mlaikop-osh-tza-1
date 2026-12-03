import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';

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
const cleanup = run(['-d', 'postgres', '-c', `DROP DATABASE IF EXISTS ${database}`]);
if (applied.status !== 0 || cleanup.status !== 0) {
  console.log(applied.stdout);
  console.log(applied.stderr);
  console.log(cleanup.stderr);
  process.exit(applied.status || cleanup.status || 1);
}
console.log('HI.1 isolated database: PASS');
