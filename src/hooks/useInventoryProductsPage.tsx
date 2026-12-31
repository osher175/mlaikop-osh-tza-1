import { useQuery, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useBusinessAccess } from './useBusinessAccess';
import { useAuth } from './useAuth';
import type { Database } from '@/integrations/supabase/types';
import { canKeepPlaceholder, inventoryRpcSearchPlan, searchIdentity } from '@/lib/v2/inventorySearch';
import { managerSessionSnapshot } from '@/lib/v2/managerSession';
import { OPERATIONAL_PRODUCT_SELECT, projectOperationalProducts } from '@/lib/v2/operationalCatalog';

export type InventoryProduct = Database['public']['Tables']['products']['Row'] & {
  product_categories?: { name: string } | null;
  suppliers?: { name: string } | null;
  product_thresholds?: { low_stock_threshold: number } | null;
  quantity_reserved?: number | null;
};

export type StockFilter = 'all' | 'inStock' | 'lowStock' | 'outOfStock';

interface PageResult {
  items: InventoryProduct[];
  total: number;
}

// The inventory screen already loads this page size successfully. A single
// 1,000-row response includes every product column, including image, and is
// the export request that fails while the visible page keeps working.
const EXPORT_BATCH = 20;

const fetchInventoryRpc = async (
  businessId: string,
  search: string,
  stockFilter: StockFilter,
  limit: number,
  offset: number,
  signal?: AbortSignal,
): Promise<PageResult> => {
  const plan = inventoryRpcSearchPlan(search);
  const elevated = managerSessionSnapshot().elevated;
  const rpcName = elevated ? 'inventory_products_page' : 'operational_inventory_products_page';
  let request = plan.mode === 'equivalent'
    ? supabase.rpc(rpcName as never, {
      p_business_id: businessId,
      p_search: plan.search,
      p_stock_filter: stockFilter,
      p_limit: limit,
      p_offset: offset,
      p_search_terms: plan.terms,
    } as never)
    : supabase.rpc(rpcName as never, {
      p_business_id: businessId,
      p_search: plan.search || null,
      p_stock_filter: stockFilter,
      p_limit: limit,
      p_offset: offset,
    } as never);
  if (signal) request = request.abortSignal(signal);
  const { data, error } = await request;

  if (error && !elevated && (error.code === 'PGRST202' || /operational_inventory_products_page/i.test(error.message ?? ''))) {
    let query = supabase.from('products').select(OPERATIONAL_PRODUCT_SELECT, { count: 'exact' }).eq('business_id', businessId).is('archived_at', null);
    if (stockFilter === 'inStock') query = query.gt('quantity', 0);
    if (stockFilter === 'outOfStock') query = query.lte('quantity', 0);
    const terms = (plan.mode === 'equivalent' ? plan.terms : [plan.search]).map((term) => term.replace(/[%_,]/g, '')).filter(Boolean);
    if (terms.length) query = query.or(terms.flatMap((term) => [`name.ilike.%${term}%`, `barcode.ilike.%${term}%`, `location.ilike.%${term}%`]).join(','));
    if (signal) query = query.abortSignal(signal);
    const fallback = await query.order('created_at', { ascending: false }).range(offset, offset + limit - 1);
    if (fallback.error) throw fallback.error;
    return {
      items: projectOperationalProducts((fallback.data ?? []) as Record<string, unknown>[]) as InventoryProduct[],
      total: fallback.count ?? 0,
    };
  }
  if (error) throw error;

  const payload = (data ?? {}) as { items?: InventoryProduct[]; total?: number };
  const items = elevated ? (payload.items ?? []) : projectOperationalProducts(payload.items as Record<string, unknown>[] | undefined) as InventoryProduct[];
  return {
    items,
    total: Number(payload.total ?? 0),
  };
};

export const fetchInventoryPage = async (
  businessId: string,
  search: string,
  stockFilter: StockFilter,
  limit: number,
  offset: number,
  signal?: AbortSignal,
): Promise<PageResult> => fetchInventoryRpc(businessId, search, stockFilter, limit, offset, signal);

