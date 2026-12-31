import { readFileSync } from "node:fs";
import { spawn, spawnSync } from "node:child_process";

const psql = "C:\\Program Files\\PostgreSQL\\15\\bin\\psql.exe";
const secretPath = `${process.env.LOCALAPPDATA}\\mlaiko-tire-spec-local\\secret.txt`;
const database = "s9_club_fulfillment_isolated";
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
  "docs/v2/s9-club-fulfillment/02-migration.UNAPPLIED.sql",
  "docs/v2/s9-club-fulfillment/06-isolated.OVERLAY.sql",
  "docs/v2/s9-club-fulfillment/05-isolated.TEST.sql",
]);

const verify = run(["-d", database, "-f", "docs/v2/s9-club-fulfillment/03-verify.READONLY.sql"]);
if (verify.status !== 0) {
  console.log(verify.stderr || verify.stdout);
  process.exit(1);
}
console.log(verify.stdout);

const refused = run(["-d", database, "-f", "docs/v2/s9-club-fulfillment/04-rollback.UNAPPLIED.sql"]);
const refusedText = `${refused.stderr || ""}\n${refused.stdout || ""}`;
if (refused.status === 0 || !refusedText.includes("rollback refused")) {
  console.log(`rollback_status=${refused.status}`);
  console.log(refusedText);
  process.exit(1);
}

recreate();
apply([
  "docs/v2/club-inventory-allocation/06-isolated.FIXTURE.sql",
  "docs/v2/club-inventory-allocation/02-migration.UNAPPLIED.sql",
  "docs/v2/s9-club-fulfillment/02-migration.UNAPPLIED.sql",
  "docs/v2/s9-club-fulfillment/06-isolated.OVERLAY.sql",
]);

const setup = run(["-d", database, "-c", `
SELECT set_config('request.jwt.claim.sub', '99999999-9999-9999-9999-999999999999', false);
SELECT public.club_allocate_inventory(
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
  '10000000-0000-0000-0000-000000000301',
  '33333333-3333-3333-3333-333333333333',
  4, 'physical',
  '20000000-0000-0000-0000-000000000301',
  '{"section_width_mm":205,"aspect_ratio":55,"rim_diameter_in":16,"load_index":91,"speed_rating":"V"}'::jsonb,
  1404
);
`]);
if (setup.status !== 0) {
  console.log(setup.stderr || setup.stdout);
  process.exit(1);
}
const allocationId = run(["-d", database, "-tAc", "SELECT id FROM public.club_inventory_allocations WHERE club_request_id = '20000000-0000-0000-0000-000000000301'"]);
const id = (allocationId.stdout || "").trim();
const ready = run(["-d", database, "-c", `
SELECT public.club_mark_allocation_ready(
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
  '${id}',
  '60000000-0000-0000-0000-000000000301',
  '20000000-0000-0000-0000-000000000301',
  140400, 20000, 120400,
  '70000000-0000-0000-0000-000000000301',
  '2026-12-31T10:00:00Z',
  'Dana Club', 'Toyota Corolla', 'Club package'
);
`]);
if (ready.status !== 0) {
  console.log(ready.stderr || ready.stdout);
  process.exit(1);
}

const fulfillSql = `
BEGIN;
SELECT set_config('request.jwt.claim.sub', '99999999-9999-9999-9999-999999999999', true);
SELECT pg_sleep(0.2);
SELECT public.fulfill_club_allocation_sale(
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
  '${id}',
  '40000000-0000-0000-0000-000000000301',
  '50000000-0000-0000-0000-000000000001',
  120400,
  'concurrent fulfill'
);
COMMIT;
`;
const releaseSql = `
BEGIN;
SELECT pg_sleep(0.2);
SELECT public.club_release_inventory(
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
  '${id}',
  '30000000-0000-0000-0000-000000000301'
);
COMMIT;
`;
const [fulfilled, released] = await Promise.all([start(fulfillSql), start(releaseSql)]);
const bodies = `${fulfilled.out}\n${fulfilled.err}\n${released.out}\n${released.err}`;
const fulfillWon = bodies.includes('"status": "fulfilled"') || bodies.includes('"status":"fulfilled"');
const releaseWon = bodies.includes('"status": "released"') || bodies.includes('"status":"released"');
if (fulfillWon === releaseWon) {
  console.log(`fulfill_code=${fulfilled.code} release_code=${released.code}`);
  console.log(bodies);
  process.exit(1);
}
const stock = run(["-d", database, "-tAc", "SELECT p.quantity || ',' || p.quantity_reserved || ',' || a.status FROM public.products p JOIN public.club_inventory_allocations a ON a.product_id = p.id WHERE p.id = '33333333-3333-3333-3333-333333333333' AND a.id = '" + id + "'"]);
const stockText = (stock.stdout || "").trim();
if (fulfillWon && stockText !== "0,0,fulfilled") {
  console.log(stockText);
  process.exit(1);
}
if (releaseWon && stockText !== "4,0,released") {
  console.log(stockText);
  process.exit(1);
}

run(["-d", "postgres", "-c", `DROP DATABASE IF EXISTS ${database}`]);
console.log("s9 club fulfillment isolated assertions passed");
