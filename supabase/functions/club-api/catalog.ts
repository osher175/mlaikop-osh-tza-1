/**
 * Read-only club catalog rules.
 * physical_quantity is on-hand stock. available_to_reserve is quantity minus reserved units.
 * expected_on is a calendar date, not a timestamp and not a delivery promise.
 * tire_spec is the verified product_tire_specs fitment for that product.
 * An unverified, partial, or incomplete fitment stays null.
 * Performance ratings are included when their verification is partial or verified,
 * a confirmation stamp is stored, and each group meets its own confirmation rules.
 * Evidence flags stay internal and are never returned.
 * Logistics status has no planned value: its default is `ordered`.
 * commercial_status allows draft or confirmed, and its default is confirmed.
 * confirmed_at is not written by the current path, so neither column proves
 * that a supplier received the order. `ordered` rows stay included.
 * `received_pending_costs` is excluded because that status means the goods were received.
 * retail_unit_price is products.price: VAT-inclusive ILS, exact to the agora.
 * A missing, negative, or inexact value is unavailable. Cost is never substituted.
 */

export const CLUB_SCOPE = "club";
export const DEFAULT_PAGE_LIMIT = 100;
export const MAX_PAGE_LIMIT = 500;

export const PURCHASE_INCOMING_STATUSES = ["awaiting_receipt", "partially_received"] as const;
export const IMPORT_INCOMING_STATUSES = [
  "ordered",
  "preparing",
  "shipped",
  "in_transit",
  "arrived_israel",
  "customs_clearance",
  "receiving",
] as const;

export type SourceType = "purchase_order" | "import_order";

export interface ClubSpecSource {
  verificationState: string | null;
  verifiedAt: string | null;
  updatedAt: string | null;
  modelName: string | null;
  widthMm: number | string | null;
  aspectRatio: number | string | null;
  rimInch: number | string | null;
  construction: string | null;
  loadIndex: number | string | null;
  speedRating: string | null;
  extraLoad: boolean | null;
  runFlat: boolean | null;
  acousticFoam: boolean | null;
  oemHomologation: string | null;
  performanceState: string | null;
  performanceVerifiedAt: string | null;
  wetGrip: string | null;
  fuel: string | null;
  noiseDb: number | string | null;
  noiseClass: string | null;
  euApplicability: string | null;
  /** Internal confirmation gate. Never copied into the club response. */
  euEvidence: string | null;
  utqgTraction: string | null;
  utqgTemperature: string | null;
  utqgTreadwear: number | string | null;
  utqgApplicability: string | null;
  /** Internal confirmation gate. Never copied into the club response. */
  utqgEvidence: string | null;
}

export interface StockSourceRow {
  id: string;
  name: string | null;
  brandId: string | null;
  brandName: string | null;
  image: string | null;
  quantity: number | null;
  /** Held units. Missing reserved stock stays unavailable to reserve. */
  quantityReserved?: number | null;
  /** Catalog `products.price`. VAT-inclusive ILS. Not purchase cost. */
  sellingPrice: number | string | null;
  /** Verified catalog specification for this product. Null when none is stored. */
  spec: ClubSpecSource | null;
  updatedAt: string | null;
  archivedAt?: string | null;
}

/** Catalog unit price. Amount is an exact two-decimal ILS string. VAT is included. */
export interface RetailUnitPrice {
  amount: string | null;
  currency: "ILS";
  vat: "included";
  availability: "available" | "unavailable";
}

export const RETAIL_PRICE_CONTRACT = {
  currency: "ILS",
  vat: "included",
  representation: "decimal_string_2dp",
  unavailable: "amount_null",
} as const;

export const TIRE_SPEC_CONTRACT = {
  meaning: "verified_product_fitment",
  whenUnverified: "null",
  performanceWhenUnverified: "null",
  performanceWhenPartial: "resolved_groups_only",
} as const;

