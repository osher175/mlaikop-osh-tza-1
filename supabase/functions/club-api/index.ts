// Mlaiko club API. Business id comes from the club API key.
// GET reads physical and available stock. POST allocates or releases a hold.
// Does not alter the RetailIQ contract. In-stock exposes products.price only:
// the VAT-inclusive catalog selling price, in ILS, to the agora.
// No purchase cost, supplier price, margin, evidence image, employee identity, or notes.
// tire_spec publishes a verified product_tire_specs fitment.
// Performance publishes resolved EU and UTQG groups from a partial or verified confirmation.

import { createClient } from "npm:@supabase/supabase-js@2";
import { ClubSourceError, handleClubRequest, type ClubKey } from "./handler.ts";
import type { ClubSpecSource, IncomingSourceRow, StockSourceRow } from "./catalog.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-mlaiko-api-key",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false } });

async function sha256Hex(value: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(buf)).map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

function brandOf(value: { id?: string; name?: string } | { id?: string; name?: string }[] | null): { id: string; name: string } | null {
  const row = Array.isArray(value) ? value[0] : value;
  if (!row?.id || !row.name) return null;
  return { id: row.id, name: row.name };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });
  const url = new URL(req.url);
  const path = url.pathname.replace(/^.*\/club-api/, "") || "/";
  let body: unknown = null;
  if (req.method === "POST") {
    try {
      body = await req.json();
    } catch {
      body = null;
    }
  }
  const result = await handleClubRequest({
    method: req.method,
    path,
    apiKey: req.headers.get("x-mlaiko-api-key"),
    searchParams: url.searchParams,
    now: new Date(),
    body,
    deps: {
      findKey: async (apiKey): Promise<ClubKey | null> => {
        const { data, error } = await admin
          .from("api_keys")
          .select("id, business_id, revoked_at, expires_at, scope, rate_limit_per_min")
          .eq("key_hash", await sha256Hex(apiKey))
          .maybeSingle();
        if (error || !data) return null;
        return {
          id: data.id,
          businessId: data.business_id,
          revokedAt: data.revoked_at,
          expiresAt: data.expires_at,
          scope: data.scope,
          rateLimitPerMin: data.rate_limit_per_min,
        };
      },
      recentUseCount: async (apiKeyId, sinceIso) => {
        const { count, error } = await admin
          .from("api_key_usage_log")
          .select("id", { count: "exact", head: true })
          .eq("api_key_id", apiKeyId)
          .gte("created_at", sinceIso);
        if (error) return 0;
        return count ?? 0;
      },
      logUse: async (apiKeyId, businessId, endpoint, status) => {
        await admin.from("api_key_usage_log").insert({
          api_key_id: apiKeyId,
          business_id: businessId,
          endpoint,
          method: req.method,
          status_code: status,
        });
        await admin.from("api_keys").update({ last_used_at: new Date().toISOString() }).eq("id", apiKeyId);
      },
      loadStock: async (businessId): Promise<StockSourceRow[]> => {
        const { data, error } = await admin
          .from("products")
          .select("id, name, image, quantity, quantity_reserved, price, updated_at, brand_id, brands:brand_id(id,name), archived_at")
          .eq("business_id", businessId);
        if (error) throw new ClubSourceError("stock_unavailable");
        const specs = await admin
          .from("product_tire_specs")
          .select("product_id, model_name, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating, extra_load, run_flat, acoustic_foam, oem_homologation, verification_state, verified_at, updated_at, wet_grip_class, fuel_efficiency_class, external_noise_db, external_noise_class, eu_label_applicability, eu_label_evidence, utqg_traction, utqg_temperature, utqg_treadwear, utqg_applicability, utqg_sidewall_evidence, performance_verification_state, performance_verified_at")
          .eq("business_id", businessId);
        if (specs.error) throw new ClubSourceError("stock_unavailable");
        const specByProduct = new Map<string, ClubSpecSource>();
        for (const spec of specs.data ?? []) {
          if (specByProduct.has(spec.product_id)) continue;
          specByProduct.set(spec.product_id, {
            verificationState: spec.verification_state,
            verifiedAt: spec.verified_at,
            updatedAt: spec.updated_at,
            modelName: spec.model_name,
            widthMm: spec.width_mm,
            aspectRatio: spec.aspect_ratio,
            rimInch: spec.rim_inch,
            construction: spec.construction,
            loadIndex: spec.load_index,
            speedRating: spec.speed_rating,
            extraLoad: spec.extra_load,
            runFlat: spec.run_flat,
            acousticFoam: spec.acoustic_foam,
            oemHomologation: spec.oem_homologation,
            performanceState: spec.performance_verification_state,
            performanceVerifiedAt: spec.performance_verified_at,
            wetGrip: spec.wet_grip_class,
            fuel: spec.fuel_efficiency_class,
            noiseDb: spec.external_noise_db,
            noiseClass: spec.external_noise_class,
            euApplicability: spec.eu_label_applicability,
            euEvidence: spec.eu_label_evidence,
            utqgTraction: spec.utqg_traction,
            utqgTemperature: spec.utqg_temperature,
            utqgTreadwear: spec.utqg_treadwear,
            utqgApplicability: spec.utqg_applicability,
            utqgEvidence: spec.utqg_sidewall_evidence,
          });
        }
        return (data ?? []).map((row) => {
          const brand = brandOf(row.brands as { id?: string; name?: string } | { id?: string; name?: string }[] | null);
          return {
            id: row.id,
            name: row.name,
            brandId: brand?.id ?? null,
            brandName: brand?.name ?? null,
            image: row.image,
            quantity: row.quantity,
            quantityReserved: row.quantity_reserved,
            sellingPrice: row.price,
            spec: specByProduct.get(row.id) ?? null,
            updatedAt: row.updated_at,
            archivedAt: row.archived_at,
          };
        });
      },
      loadIncoming: async (businessId): Promise<IncomingSourceRow[]> => {
        const purchase = await admin
          .from("purchase_order_lines")
          .select("id, purchase_order_id, product_id, brand, model, size_label, load_index, speed_rating, ordered_qty, received_qty, purchase_orders!inner(status, expected_on)")
          .eq("business_id", businessId);
        if (purchase.error) throw new ClubSourceError("incoming_unavailable");
        const imported = await admin
          .from("import_order_items")
          .select("id, import_order_id, product_id, product_description, model_name, size_label, manufacturer_name, brand_id, ordered_quantity, received_quantity, not_arriving_quantity, item_status, brands:brand_id(id,name), import_orders!inner(status, estimated_arrival_date)")
          .eq("business_id", businessId);
        if (imported.error) throw new ClubSourceError("incoming_unavailable");
        const purchaseRows: IncomingSourceRow[] = (purchase.data ?? []).map((row) => {
          const order = Array.isArray(row.purchase_orders) ? row.purchase_orders[0] : row.purchase_orders;
          return {
            sourceType: "purchase_order",
            sourceId: row.purchase_order_id,
            lineId: row.id,
            productId: row.product_id,
            documentStatus: order?.status ?? "",
            lineStatus: null,
            orderedQuantity: row.ordered_qty,
            receivedQuantity: row.received_qty,
            notArrivingQuantity: 0,
            name: row.model,
            brandId: null,
            brandName: null,
            storedBrand: row.brand,
            storedModel: row.model,
            storedSizeLabel: row.size_label,
            storedLoadIndex: row.load_index,
            storedSpeedRating: row.speed_rating,
            expectedOn: order?.expected_on ?? null,
            explicitLinkKey: null,
          };
        });
        const importRows: IncomingSourceRow[] = (imported.data ?? []).map((row) => {
          const order = Array.isArray(row.import_orders) ? row.import_orders[0] : row.import_orders;
          const brand = brandOf(row.brands as { id?: string; name?: string } | { id?: string; name?: string }[] | null);
          return {
            sourceType: "import_order",
            sourceId: row.import_order_id,
            lineId: row.id,
            productId: row.product_id,
            documentStatus: order?.status ?? "",
            lineStatus: row.item_status,
            orderedQuantity: row.ordered_quantity,
            receivedQuantity: row.received_quantity,
            notArrivingQuantity: row.not_arriving_quantity,
            name: row.product_description,
            brandId: brand?.id ?? null,
            brandName: brand?.name ?? null,
            storedBrand: row.manufacturer_name,
            storedModel: row.model_name,
            storedSizeLabel: row.size_label,
            storedLoadIndex: null,
            storedSpeedRating: null,
            expectedOn: order?.estimated_arrival_date ?? null,
            explicitLinkKey: null,
          };
        });
        return [...purchaseRows, ...importRows];
      },
      allocate: async (businessId, request) => {
        const { data, error } = await admin.rpc("club_allocate_inventory", {
          p_business_id: businessId,
          p_idempotency_key: request.idempotencyKey,
          p_product_id: request.productId,
          p_quantity: request.quantity,
          p_pool: request.pool,
          p_club_request_id: request.clubRequestId,
          p_spec: request.spec,
          p_agreed_package_total_ils: request.agreedPackageTotal,
        });
        if (error || !data || typeof data !== "object") return { status: "unknown" };
        return data as { status: "allocated" | "rejected" | "unknown"; reason?: string; allocation_id?: string; quantity?: number; agreed_package_total_ils?: number; replayed?: boolean };
      },
      release: async (businessId, allocationId, idempotencyKey) => {
        const { data, error } = await admin.rpc("club_release_inventory", {
          p_business_id: businessId,
          p_allocation_id: allocationId,
          p_idempotency_key: idempotencyKey,
        });
        if (error || !data || typeof data !== "object") return { status: "unknown" };
        return data as { status: "released" | "rejected" | "unknown"; reason?: string; allocation_id?: string; quantity?: number; replayed?: boolean };
      },
      markReady: async (businessId, allocationId, request) => {
        const { data, error } = await admin.rpc("club_mark_allocation_ready", {
          p_business_id: businessId,
          p_allocation_id: allocationId,
          p_idempotency_key: request.idempotencyKey,
          p_club_reservation_id: request.clubReservationId,
          p_agreed_package_total_agorot: request.agreedPackageTotalAgorot,
          p_deposit_received_agorot: request.depositReceivedAgorot,
          p_remaining_balance_agorot: request.remainingBalanceAgorot,
          p_appointment_id: request.appointmentId,
          p_appointment_starts_at: request.appointmentStartsAt,
          p_customer_display_name: request.customerDisplayName,
          p_vehicle_display: request.vehicleDisplay,
          p_product_display_name: request.productDisplayName,
        });
        if (error || !data || typeof data !== "object") return { status: "unknown" };
        return data as { status: "ready" | "rejected" | "unknown"; reason?: string; allocation_id?: string; club_reservation_id?: string; replayed?: boolean };
      },
      readAllocation: async (businessId, allocationId) => {
        const { data, error } = await admin.rpc("club_allocation_fulfillment_status", {
          p_business_id: businessId,
          p_allocation_id: allocationId,
        });
        if (error || !data || typeof data !== "object") return { status: "unknown" };
        return data as { status: string; reason?: string; allocation_id?: string };
      },
    },
  });
  if (result.status === 204) return new Response(null, { status: 204, headers: corsHeaders });
  return new Response(JSON.stringify(result.body), {
    status: result.status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
});
