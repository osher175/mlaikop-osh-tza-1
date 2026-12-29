import { readFileSync } from "node:fs";
import { spawn, spawnSync } from "node:child_process";

const psql = "C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe";
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const database = "club_allocation_isolated";
let password = "";
try {
  password = readFileSync(secretPath, "utf8").trim();
} catch {
  console.log("ISOLATED_DB_UNAVAILABLE: local PostgreSQL password file is missing");
  process.exit(0);
}

const env = { ...process.env, PGPASSWORD: password };
const run = (args) => spawnSync(psql, ["-h", "127.0.0.1", "-U", "postgres", "-v", "ON_ERROR_STOP=1", ...args], {
  env,
  encoding: "utf8",
});
const start = (sql) => new Promise((resolve) => {
  const child = spawn(psql, ["-h", "127.0.0.1", "-U", "postgres", "-d", database, "-v", "ON_ERROR_STOP=1", "-c", sql], { env });
  let out = "";
  let err = "";
  child.stdout.on("data", (chunk) => { out += chunk; });
  child.stderr.on("data", (chunk) => { err += chunk; });
  child.on("close", (code) => resolve({ code, out, err }));
});

const recreate = () => {
  run(["-d", "postgres", "-c", `DROP DATABASE IF EXISTS ${database}`]);
  const created = run(["-d", "postgres", "-c", `CREATE DATABASE ${database}`]);
  if (created.status !== 0) {
    console.log(created.stderr || created.stdout);
    process.exit(1);
  }
};

const apply = (files) => {
  for (const file of files) {
    const result = run(["-d", database, "-f", file]);
    if (result.status !== 0) {
      console.log(file);
      console.log(result.stderr || result.stdout);
      process.exit(1);
    }
  }
};

const drop = run(["-d", "postgres", "-c", `DROP DATABASE IF EXISTS ${database}`]);
if (drop.status !== 0) {
  console.log("ISOLATED_DB_UNAVAILABLE: local PostgreSQL did not accept the connection");
  console.log(drop.stderr || drop.stdout);
  process.exit(0);
}

recreate();
apply([
  "docs/v2/club-inventory-allocation/06-isolated.FIXTURE.sql",
  "docs/v2/club-inventory-allocation/02-migration.UNAPPLIED.sql",
  "docs/v2/club-inventory-allocation/05-isolated.TEST.sql",
]);

const verify = run(["-d", database, "-f", "docs/v2/club-inventory-allocation/03-verify.READONLY.sql"]);
if (verify.status !== 0) {
  console.log(verify.stderr || verify.stdout);
  process.exit(1);
}

const refused = run(["-d", database, "-f", "docs/v2/club-inventory-allocation/04-rollback.UNAPPLIED.sql"]);
if (refused.status === 0 || !`${refused.stderr}\n${refused.stdout}`.includes("rollback refused")) {
  console.log(refused.stderr || refused.stdout);
  process.exit(1);
}

recreate();
apply([
  "docs/v2/club-inventory-allocation/06-isolated.FIXTURE.sql",
  "docs/v2/club-inventory-allocation/02-migration.UNAPPLIED.sql",
]);
const concurrentSql = (key) => `
BEGIN;
SELECT pg_sleep(0.2);
SELECT public.club_allocate_inventory(
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
  '${key}',
  '11111111-1111-1111-1111-111111111111',
  4, 'physical',
  '20000000-0000-0000-0000-000000000099',
  '{"section_width_mm":205,"aspect_ratio":55,"rim_diameter_in":16,"load_index":91,"speed_rating":"V"}'::jsonb,
  1600
);
COMMIT;
`;
const [first, second] = await Promise.all([
  start(concurrentSql("10000000-0000-0000-0000-000000000091")),
  start(concurrentSql("10000000-0000-0000-0000-000000000092")),
]);
if (first.code !== 0 || second.code !== 0) {
  console.log(first.err || first.out);
  console.log(second.err || second.out);
  process.exit(1);
}
const bodies = `${first.out}\n${second.out}`;
if ((bodies.match(/"status": "allocated"/g) || []).length !== 1
    || (bodies.match(/"reason": "insufficient_stock"/g) || []).length !== 1) {
  console.log(bodies);
  process.exit(1);
}
const stock = run(["-d", database, "-tAc", "SELECT quantity || ',' || quantity_reserved FROM public.products WHERE id = '11111111-1111-1111-1111-111111111111'"]);
if ((stock.stdout || "").trim() !== "4,4") {
  console.log(stock.stdout || stock.stderr);
  process.exit(1);
}

recreate();
apply([
  "docs/v2/club-inventory-allocation/06-isolated.FIXTURE.sql",
  "docs/v2/club-inventory-allocation/07-isolated.SUPPLIER.FIXTURE.sql",
  "docs/v2/club-inventory-allocation/02-migration.UNAPPLIED.sql",
  "docs/v2/supplier-return-reservation.UNAPPLIED.sql",
  "docs/v2/club-inventory-allocation/08-isolated.SUPPLIER.TEST.sql",
]);

recreate();
apply([
  "docs/v2/club-inventory-allocation/06-isolated.FIXTURE.sql",
  "docs/v2/club-inventory-allocation/02-migration.UNAPPLIED.sql",
  "docs/v2/club-inventory-allocation/04-rollback.UNAPPLIED.sql",
]);

run(["-d", "postgres", "-c", `DROP DATABASE IF EXISTS ${database}`]);
console.log("club allocation isolated assertions passed");