const EU_CLASS = new Set(["A", "B", "C", "D", "E"]);
const NOISE_CLASS = new Set(["A", "B", "C"]);
const TRACTION = new Set(["AA", "A", "B", "C"]);
const TEMPERATURE = new Set(["A", "B", "C"]);
const CONSTRUCTION = new Set(["R", "D", "B"]);

function exactNumber(value: number | string | null, scale: number): number | null {
  if (value === null || value === undefined) return null;
  const text = typeof value === "number" ? (Number.isFinite(value) ? String(value) : "") : value.trim();
  if (!/^\d+(?:\.\d+)?$/.test(text)) return null;
  const fraction = text.split(".")[1] ?? "";
  if (fraction.length > scale) return null;
  if (typeof value === "number" && Math.abs(Number(text) - value) > 0.001) return null;
  const numeric = Number(text);
  return Number.isFinite(numeric) ? numeric : null;
}

function integerIn(value: number | string | null, min: number, max: number): number | null {
  const numeric = exactNumber(value, 0);
  if (numeric === null || numeric < min || numeric > max) return null;
  return numeric;
}

function letter<T extends string>(value: string | null, allowed: Set<string>): T | null {
  const text = value?.trim() ?? "";
  return allowed.has(text) ? text as T : null;
}

function cleanText(value: string | null): string | null {
  const text = value?.trim() ?? "";
  return text ? text : null;
}

export interface ClubTirePerformance {
  verified_at: string | null;
  eu_label: {
    applicability: "applicable" | "not_applicable";
    wet_grip: "A" | "B" | "C" | "D" | "E" | null;
    fuel_efficiency: "A" | "B" | "C" | "D" | "E" | null;
    external_noise_db: number | null;
    external_noise_class: "A" | "B" | "C" | null;
  } | null;
  utqg: {
    applicability: "applicable" | "not_applicable";
    traction: "AA" | "A" | "B" | "C" | null;
    temperature: "A" | "B" | "C" | null;
    treadwear: number | null;
  } | null;
}

export interface ClubTireSpec {
  model: string | null;
  section_width_mm: number;
  aspect_ratio: number;
  rim_diameter_in: number;
  construction: "R" | "D" | "B";
  load_index: number;
  speed_rating: string;
  extra_load: boolean | null;
  run_flat: boolean | null;
  acoustic_foam: boolean | null;
  oem_homologation: string | null;
  verified_at: string | null;
  updated_at: string | null;
  performance: ClubTirePerformance | null;
}

/** A stored specification becomes public only when its fitment verification is complete. */
export function clubTireSpec(source: ClubSpecSource | null): ClubTireSpec | null {
  if (!source || source.verificationState !== "verified") return null;
  const width = integerIn(source.widthMm, 1, 999);
  const aspect = integerIn(source.aspectRatio, 1, 100);
  const rim = exactNumber(source.rimInch, 2);
  const construction = letter<"R" | "D" | "B">(source.construction, CONSTRUCTION);
  const load = integerIn(source.loadIndex, 1, 279);
  const speed = cleanText(source.speedRating);
  if (width === null || aspect === null || rim === null || rim <= 0 || rim >= 100 || !construction || load === null || !speed) {
    return null;
  }
  return {
    model: cleanText(source.modelName),
    section_width_mm: width,
    aspect_ratio: aspect,
    rim_diameter_in: rim,
    construction,
    load_index: load,
    speed_rating: speed,
    extra_load: source.extraLoad,
    run_flat: source.runFlat,
    acoustic_foam: source.acousticFoam,
    oem_homologation: cleanText(source.oemHomologation),
    verified_at: source.verifiedAt,
    updated_at: source.updatedAt,
    performance: clubPerformance(source),
  };
}

function stamped(value: string | null): string | null {
  const text = value?.trim() ?? "";
  return text ? text : null;
}

