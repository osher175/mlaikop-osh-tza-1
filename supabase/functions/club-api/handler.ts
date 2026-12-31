import {
  CLUB_SCOPE,
  incomingCursor,
  jerusalemDate,
  pageItems,
  pageLimit,
  selectIncoming,
  RETAIL_PRICE_CONTRACT,
  TIRE_SPEC_CONTRACT,
  selectInStock,
  type IncomingSourceRow,
  type StockSourceRow,
} from "./catalog.ts";

export interface ClubKey {
  id: string;
  businessId: string;
  revokedAt: string | null;
  expiresAt: string | null;
  scope: string;
  rateLimitPerMin: number | null;
}

export interface ClubDeps {
  findKey: (apiKey: string) => Promise<ClubKey | null>;
  recentUseCount: (apiKeyId: string, sinceIso: string) => Promise<number>;
  logUse: (apiKeyId: string, businessId: string, endpoint: string, status: number) => Promise<void>;
  loadStock: (businessId: string) => Promise<StockSourceRow[]>;
  loadIncoming: (businessId: string) => Promise<IncomingSourceRow[]>;
  allocate: (businessId: string, request: ClubAllocateRequest) => Promise<ClubWriteResult>;
  release: (businessId: string, allocationId: string, idempotencyKey: string) => Promise<ClubWriteResult>;
  markReady: (businessId: string, allocationId: string, request: ClubReadyRequest) => Promise<ClubReadyResult>;
  readAllocation: (businessId: string, allocationId: string) => Promise<ClubAllocationStatus>;
}

export interface ClubReadyRequest {
  idempotencyKey: string;
  clubReservationId: string;
  agreedPackageTotalAgorot: number;
  depositReceivedAgorot: number;
  remainingBalanceAgorot: number;
  appointmentId: string;
  appointmentStartsAt: string;
  customerDisplayName: string;
  vehicleDisplay: string;
  productDisplayName: string;
}

export interface ClubReadyResult {
  status: "ready" | "rejected" | "unknown";
  reason?: string;
  allocation_id?: string;
  club_reservation_id?: string;
  replayed?: boolean;
}

export interface ClubAllocationStatus {
  status: string;
  allocation_id?: string;
  club_reservation_id?: string;
  fulfillment_ready?: boolean;
  quantity?: number;
  agreed_package_total_agorot?: number;
  deposit_received_agorot?: number | null;
  remaining_balance_agorot?: number | null;
  sale_transaction_id?: string | null;
  settlement?: Record<string, unknown> | null;
  reason?: string;
}

export interface ClubAllocateRequest {
  idempotencyKey: string;
  productId: string;
  quantity: number;
  pool: string;
  clubRequestId: string;
  spec: Record<string, unknown>;
  agreedPackageTotal: number;
}

export interface ClubWriteResult {
  status: "allocated" | "released" | "rejected" | "unknown";
  reason?: string;
  allocation_id?: string;
  quantity?: number;
  agreed_package_total_ils?: number;
  replayed?: boolean;
}

export class ClubSourceError extends Error {
  constructor(readonly sourceCode: "stock_unavailable" | "incoming_unavailable") {
    super(sourceCode);
  }
}

/** The club replaces its copy only after both collections and every page succeed. */
const refresh = {
  replace_local_copy: "only_after_both_collections_and_every_page",
  on_failure: "keep_previous_copy",
  status_when_incomplete: "not_updated",
} as const;

const failure = (code: string, status: number) => ({
  status,
  body: { error: code, code, refresh },
});

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function allocateRequest(body: unknown): ClubAllocateRequest | null {
  if (!body || typeof body !== "object") return null;
  const value = body as Record<string, unknown>;
  const spec = value.tire_spec;
  if (typeof value.idempotency_key !== "string" || !UUID.test(value.idempotency_key)) return null;
  if (typeof value.product_id !== "string" || !UUID.test(value.product_id)) return null;
  if (typeof value.club_reservation_request_id !== "string" || !UUID.test(value.club_reservation_request_id)) return null;
  if (value.quantity !== 1 && value.quantity !== 2 && value.quantity !== 4) return null;
  if (value.pool !== "physical") return null;
  if (!spec || typeof spec !== "object") return null;
  const agreed = agreedPackageTotal(value.agreed_package_total_ils ?? value.agreed_package_total);
  if (agreed === null) return null;
  return {
    idempotencyKey: value.idempotency_key,
    productId: value.product_id,
    quantity: value.quantity,
    pool: "physical",
    clubRequestId: value.club_reservation_request_id,
    spec: spec as Record<string, unknown>,
    agreedPackageTotal: agreed,
  };
}

