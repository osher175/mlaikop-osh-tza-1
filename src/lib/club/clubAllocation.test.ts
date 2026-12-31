import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import type { ClubSpecSource, StockSourceRow } from "../../../supabase/functions/club-api/catalog.ts";
import { availableToReserve, selectInStock } from "../../../supabase/functions/club-api/catalog.ts";
import { handleClubRequest, type ClubDeps, type ClubKey } from "../../../supabase/functions/club-api/handler.ts";

const now = new Date("2026-12-29T12:00:00.000Z");
const spec: ClubSpecSource = {
  verificationState: "verified",
  verifiedAt: "2026-12-01T00:00:00.000Z",
  updatedAt: "2026-12-01T00:00:00.000Z",
  modelName: "Primacy",
  widthMm: 205,
  aspectRatio: 55,
  rimInch: 16,
  construction: "R",
  loadIndex: 91,
  speedRating: "V",
  extraLoad: false,
  runFlat: false,
  acousticFoam: false,
  oemHomologation: null,
  performanceState: null,
  performanceVerifiedAt: null,
  wetGrip: null,
  fuel: null,
  noiseDb: null,
  noiseClass: null,
  euApplicability: null,
  euEvidence: null,
  utqgTraction: null,
  utqgTemperature: null,
  utqgTreadwear: null,
  utqgApplicability: null,
  utqgEvidence: null,
};

const row = (patch: Partial<StockSourceRow> = {}): StockSourceRow => ({
  id: "11111111-1111-4111-8111-111111111111",
  name: "Primacy",
  brandId: "b1",
  brandName: "Michelin",
  image: null,
  quantity: 4,
  quantityReserved: 1,
  sellingPrice: 199.9,
  spec,
  updatedAt: "2026-12-01T00:00:00.000Z",
  ...patch,
});

assert.equal(availableToReserve(row(), true), 3);
assert.equal(availableToReserve(row({ spec: null }), false), null);
assert.equal(availableToReserve(row({ quantityReserved: null }), true), null);
assert.equal(selectInStock([row()])[0].physical_quantity, 4);
assert.equal(selectInStock([row()])[0].available_to_reserve, 3);
assert.equal(selectInStock([row({ spec: null })])[0].available_to_reserve, null);

const key: ClubKey = {
  id: "key-1",
  businessId: "business-a",
  revokedAt: null,
  expiresAt: null,
  scope: "club",
  rateLimitPerMin: 60,
};