function ratingsEmpty(values: Array<string | number | null | undefined>): boolean {
  return values.every((value) => value == null || (typeof value === "string" && value.trim() === ""));
}

function resolvedEu(source: ClubSpecSource): ClubTirePerformance["eu_label"] {
  if (source.euApplicability === "not_applicable") {
    if (!ratingsEmpty([source.wetGrip, source.fuel, source.noiseDb, source.noiseClass])) return null;
    return {
      applicability: "not_applicable",
      wet_grip: null,
      fuel_efficiency: null,
      external_noise_db: null,
      external_noise_class: null,
    };
  }
  if (source.euApplicability !== "applicable" || source.euEvidence !== "label") return null;
  const wet = letter<"A" | "B" | "C" | "D" | "E">(source.wetGrip, EU_CLASS);
  const fuel = letter<"A" | "B" | "C" | "D" | "E">(source.fuel, EU_CLASS);
  const noise = integerIn(source.noiseDb, 50, 99);
  const noiseClass = letter<"A" | "B" | "C">(source.noiseClass, NOISE_CLASS);
  if (!wet || !fuel || noise === null || !noiseClass) return null;
  return {
    applicability: "applicable",
    wet_grip: wet,
    fuel_efficiency: fuel,
    external_noise_db: noise,
    external_noise_class: noiseClass,
  };
}

function resolvedUtqg(source: ClubSpecSource): ClubTirePerformance["utqg"] {
  if (source.utqgApplicability === "not_applicable") {
    if (!ratingsEmpty([source.utqgTraction, source.utqgTemperature, source.utqgTreadwear])) return null;
    return { applicability: "not_applicable", traction: null, temperature: null, treadwear: null };
  }
  if (source.utqgApplicability !== "applicable" || source.utqgEvidence !== "sidewall") return null;
  const traction = letter<"AA" | "A" | "B" | "C">(source.utqgTraction, TRACTION);
  const temperature = letter<"A" | "B" | "C">(source.utqgTemperature, TEMPERATURE);
  const treadwear = integerIn(source.utqgTreadwear, 1, 1000);
  if (!traction || !temperature || treadwear === null) return null;
  return { applicability: "applicable", traction, temperature, treadwear };
}

function clubPerformance(source: ClubSpecSource): ClubTirePerformance | null {
  if (source.performanceState !== "partial" && source.performanceState !== "verified") return null;
  const verifiedAt = stamped(source.performanceVerifiedAt);
  if (!verifiedAt) return null;
  const euLabel = resolvedEu(source);
  const utqg = resolvedUtqg(source);
  if (!euLabel && !utqg) return null;
  return { verified_at: verifiedAt, eu_label: euLabel, utqg };
}

const RETAIL_PRICE_TEXT = /^(\d{1,8})(?:\.(\d{1,2}))?$/;

/** A missing, negative, or inexact value stays unavailable. Nothing is rounded into a price. */
export function retailUnitPrice(value: number | string | null | undefined): RetailUnitPrice {
  const unavailable: RetailUnitPrice = {
    amount: null,
    currency: "ILS",
    vat: "included",
    availability: "unavailable",
  };
  if (value === null || value === undefined) return unavailable;
  const text = typeof value === "number" ? (Number.isFinite(value) ? value.toFixed(2) : "") : value.trim();
  if (typeof value === "number" && Math.abs(Number(text) - value) > 0.001) return unavailable;
  const match = RETAIL_PRICE_TEXT.exec(text);
  if (!match) return unavailable;
  const whole = String(Number(match[1]));
  if (!/^\d{1,8}$/.test(whole)) return unavailable;
  return {
    amount: `${whole}.${(match[2] ?? "").padEnd(2, "0")}`,
    currency: "ILS",
    vat: "included",
    availability: "available",
  };
}

