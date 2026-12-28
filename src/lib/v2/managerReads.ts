import { supabase } from '@/integrations/supabase/client';
import { managerSessionSnapshot } from '@/lib/v2/managerSession';

type CostRow = { id: string; cost: number | null };
type ActionFinancials = {
  id: string;
  cost_snapshot_ils: number | null;
  purchase_unit_ils: number | null;
  purchase_total_ils: number | null;
};
type SaleLineCost = { id: string; unit_cost_ils: number | null; line_cost_ex_vat_ils: number | null };
type ImportItemCost = {
  id: string;
  supplier_unit_cost: number | null;
  expected_unit_cost_ils: number | null;
  local_alternative_unit_cost_ils: number | null;
};
type QuotePrice = { id: string; price_per_unit: number | null };

const elevatedBusiness = (businessId: string | null | undefined) => {
  const snapshot = managerSessionSnapshot();
  return snapshot.elevated && snapshot.businessId === businessId ? businessId : null;
};

async function rpcRows<T>(name: string, args: Record<string, unknown>): Promise<T[]> {
  const { data, error } = await supabase.rpc(name as never, args as never);
  if (error) throw error;
  return (data ?? []) as T[];
}

export async function attachManagerProductCosts<T extends { id: string }>(
  businessId: string | null | undefined,
  rows: T[],
): Promise<Array<T & { cost: number | null }>> {
  const scoped = elevatedBusiness(businessId);
  if (!scoped || rows.length === 0) return rows.map((row) => ({ ...row, cost: null }));
  const costs = await rpcRows<CostRow>('manager_product_costs', {
    p_business_id: scoped,
    p_ids: rows.map((row) => row.id),
  });
  if (!elevatedBusiness(businessId)) return rows.map((row) => ({ ...row, cost: null }));
  const byId = new Map(costs.map((row) => [row.id, row.cost]));
  return rows.map((row) => ({ ...row, cost: byId.has(row.id) ? byId.get(row.id) ?? null : null }));
}

export async function attachManagerActionFinancials<T extends { id: string }>(
  businessId: string | null | undefined,
  rows: T[],
): Promise<Array<T & ActionFinancials>> {
  const scoped = elevatedBusiness(businessId);
  const empty = (row: T): T & ActionFinancials => ({
    ...row,
    cost_snapshot_ils: null,
    purchase_unit_ils: null,
    purchase_total_ils: null,
  });
  if (!scoped || rows.length === 0) return rows.map(empty);
  const financials = await rpcRows<ActionFinancials>('manager_action_financials', {
    p_business_id: scoped,
    p_ids: rows.map((row) => row.id),
  });
  if (!elevatedBusiness(businessId)) return rows.map(empty);
  const byId = new Map(financials.map((row) => [row.id, row]));
  return rows.map((row) => ({ ...empty(row), ...(byId.get(row.id) ?? {}) }));
}

export async function attachManagerSaleLineCosts<T extends { id: string }>(
  businessId: string | null | undefined,
  rows: T[],
): Promise<Array<T & SaleLineCost>> {
  const scoped = elevatedBusiness(businessId);
  const empty = (row: T): T & SaleLineCost => ({ ...row, unit_cost_ils: null, line_cost_ex_vat_ils: null });
  if (!scoped || rows.length === 0) return rows.map(empty);
  const costs = await rpcRows<SaleLineCost>('manager_sale_line_costs', {
    p_business_id: scoped,
    p_ids: rows.map((row) => row.id),
  });
  if (!elevatedBusiness(businessId)) return rows.map(empty);
  const byId = new Map(costs.map((row) => [row.id, row]));
  return rows.map((row) => ({ ...empty(row), ...(byId.get(row.id) ?? {}) }));
}

export async function attachManagerImportItemCosts<T extends { id: string }>(
  businessId: string | null | undefined,
  rows: T[],
): Promise<Array<T & ImportItemCost>> {
  const scoped = elevatedBusiness(businessId);
  const empty = (row: T): T & ImportItemCost => ({
    ...row,
    supplier_unit_cost: null,
    expected_unit_cost_ils: null,
    local_alternative_unit_cost_ils: null,
  });
  if (!scoped || rows.length === 0) return rows.map(empty);
  const costs = await rpcRows<ImportItemCost>('manager_import_item_costs', {
    p_business_id: scoped,
    p_ids: rows.map((row) => row.id),
  });
  if (!elevatedBusiness(businessId)) return rows.map(empty);
  const byId = new Map(costs.map((row) => [row.id, row]));
  return rows.map((row) => ({ ...empty(row), ...(byId.get(row.id) ?? {}) }));
}

export async function attachManagerQuotePrices<T extends { id: string }>(
  businessId: string | null | undefined,
  rows: T[],
): Promise<Array<T & QuotePrice>> {
  const scoped = elevatedBusiness(businessId);
  if (!scoped || rows.length === 0) return rows.map((row) => ({ ...row, price_per_unit: null }));
  const prices = await rpcRows<QuotePrice>('manager_quote_prices', {
    p_business_id: scoped,
    p_ids: rows.map((row) => row.id),
  });
  if (!elevatedBusiness(businessId)) return rows.map((row) => ({ ...row, price_per_unit: null }));
  const byId = new Map(prices.map((row) => [row.id, row.price_per_unit]));
  return rows.map((row) => ({ ...row, price_per_unit: byId.has(row.id) ? byId.get(row.id) ?? null : null }));
}

export async function loadManagerCycleProfit(businessId: string | null | undefined): Promise<number | null> {
  const scoped = elevatedBusiness(businessId);
  if (!scoped) return null;
  const rows = await rpcRows<{ profit: number | null }>('manager_latest_cycle_profit', { p_business_id: scoped });
  if (!elevatedBusiness(businessId)) return null;
  return rows[0]?.profit ?? null;
}
