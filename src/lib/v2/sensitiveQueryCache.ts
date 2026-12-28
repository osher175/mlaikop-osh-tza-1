import type { QueryClient } from '@tanstack/react-query';
import { managerSessionSnapshot } from '@/lib/v2/managerSession';

/** Exact query roots that hold purchase cost, quote price, or profit. */
export const SENSITIVE_QUERY_ROOTS = [
  'inventory-products-page',
  'v2-inventory-available',
  'catalog-completion-page',
  'products',
  'optimized_products',
  'reports',
  'reports_aggregate',
  'reports_aggregate_previous',
  'v2-reports-live',
  'v2-reports-live-prev',
  'insights',
  'year-over-year',
  'yoy',
  'dashboard',
  'dashboard-reports',
  'v2-dashboard-sales',
  'v2-dashboard-import',
  'v2-movement-journal',
  'v2-movement-money',
  'movements',
  'purchase-orders',
  'purchase',
  'procurement-requests',
  'import',
  'import-order',
  'import-order-items',
  'import-order-costs',
  'import-order-landed-cost',
  'import-order-cost-summary',
  'import-dashboard',
  'import-cost-adjustments',
  'import-receipt-lines',
  'supplier',
  'supplier-quotes',
  'supplier-return-products',
  'historical',
  'employee-sales-report',
  'v2-employee-attribution',
  'summary-stats',
  'bi-analytics',
  'bi-analytics-real',
] as const;

const SENSITIVE_QUERY_PREFIXES = [
  'inventory-products-page',
  'v2-inventory-available',
  'catalog-completion-page',
  'products',
  'reports',
  'reports_aggregate',
  'insights',
  'yoy',
  'dashboard',
  'movements',
  'purchase',
  'import',
  'supplier',
  'historical',
] as const;

export const IDENTIFIED_CACHE_GAPS = [
  'v2-movement-journal',
  'v2-movement-money',
  'employee-sales-report',
  'v2-employee-attribution',
  'year-over-year',
  'procurement-requests',
] as const;

export function isSensitiveQueryKey(queryKey: readonly unknown[]): boolean {
  const root = String(queryKey[0] ?? '');
  if ((SENSITIVE_QUERY_ROOTS as readonly string[]).includes(root)) return true;
  return SENSITIVE_QUERY_PREFIXES.some((prefix) => root.includes(prefix));
}

export function keepProtectedPayload<T>(payload: T, fallback: T): T {
  return managerSessionSnapshot().elevated ? payload : fallback;
}

export async function clearSensitiveQueryCache(queryClient: QueryClient): Promise<void> {
  const predicate = (query: { queryKey: readonly unknown[] }) => isSensitiveQueryKey(query.queryKey);
  await queryClient.cancelQueries({ predicate });
  queryClient.removeQueries({ predicate });
}