export interface InStockProduct {
  product_id: string;
  name: string;
  brand: { id: string; name: string } | null;
  image: string | null;
  tire_spec: ClubTireSpec | null;
  tire_spec_verified: boolean;
  physical_quantity: number;
  available_to_reserve: number | null;
  available_to_reserve_meaning: "reservable_now";
  updated_at: string | null;
  quantity_meaning: "physical_on_hand";
  retail_unit_price: RetailUnitPrice;
}

export interface IncomingSourceRow {
  sourceType: SourceType;
  sourceId: string;
  lineId: string;
  productId: string | null;
  documentStatus: string;
  lineStatus: string | null;
  orderedQuantity: number;
  receivedQuantity: number;
  notArrivingQuantity: number;
  name: string | null;
  brandId: string | null;
  brandName: string | null;
  storedBrand: string | null;
  storedModel: string | null;
  storedSizeLabel: string | null;
  storedLoadIndex: string | null;
  storedSpeedRating: string | null;
  expectedOn: string | null;
  /** Set only from an explicit stored link. Names and dates never fill this. */
  explicitLinkKey: string | null;
}

export interface ShipmentIdentity {
  source_type: SourceType;
  source_id: string;
  line_id: string;
}

export interface IncomingItem extends ShipmentIdentity {
  product_id: string | null;
  name: string | null;
  brand: { id: string; name: string } | null;
  stored_item: {
    brand: string | null;
    model: string | null;
    size_label: string | null;
    load_index: string | null;
    speed_rating: string | null;
  };
  tire_spec: null;
  tire_spec_verified: false;
  remaining_quantity: number;
  expected_on: string | null;
  expected_on_passed: boolean | null;
  expected_on_kind: "date";
  same_shipment_as: ShipmentIdentity[];
}

const DATE_ONLY = /^\d{4}-\d{2}-\d{2}$/;

export function jerusalemDate(now: Date): string {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "Asia/Jerusalem",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(now);
  const value = (type: string) => parts.find((part) => part.type === type)?.value ?? "";
  return `${value("year")}-${value("month")}-${value("day")}`;
}

export function pageLimit(raw: string | null): number {
  const parsed = Number(raw);
  if (!Number.isInteger(parsed) || parsed < 1) return DEFAULT_PAGE_LIMIT;
  return Math.min(MAX_PAGE_LIMIT, parsed);
}

export function availableToReserve(row: StockSourceRow, specVerified: boolean): number | null {
  if (!specVerified) return null;
  if (!Number.isInteger(row.quantity) || (row.quantity as number) < 0) return null;
  if (!Number.isInteger(row.quantityReserved) || (row.quantityReserved as number) < 0) return null;
  return Math.max(0, (row.quantity as number) - (row.quantityReserved as number));
}

export function selectInStock(rows: StockSourceRow[]): InStockProduct[] {
  return rows
    .filter((row) => row.id && row.name && !row.archivedAt && Number.isInteger(row.quantity) && (row.quantity as number) > 0)
    .map((row) => {
      const tireSpec = clubTireSpec(row.spec);
      return {
      product_id: row.id,
      name: row.name as string,
      brand: row.brandId && row.brandName ? { id: row.brandId, name: row.brandName } : null,
      image: row.image?.trim() ? row.image : null,
      tire_spec: tireSpec,
      tire_spec_verified: tireSpec !== null,
      physical_quantity: row.quantity as number,
      available_to_reserve: availableToReserve(row, tireSpec !== null),
      available_to_reserve_meaning: "reservable_now" as const,
      updated_at: row.updatedAt,
      quantity_meaning: "physical_on_hand" as const,
      retail_unit_price: retailUnitPrice(row.sellingPrice),
    };
    })
    .sort((left, right) => left.product_id.localeCompare(right.product_id));
}

export function remainingQuantity(row: IncomingSourceRow): number {
  const base = [row.orderedQuantity, row.receivedQuantity, row.notArrivingQuantity];
  if (!base.every((value) => Number.isInteger(value) && value >= 0)) return 0;
  const withheld = row.sourceType === "import_order" ? row.notArrivingQuantity : 0;
  return Math.max(0, row.orderedQuantity - row.receivedQuantity - withheld);
}

