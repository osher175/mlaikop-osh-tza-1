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

export async function handleClubRequest(input: {
  method: string;
  path: string;
  apiKey: string | null;
  searchParams: URLSearchParams;
  now: Date;
  deps: ClubDeps;
}): Promise<{ status: number; body: unknown }> {
  if (input.method === "OPTIONS") return { status: 204, body: null };
  if (input.method !== "GET") return failure("method_not_allowed", 405);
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
    if (input.path === "/" || input.path === "") {
      await input.deps.logUse(key.id, businessId, input.path, 200);
      return {
        status: 200,
        body: {
          name: "Mlaiko club read API",
          read_only: true,
          generated_at: generatedAt,
          collections: ["in_stock", "incoming"],
          endpoints: ["GET /in-stock", "GET /incoming"],
          refresh,
        },
      };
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