const calls: string[] = [];
const deps = (patch: Partial<ClubDeps> = {}): ClubDeps => ({
  findKey: async () => key,
  recentUseCount: async () => 0,
  logUse: async () => {},
  loadStock: async () => [row()],
  loadIncoming: async () => [],
  allocate: async (businessId, request) => {
    calls.push(`allocate:${businessId}:${request.quantity}:${request.agreedPackageTotal}`);
    return { status: "allocated", allocation_id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", quantity: request.quantity, agreed_package_total_ils: request.agreedPackageTotal };
  },
  release: async (businessId, allocationId) => {
    calls.push(`release:${businessId}:${allocationId}`);
    return { status: "released", allocation_id: allocationId, quantity: 2 };
  },
  markReady: async (businessId, allocationId, request) => {
    calls.push(`ready:${businessId}:${allocationId}:${request.remainingBalanceAgorot}`);
    return { status: "ready", allocation_id: allocationId, club_reservation_id: request.clubReservationId };
  },
  readAllocation: async (_businessId, allocationId) => ({
    status: "fulfilled",
    allocation_id: allocationId,
    club_reservation_id: "20000000-0000-4000-8000-000000000001",
    fulfillment_ready: true,
    agreed_package_total_agorot: 140400,
    deposit_received_agorot: 20000,
    remaining_balance_agorot: 120400,
    sale_transaction_id: "80000000-0000-4000-8000-000000000001",
    settlement: {
      settlement_id: "90000000-0000-4000-8000-000000000001",
      sale_transaction_id: "80000000-0000-4000-8000-000000000001",
      agreed_package_total_agorot: 140400,
      deposit_received_agorot: 20000,
      remaining_balance_agorot: 120400,
      balance_received_agorot: 120400,
    },
  }),
  ...patch,
});

const allocateBody = {
  idempotency_key: "10000000-0000-4000-8000-000000000001",
  product_id: "11111111-1111-4111-8111-111111111111",
  quantity: 2,
  pool: "physical",
  club_reservation_request_id: "20000000-0000-4000-8000-000000000001",
  tire_spec: { section_width_mm: 205, aspect_ratio: 55, rim_diameter_in: 16, load_index: 91, speed_rating: "V" },
  agreed_package_total_ils: 1404,
};

const allocated = await handleClubRequest({
  method: "POST",
  path: "/allocations",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: allocateBody,
  deps: deps(),
});
assert.equal(allocated.status, 200);
assert.equal((allocated.body as { status: string }).status, "allocated");
assert.equal(calls[0], "allocate:business-a:2:1404");
assert.equal((allocated.body as { agreed_package_total_ils: number }).agreed_package_total_ils, 1404);

const missingPrice = await handleClubRequest({
  method: "POST",
  path: "/allocations",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: { ...allocateBody, agreed_package_total_ils: undefined },
  deps: deps(),
});
assert.equal(missingPrice.status, 400);

const fractionalPrice = await handleClubRequest({
  method: "POST",
  path: "/allocations",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: { ...allocateBody, agreed_package_total_ils: 1404.001 },
  deps: deps(),
});
assert.equal(fractionalPrice.status, 400);

const rejected = await handleClubRequest({
  method: "POST",
  path: "/allocations",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: allocateBody,
  deps: deps({ allocate: async () => ({ status: "rejected", reason: "insufficient_stock" }) }),
});
assert.equal(rejected.status, 409);
assert.equal((rejected.body as { reason: string }).reason, "insufficient_stock");

const unknown = await handleClubRequest({
  method: "POST",
  path: "/allocations",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: allocateBody,
  deps: deps({ allocate: async () => { throw new Error("lost"); } }),
});
assert.equal(unknown.status, 503);
assert.equal((unknown.body as { status: string }).status, "unknown");

const incomingPool = await handleClubRequest({
  method: "POST",
  path: "/allocations",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: { ...allocateBody, pool: "incoming" },
  deps: deps(),
});
assert.equal(incomingPool.status, 400);

const released = await handleClubRequest({
  method: "POST",
  path: "/allocations/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/release",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: { idempotency_key: "30000000-0000-4000-8000-000000000001" },
  deps: deps(),
});
assert.equal(released.status, 200);
assert.equal((released.body as { status: string }).status, "released");
assert.equal(calls.at(-1), "release:business-a:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa");

const ready = await handleClubRequest({
  method: "POST",
  path: "/allocations/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/ready",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: {
    idempotency_key: "60000000-0000-4000-8000-000000000001",
    club_reservation_id: "20000000-0000-4000-8000-000000000001",
    agreed_package_total_agorot: 140400,
    deposit_received_agorot: 20000,
    remaining_balance_agorot: 120400,
    appointment_id: "70000000-0000-4000-8000-000000000001",
    appointment_starts_at: "2026-12-31T10:00:00.000Z",
    customer_display_name: "Dana Club",
    vehicle_display: "Toyota Corolla",
    product_display_name: "Club package",
  },
  deps: deps(),
});
assert.equal(ready.status, 200);
assert.equal((ready.body as { status: string }).status, "ready");

const badReady = await handleClubRequest({
  method: "POST",
  path: "/allocations/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/ready",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: {
    idempotency_key: "60000000-0000-4000-8000-000000000001",
    club_reservation_id: "20000000-0000-4000-8000-000000000001",
    agreed_package_total_agorot: 140400,
    deposit_received_agorot: 20000,
    remaining_balance_agorot: 100000,
    appointment_id: "70000000-0000-4000-8000-000000000001",
    appointment_starts_at: "2026-12-31T10:00:00.000Z",
    customer_display_name: "Dana Club",
    vehicle_display: "Toyota Corolla",
    product_display_name: "Club package",
  },
  deps: deps(),
});
assert.equal(badReady.status, 400);

const allocationStatus = await handleClubRequest({
  method: "GET",
  path: "/allocations/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  deps: deps(),
});
assert.equal(allocationStatus.status, 200);
assert.equal((allocationStatus.body as { settlement: { balance_received_agorot: number } }).settlement.balance_received_agorot, 120400);
assert.equal("cost" in (allocationStatus.body as object), false);

const scoped = await handleClubRequest({
  method: "POST",
  path: "/allocations",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  body: allocateBody,
  deps: deps({ findKey: async () => ({ ...key, scope: "retail_iq" }) }),
});
assert.equal(scoped.status, 401);

const stock = await handleClubRequest({
  method: "GET",
  path: "/in-stock",
  apiKey: "mlk_test",
  searchParams: new URLSearchParams(),
  now,
  deps: deps(),
});
const stockBody = stock.body as {
  reservation_meaning: string;
  available_to_reserve_meaning: string;
  data: Array<{ physical_quantity: number; available_to_reserve: number | null; cost?: unknown }>;
};
assert.equal(stockBody.reservation_meaning, "not_available_to_reserve");
assert.equal(stockBody.available_to_reserve_meaning, "reservable_now");
assert.equal(stockBody.data[0].physical_quantity, 4);
assert.equal(stockBody.data[0].available_to_reserve, 3);
assert.equal("cost" in stockBody.data[0], false);

const migration = readFileSync("docs/v2/club-inventory-allocation/02-migration.UNAPPLIED.sql", "utf8");
assert.equal(migration.includes("UNAPPLIED"), true);
assert.equal(migration.includes("quantity_reserved"), true);
assert.equal(migration.includes("club_allocate_inventory"), true);
assert.equal(migration.includes("fulfill_club_allocation_sale"), true);
assert.equal(migration.includes("agreed_package_total_ils"), true);
assert.equal(migration.includes("'line_total_gross', v_row.agreed_package_total_ils"), true);
assert.equal(migration.includes("'unit_price_gross', v_price"), false);
assert.equal(readFileSync("docs/v2/club-inventory-allocation/01-preflight.READONLY.sql", "utf8").includes("READONLY"), true);
assert.equal(readFileSync("docs/v2/club-inventory-allocation/04-rollback.UNAPPLIED.sql", "utf8").includes("rollback refused"), true);
const stockSelect = readFileSync("supabase/functions/club-api/index.ts", "utf8").match(/\.select\("[^"]*quantity[^"]*"\)/)?.[0] ?? "";
assert.equal(stockSelect.includes("quantity_reserved"), true);
assert.equal(stockSelect.includes("cost"), false);

console.log("club allocation assertions passed");