export function incomingEligible(row: IncomingSourceRow): boolean {
  if (row.sourceType === "purchase_order") {
    return (PURCHASE_INCOMING_STATUSES as readonly string[]).includes(row.documentStatus);
  }
  if (!(IMPORT_INCOMING_STATUSES as readonly string[]).includes(row.documentStatus)) return false;
  if (row.lineStatus === "cancelled" || row.lineStatus === "received") return false;
  return true;
}

function storedDate(value: string | null): string | null {
  if (!value) return null;
  const day = value.slice(0, 10);
  if (!DATE_ONLY.test(day)) return null;
  if (value.length !== 10 && value[10] !== "T") return null;
  return day;
}

function toIncomingItem(row: IncomingSourceRow, today: string, sameShipmentAs: ShipmentIdentity[]): IncomingItem {
  const expectedOn = storedDate(row.expectedOn);
  return {
    source_type: row.sourceType,
    source_id: row.sourceId,
    line_id: row.lineId,
    product_id: row.productId,
    name: row.name,
    brand: row.brandId && row.brandName ? { id: row.brandId, name: row.brandName } : null,
    stored_item: {
      brand: row.storedBrand,
      model: row.storedModel,
      size_label: row.storedSizeLabel,
      load_index: row.storedLoadIndex,
      speed_rating: row.storedSpeedRating,
    },
    tire_spec: null,
    tire_spec_verified: false,
    remaining_quantity: remainingQuantity(row),
    expected_on: expectedOn,
    expected_on_passed: expectedOn ? expectedOn < today : null,
    expected_on_kind: "date",
    same_shipment_as: sameShipmentAs,
  };
}

export function incomingCursor(item: Pick<IncomingItem, "source_type" | "line_id">): string {
  return `${item.source_type}:${item.line_id}`;
}

export function selectIncoming(rows: IncomingSourceRow[], today: string): IncomingItem[] {
  const eligible = rows.filter((row) => incomingEligible(row) && remainingQuantity(row) > 0 && row.lineId && row.sourceId);
  const groups = new Map<string, IncomingSourceRow[]>();
  const singles: IncomingSourceRow[] = [];
  for (const row of eligible) {
    if (!row.explicitLinkKey) {
      singles.push(row);
      continue;
    }
    const group = groups.get(row.explicitLinkKey) ?? [];
    group.push(row);
    groups.set(row.explicitLinkKey, group);
  }
  const items = singles.map((row) => toIncomingItem(row, today, []));
  for (const group of groups.values()) {
    const ordered = [...group].sort((left, right) => incomingCursor({
      source_type: left.sourceType,
      line_id: left.lineId,
    }).localeCompare(incomingCursor({ source_type: right.sourceType, line_id: right.lineId })));
    const [kept, ...rest] = ordered;
    items.push(toIncomingItem(kept, today, rest.map((row) => ({
      source_type: row.sourceType,
      source_id: row.sourceId,
      line_id: row.lineId,
    }))));
  }
  return items.sort((left, right) => incomingCursor(left).localeCompare(incomingCursor(right)));
}

export function pageItems<T>(items: T[], after: string | null, limit: number, cursorOf: (item: T) => string): {
  cursorFound: boolean;
  data: T[];
  next_after: string | null;
} {
  if (after && !items.some((item) => cursorOf(item) === after)) {
    return { cursorFound: false, data: [], next_after: null };
  }
  const start = after ? items.findIndex((item) => cursorOf(item) === after) + 1 : 0;
  const slice = items.slice(start, start + limit);
  const last = slice.at(-1);
  const nextIndex = start + slice.length;
  return {
    cursorFound: true,
    data: slice,
    next_after: last && nextIndex < items.length ? cursorOf(last) : null,
  };
}