function agreedPackageTotal(raw: unknown): number | null {
  const amount = typeof raw === "number" ? raw : typeof raw === "string" && raw.trim() !== "" ? Number(raw) : NaN;
  if (!Number.isFinite(amount) || amount < 0) return null;
  const agorot = Math.round(amount * 100);
  if (Math.abs(amount * 100 - agorot) > 1e-6) return null;
  return agorot / 100;
}

function releasePath(path: string): string | null {
  const match = /^\/allocations\/([0-9a-f-]{36})\/release$/i.exec(path);
  return match && UUID.test(match[1]) ? match[1] : null;
}

function readyPath(path: string): string | null {
  const match = /^\/allocations\/([0-9a-f-]{36})\/ready$/i.exec(path);
  return match && UUID.test(match[1]) ? match[1] : null;
}

function allocationPath(path: string): string | null {
  const match = /^\/allocations\/([0-9a-f-]{36})$/i.exec(path);
  return match && UUID.test(match[1]) ? match[1] : null;
}

function integerAgorot(raw: unknown): number | null {
  if (typeof raw !== "number" || !Number.isInteger(raw) || raw < 0) return null;
  return raw;
}

function displayText(raw: unknown, max: number): string | null {
  if (typeof raw !== "string") return null;
  const value = raw.trim();
  if (!value || value.length > max) return null;
  return value;
}

function readyRequest(body: unknown): ClubReadyRequest | null {
  if (!body || typeof body !== "object") return null;
  const value = body as Record<string, unknown>;
  const agreed = integerAgorot(value.agreed_package_total_agorot);
  const deposit = integerAgorot(value.deposit_received_agorot);
  const remaining = integerAgorot(value.remaining_balance_agorot);
  const customer = displayText(value.customer_display_name, 80);
  const vehicle = displayText(value.vehicle_display, 80);
  const product = displayText(value.product_display_name, 120);
  if (typeof value.idempotency_key !== "string" || !UUID.test(value.idempotency_key)) return null;
  if (typeof value.club_reservation_id !== "string" || !UUID.test(value.club_reservation_id)) return null;
  if (typeof value.appointment_id !== "string" || !UUID.test(value.appointment_id)) return null;
  if (typeof value.appointment_starts_at !== "string" || Number.isNaN(Date.parse(value.appointment_starts_at))) return null;
  if (agreed === null || deposit === null || remaining === null || deposit + remaining !== agreed) return null;
  if (!customer || !vehicle || !product) return null;
  return {
    idempotencyKey: value.idempotency_key,
    clubReservationId: value.club_reservation_id,
    agreedPackageTotalAgorot: agreed,
    depositReceivedAgorot: deposit,
    remainingBalanceAgorot: remaining,
    appointmentId: value.appointment_id,
    appointmentStartsAt: value.appointment_starts_at,
    customerDisplayName: customer,
    vehicleDisplay: vehicle,
    productDisplayName: product,
  };
}

