/** Approved operational product fields. Cost, supplier pricing, and profit are excluded. */
export const OPERATIONAL_PRODUCT_FIELDS = [
  'id',
  'business_id',
  'name',
  'barcode',
  'quantity',
  'quantity_reserved',
  'price',
  'image',
  'location',
  'brand_id',
  'product_category_id',
  'archived_at',
  'created_at',
  'updated_at',
  'expiration_date',
  'product_categories',
  'product_thresholds',
] as const;

export const OPERATIONAL_PRODUCT_SELECT = [
  'id',
  'business_id',
  'name',
  'barcode',
  'quantity',
  'quantity_reserved',
  'price',
  'image',
  'location',
  'brand_id',
  'product_category_id',
  'archived_at',
  'created_at',
  'updated_at',
  'expiration_date',
  'product_categories(name)',
  'product_thresholds(low_stock_threshold)',
].join(', ');

const ALLOWED = new Set<string>(OPERATIONAL_PRODUCT_FIELDS);

export function projectOperationalProduct<T extends Record<string, unknown>>(row: T): T {
  const next: Record<string, unknown> = {};
  for (const key of ALLOWED) {
    if (key in row) next[key] = row[key];
  }
  return next as T;
}

export function projectOperationalProducts<T extends Record<string, unknown>>(rows: T[] | null | undefined): T[] {
  return (rows ?? []).map((row) => projectOperationalProduct(row));
}

export const SALE_PRICE_REQUIRED = 'יש להזין מחיר מכירה.';
export const MANAGER_REQUIRED_PRICE = SALE_PRICE_REQUIRED;
export const MANAGER_REQUIRED_COST = 'לא ניתן להשלים את המכירה. נדרשת כניסת מנהל.';