/**
 * Phase A5.1 — bounded, server-side paginated product list.
 * Search / stock filtering / ordering all happen in Postgres, so the browser
 * never loads the full catalog and PostgREST's 1,000-row cap can't truncate.
 */
export const useInventoryProductsPage = (
  search: string,
  stockFilter: StockFilter,
  page: number,
  pageSize: number
) => {
  const { user } = useAuth();
  const { businessContext } = useBusinessAccess();
  const businessId = businessContext?.business_id;

  const searchKey = searchIdentity(search);
  const query = useQuery({
    queryKey: ['inventory-products-page', businessId, searchKey, stockFilter, page, pageSize, managerSessionSnapshot().elevated],
    queryFn: async ({ signal }) => {
      if (!businessId) return { items: [], total: 0 } as PageResult;
      return fetchInventoryPage(businessId, search.trim(), stockFilter, pageSize, (page - 1) * pageSize, signal);
    },
    enabled: !!user?.id && !!businessId,
    staleTime: 60 * 1000,
    gcTime: 5 * 60 * 1000,
    placeholderData: (previousData, previousQuery) => {
      const previousKey = previousQuery?.queryKey;
      if (!previousKey) return undefined;
      return canKeepPlaceholder(
        { search: String(previousKey[2] ?? ''), stockFilter: String(previousKey[3] ?? ''), pageSize: Number(previousKey[5] ?? 0) },
        { search: searchKey, stockFilter, pageSize },
      ) ? previousData : undefined;
    },
    refetchOnWindowFocus: false,
  });

  return {
    products: query.data?.items ?? [],
    total: query.data?.total ?? 0,
    isLoading: query.isLoading,
    isFetching: query.isFetching,
    isPlaceholderData: query.isPlaceholderData,
    error: query.error,
    refetch: query.refetch,
  };
};

/** Global counters computed in the database over the whole tenant catalog. */
export const useInventoryStockCounts = () => {
  const { businessContext } = useBusinessAccess();
  const businessId = businessContext?.business_id;

  const query = useQuery({
    queryKey: ['inventory-stock-counts', businessId],
    queryFn: async () => {
      if (!businessId) return { total: 0, inStock: 0, lowStock: 0, outOfStock: 0, totalUnits: 0 };
      const { data, error } = await supabase.rpc('inventory_stock_counts', {
        p_business_id: businessId,
      });
      if (error) throw error;
      const v = (data ?? {}) as Record<string, number>;
      return {
        total: Number(v.total ?? 0),
        inStock: Number(v.inStock ?? 0),
        lowStock: Number(v.lowStock ?? 0),
        outOfStock: Number(v.outOfStock ?? 0),
        totalUnits: Number(v.totalUnits ?? 0),
      };
    },
    enabled: !!businessId,
    staleTime: 60 * 1000,
    refetchOnWindowFocus: false,
  });

  return {
    counts: query.data ?? { total: 0, inStock: 0, lowStock: 0, outOfStock: 0, totalUnits: 0 },
    isLoading: query.isLoading,
    refetch: query.refetch,
  };
};

/**
 * Fetches every product matching the current filters, in bounded batches.
 * Used by the Excel export so it never depends on one unbounded query.
 */
export const fetchAllMatchingProducts = async (
  businessId: string,
  search: string,
  stockFilter: StockFilter
): Promise<InventoryProduct[]> => {
  const all: InventoryProduct[] = [];
  let offset = 0;

  // Same ceiling as the previous 1,000-row batches: 100,000 products.
  for (let i = 0; i < Math.ceil(100_000 / EXPORT_BATCH); i++) {
    const { items, total } = await fetchInventoryPage(
      businessId,
      search,
      stockFilter,
      EXPORT_BATCH,
      offset
    );
    all.push(...items);
    offset += EXPORT_BATCH;
    if (items.length < EXPORT_BATCH || all.length >= total) break;
  }

  return all;
};

/** Invalidate every product-scale query after a mutation. */
export const useInvalidateInventory = () => {
  const queryClient = useQueryClient();
  return () => {
    queryClient.invalidateQueries({ queryKey: ['inventory-products-page'] });
    queryClient.invalidateQueries({ queryKey: ['inventory-stock-counts'] });
    queryClient.invalidateQueries({ queryKey: ['products'] });
  };
};
