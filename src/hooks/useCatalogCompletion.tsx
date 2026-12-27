import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { listBusinessSpecs } from '@/lib/catalog/tireCatalogApi';
import {
  emptySpec,
  matchesCatalogFilter,
  stockMatches,
  type CatalogFilter,
  type SpecDraft,
} from '@/lib/catalog/tireCatalog';
import type { InventoryProduct, StockFilter } from '@/hooks/useInventoryProductsPage';
import { productMatchesSearch, searchIdentity } from '@/lib/v2/inventorySearch';
import { OPERATIONAL_PRODUCT_SELECT, projectOperationalProducts } from '@/lib/v2/operationalCatalog';
import { attachManagerProductCosts } from '@/lib/v2/managerReads';
import { managerSessionSnapshot } from '@/lib/v2/managerSession';

const summaryDraft = (row: Awaited<ReturnType<typeof listBusinessSpecs>>[number]): SpecDraft => ({
  ...emptySpec(),
  widthMm: row.width_mm,
  aspectRatio: row.aspect_ratio,
  rimInch: row.rim_inch,
  construction: row.construction === 'R' || row.construction === 'D' || row.construction === 'B' ? row.construction : null,
  loadIndex: row.load_index,
  speedRating: row.speed_rating,
  verificationState: row.verification_state === 'verified' || row.verification_state === 'partial' ? row.verification_state : 'unverified',
  euApplicability: row.eu_label_applicability === 'applicable' || row.eu_label_applicability === 'not_applicable' ? row.eu_label_applicability : 'unknown',
  utqgApplicability: row.utqg_applicability === 'applicable' || row.utqg_applicability === 'not_applicable' ? row.utqg_applicability : 'unknown',
  wetGrip: row.wet_grip_class,
  fuel: row.fuel_efficiency_class,
  noiseDb: row.external_noise_db,
  noiseClass: row.external_noise_class,
  utqgTraction: row.utqg_traction,
  utqgTemperature: row.utqg_temperature,
  utqgTreadwear: row.utqg_treadwear,
  performanceState: row.performance_verification_state === 'verified' || row.performance_verification_state === 'partial' ? row.performance_verification_state : 'unverified',
});

export const useCatalogCompletion = (
  businessId: string | null,
  search: string,
  stock: StockFilter,
  filter: CatalogFilter,
  page: number,
  pageSize: number,
) => {
  const specs = useQuery({
    queryKey: ['catalog-completion-specs', businessId, filter],
    enabled: !!businessId && filter !== 'none',
    queryFn: async () => {
      const rows = await listBusinessSpecs(businessId!);
      return rows.filter((row) => matchesCatalogFilter(summaryDraft(row), filter)).map((row) => row.product_id);
    },
  });

  const pageQuery = useQuery({
    queryKey: ['catalog-completion-page', businessId, specs.data, searchIdentity(search), stock, page, pageSize],
    enabled: filter !== 'none' && !!businessId && !!specs.data,
    queryFn: async ({ signal }) => {
      const ids = specs.data ?? [];
      if (ids.length === 0) return { items: [] as InventoryProduct[], total: 0 };
      const rows: InventoryProduct[] = [];
      for (let index = 0; index < ids.length; index += 100) {
        let request = supabase
          .from('products')
          .select(OPERATIONAL_PRODUCT_SELECT)
          .eq('business_id', businessId!)
          .is('archived_at', null)
          .in('id', ids.slice(index, index + 100));
        if (signal) request = request.abortSignal(signal);
        const { data, error } = await request;
        if (error) throw error;
        rows.push(...(projectOperationalProducts((data ?? []) as Record<string, unknown>[]) as InventoryProduct[]));
      }
      const matched = rows.filter((product) => {
        const threshold = product.product_thresholds?.low_stock_threshold ?? 5;
        return productMatchesSearch(product, search) && stockMatches(product.quantity, threshold, stock);
      }).sort((left, right) => (right.created_at ?? '').localeCompare(left.created_at ?? '') || right.id.localeCompare(left.id));
      const start = (page - 1) * pageSize;
      const pageItems = matched.slice(start, start + pageSize);
      const items = managerSessionSnapshot().elevated
        ? await attachManagerProductCosts(businessId, pageItems) as InventoryProduct[]
        : pageItems;
      return { items, total: matched.length };
    },
  });

  return {
    active: filter !== 'none',
    products: pageQuery.data?.items ?? [],
    total: pageQuery.data?.total ?? 0,
    isLoading: specs.isLoading || pageQuery.isLoading,
    isFetching: specs.isFetching || pageQuery.isFetching,
    error: specs.error ?? pageQuery.error,
    refetch: async () => {
      await specs.refetch();
      await pageQuery.refetch();
    },
  };
};