export async function handleClubRequest(input: {
  method: string;
  path: string;
  apiKey: string | null;
  searchParams: URLSearchParams;
  now: Date;
  deps: ClubDeps;
  body?: unknown;
}): Promise<{ status: number; body: unknown }> {
  if (input.method === "OPTIONS") return { status: 204, body: null };
  if (input.method !== "GET" && input.method !== "POST") return failure("method_not_allowed", 405);
  if (!input.apiKey) return failure("unauthorized", 401);

  const key = await input.deps.findKey(input.apiKey);
  if (!key || key.revokedAt || (key.expiresAt && new Date(key.expiresAt) < input.now)) {
    return failure("unauthorized", 401);
  }
  if (key.scope !== CLUB_SCOPE) return failure("scope_mismatch", 401);

  const perMinute = key.rateLimitPerMin ?? 60;
  const since = new Date(input.now.getTime() - 60_000).toISOString();
  if (await input.deps.recentUseCount(key.id, since) >= perMinute) {
    await input.deps.logUse(key.id, key.businessId, input.path, 429);
    return failure("rate_limited", 429);
  }

  const businessId = key.businessId;
  const limit = pageLimit(input.searchParams.get("limit"));
  const after = input.searchParams.get("after") || null;
  const generatedAt = input.now.toISOString();

  try {
    if (input.method === "POST") {
      if (input.path === "/allocations") {
        const request = allocateRequest(input.body);
        if (!request) {
          await input.deps.logUse(key.id, businessId, input.path, 400);
          return failure("invalid_request", 400);
        }
        let result;
        try {
          result = await input.deps.allocate(businessId, request);
        } catch {
          result = { status: "unknown" as const };
        }
        const status = result.status === "allocated" ? 200 : result.status === "unknown" ? 503 : 409;
        await input.deps.logUse(key.id, businessId, input.path, status);
        return { status, body: result };
      }
      const allocationId = releasePath(input.path);
      if (allocationId) {
        const body = input.body && typeof input.body === "object" ? input.body as Record<string, unknown> : {};
        if (typeof body.idempotency_key !== "string" || !UUID.test(body.idempotency_key)) {
          await input.deps.logUse(key.id, businessId, input.path, 400);
          return failure("invalid_request", 400);
        }
        let result;
        try {
          result = await input.deps.release(businessId, allocationId, body.idempotency_key);
        } catch {
          result = { status: "unknown" as const };
        }
        const status = result.status === "released" ? 200 : result.status === "unknown" ? 503 : 409;
        await input.deps.logUse(key.id, businessId, input.path, status);
        return { status, body: result };
      }
      const readyId = readyPath(input.path);
      if (readyId) {
        const request = readyRequest(input.body);
        if (!request) {
          await input.deps.logUse(key.id, businessId, input.path, 400);
          return failure("invalid_request", 400);
        }
        let result;
        try {
          result = await input.deps.markReady(businessId, readyId, request);
        } catch {
          result = { status: "unknown" as const };
        }
        const status = result.status === "ready" ? 200 : result.status === "unknown" ? 503 : 409;
        await input.deps.logUse(key.id, businessId, input.path, status);
        return { status, body: result };
      }
      await input.deps.logUse(key.id, businessId, input.path, 405);
      return failure("method_not_allowed", 405);
    }
    if (input.path === "/" || input.path === "") {
      await input.deps.logUse(key.id, businessId, input.path, 200);
      return {
        status: 200,
        body: {
          name: "Mlaiko club API",
          read_only: false,
          generated_at: generatedAt,
          collections: ["in_stock", "incoming"],
          endpoints: ["GET /in-stock", "GET /incoming", "GET /allocations/{allocation_id}", "POST /allocations", "POST /allocations/{allocation_id}/release", "POST /allocations/{allocation_id}/ready"],
          refresh,
        },
      };
    }
    const allocationId = allocationPath(input.path);
    if (allocationId) {
      let result;
      try {
        result = await input.deps.readAllocation(businessId, allocationId);
      } catch {
        await input.deps.logUse(key.id, businessId, input.path, 503);
        return failure("internal_error", 503);
      }
      if (result.status === "rejected" && result.reason === "allocation_not_found") {
        await input.deps.logUse(key.id, businessId, input.path, 404);
        return failure("not_found", 404);
      }
      await input.deps.logUse(key.id, businessId, input.path, 200);
      return { status: 200, body: result };
    }
    if (input.path === "/in-stock") {
      const rows = await input.deps.loadStock(businessId);
      const page = pageItems(selectInStock(rows), after, limit, (item) => item.product_id);
      if (!page.cursorFound) {
        await input.deps.logUse(key.id, businessId, input.path, 409);
        return failure("cursor_not_found", 409);
      }
      await input.deps.logUse(key.id, businessId, input.path, 200);
      return {
        status: 200,
        body: {
          collection: "in_stock",
          generated_at: generatedAt,
          quantity_meaning: "physical_on_hand",
          reservation_meaning: "not_available_to_reserve",
          available_to_reserve_meaning: "reservable_now",
          retail_price_currency: RETAIL_PRICE_CONTRACT.currency,
          retail_price_vat: RETAIL_PRICE_CONTRACT.vat,
          retail_price_representation: RETAIL_PRICE_CONTRACT.representation,
          retail_price_when_unavailable: RETAIL_PRICE_CONTRACT.unavailable,
          tire_spec_meaning: TIRE_SPEC_CONTRACT.meaning,
          tire_spec_when_unverified: TIRE_SPEC_CONTRACT.whenUnverified,
          performance_when_unverified: TIRE_SPEC_CONTRACT.performanceWhenUnverified,
          performance_when_partial: TIRE_SPEC_CONTRACT.performanceWhenPartial,
          refresh,
          data: page.data,
          next_after: page.next_after,
          limit,
        },
      };
    }
    if (input.path === "/incoming") {
      const rows = await input.deps.loadIncoming(businessId);
      const page = pageItems(selectIncoming(rows, jerusalemDate(input.now)), after, limit, incomingCursor);
      if (!page.cursorFound) {
        await input.deps.logUse(key.id, businessId, input.path, 409);
        return failure("cursor_not_found", 409);
      }
      await input.deps.logUse(key.id, businessId, input.path, 200);
      return {
        status: 200,
        body: {
          collection: "incoming",
          generated_at: generatedAt,
          quantity_meaning: "remaining_not_yet_received",
          expected_on_kind: "date",
          refresh,
          data: page.data,
          next_after: page.next_after,
          limit,
        },
      };
    }
    await input.deps.logUse(key.id, businessId, input.path, 404);
    return failure("not_found", 404);
  } catch (error) {
    const code = error instanceof ClubSourceError ? error.sourceCode : "internal_error";
    const status = code === "internal_error" ? 500 : 503;
    await input.deps.logUse(key.id, businessId, input.path, status);
    return failure(code, status);
  }
}
