
import React, { useRef, useState } from 'react';
import { useV2UiEnabled } from '@/lib/v2/uiFlag';
import { InventoryV2 } from '@/components/v2/inventory/InventoryV2';
import { MainLayout } from '@/components/layout/MainLayout';
import { Button } from '@/components/ui/button';
import { Package, Loader2 } from 'lucide-react';
import { EditProductDialog } from '@/components/inventory/EditProductDialog';
import { DeleteProductDialog } from '@/components/inventory/DeleteProductDialog';
import { ProductArchivePanel } from '@/components/inventory/ProductArchivePanel';
import { ProductImageViewer } from '@/components/inventory/ProductImageViewer';
import { ExpirationAlertsPanel } from '@/components/inventory/ExpirationAlertsPanel';
import { InventoryHeader } from '@/components/inventory/InventoryHeader';
import { InventoryStats } from '@/components/inventory/InventoryStats';
import { MobileSearchBar } from '@/components/inventory/MobileSearchBar';
import { InventoryTable } from '@/components/inventory/InventoryTable';
import { UndoActionBanner } from '@/components/inventory/UndoActionBanner';
import { useInventoryProductsPage, useInventoryStockCounts, type StockFilter } from '@/hooks/useInventoryProductsPage';
import { useCatalogCompletion } from '@/hooks/useCatalogCompletion';
import type { CatalogFilter } from '@/lib/catalog/tireCatalog';
import { useBusinessAccess } from '@/hooks/useBusinessAccess';
import { useManagerMode } from '@/hooks/useManagerMode';
import { useNavigate } from 'react-router-dom';
import { useDebounce } from '@/hooks/use-debounce';
import { SEARCH_DEBOUNCE_MS, searchInputPending } from '@/lib/v2/inventorySearch';
import type { Database } from '@/integrations/supabase/types';

// Use the database type directly - this matches what useProducts returns
type Product = Database['public']['Tables']['products']['Row'] & {
  product_categories?: { name: string } | null;
  product_thresholds?: { low_stock_threshold: number } | null;
};

const LegacyInventory: React.FC = () => {
  const PAGE_SIZE = 50;

  const [searchTerm, setSearchTerm] = useState('');
  const [editingProduct, setEditingProduct] = useState<Product | null>(null);
  const [deletingProduct, setDeletingProduct] = useState<Product | null>(null);
  const [viewingProductImage, setViewingProductImage] = useState<Product | null>(null);
  const [activeStockFilter, setActiveStockFilter] = useState<StockFilter>('all');
  const [page, setPage] = useState(1);
  const [catalog, setCatalog] = useState<'active' | 'archive'>('active');
  const [specFilter, setSpecFilter] = useState<CatalogFilter>('none');
  const pendingFirst = useRef(false);
  const navigate = useNavigate();

  // Keep typing instant while the server-side query runs debounced
  const debouncedSearchTerm = useDebounce(searchTerm, SEARCH_DEBOUNCE_MS);
  const searchPending = searchInputPending(searchTerm, debouncedSearchTerm);

  const { businessContext, isLoading: businessLoading } = useBusinessAccess();
  const { elevated } = useManagerMode();

  // Phase A5.1 — bounded server-side page (search + filter + ordering in Postgres)
  const {
    products,
    total: matchingCount,
    isLoading: productsLoading,
    isFetching,
    refetch,
  } = useInventoryProductsPage(debouncedSearchTerm, activeStockFilter, page, PAGE_SIZE);
  const completion = useCatalogCompletion(
    businessContext?.business_id ?? null,
    debouncedSearchTerm,
    activeStockFilter,
    specFilter,
    page,
    PAGE_SIZE,
  );
  const shownProducts = specFilter === 'none' ? products : completion.products;
  const shownTotal = specFilter === 'none' ? matchingCount : completion.total;

  // Global counters over the whole catalog (never derived from the loaded page)
  const { counts, refetch: refetchCounts } = useInventoryStockCounts();

  // Reset to the first page whenever the query changes
  React.useEffect(() => {
    setPage(1);
  }, [debouncedSearchTerm, activeStockFilter, specFilter]);

  React.useEffect(() => {
    if (pendingFirst.current && shownProducts[0]) {
      pendingFirst.current = false;
      setEditingProduct(shownProducts[0] as Product);
    }
  }, [shownProducts, page]);

  const handleProductUpdated = React.useCallback(() => {
    refetch();
    refetchCounts();
    void completion.refetch();
  }, [refetch, refetchCounts, completion]);

  const handleProductDeleted = React.useCallback(() => {
    refetch();
    refetchCounts();
  }, [refetch, refetchCounts]);

  const totalPages = Math.max(1, Math.ceil(shownTotal / PAGE_SIZE));
  const { inStock, lowStock, outOfStock, totalUnits, total: totalProducts } = counts;


  // Only block render when we have no data at all. Otherwise show cached data while refetching.
  if ((businessLoading || productsLoading) && products.length === 0 && page === 1 && !debouncedSearchTerm) {
    return (
      <MainLayout>
        <div className="flex items-center justify-center min-h-[50vh]">
          <Loader2 className="h-8 w-8 animate-spin" />
        </div>
      </MainLayout>
    );
  }

  if (!businessContext) {
    return (
      <MainLayout>
        <div className="text-center py-12" dir="rtl">
          <Package className="h-16 w-16 text-gray-400 mx-auto mb-4" />
          <h2 className="text-xl font-semibold text-gray-900 mb-2">
            לא נמצא עסק מקושר
          </h2>
          <p className="text-gray-600 mb-6">
            אנא וודא שהצטרפת לעסק או יצרת עסק חדש
          </p>
          <Button onClick={() => navigate('/onboarding')}>
            חזור להגדרת העסק
          </Button>
        </div>
      </MainLayout>
    );
  }

  return (
    <MainLayout>
      <div className="space-y-4" dir="rtl">
        {/* כותרת הדף */}
        <InventoryHeader
          businessName={businessContext.business_name}
          userRole={businessContext.user_role}
          isOwner={businessContext.is_owner}
          exportContext={{
            businessId: businessContext.business_id,
            search: debouncedSearchTerm,
            stockFilter: activeStockFilter,
            matchingCount,
          }}
        />

        {/* התראות תפוגה */}
        <ExpirationAlertsPanel />

        {/* שורת החיפוש */}
        <div className="flex gap-2">
          <Button variant={catalog === 'active' ? 'default' : 'outline'} onClick={() => setCatalog('active')}>מלאי פעיל</Button>
          <Button variant={catalog === 'archive' ? 'default' : 'outline'} onClick={() => setCatalog('archive')}>ארכיון</Button>
        </div>

        <MobileSearchBar
          searchTerm={searchTerm}
          onSearchChange={setSearchTerm}
        />
        {catalog === 'active' ? (
          <label className="flex items-center gap-2 text-sm">
            השלמת מפרט צמיג
            <select className="h-10 rounded-md border bg-background px-2" value={specFilter} onChange={(event) => setSpecFilter(event.target.value as CatalogFilter)}>
              <option value="none">כל המוצרים</option>
              <option value="missing_technical">מפרט טכני חסר</option>
              <option value="technical_unverified">מפרט טכני לא מאומת</option>
              <option value="technical_partial">מפרט טכני מאומת חלקית</option>
              <option value="missing_performance">דירוג ביצועים חסר</option>
              <option value="performance_unresolved">רלוונטיות ביצועים לא ידועה</option>
              <option value="performance_unverified">ביצועים לא מאומתים</option>
              <option value="performance_partial">ביצועים מאומתים חלקית</option>
            </select>
          </label>
        ) : null}

        {/* סטטיסטיקות המלאי */}
        <InventoryStats
          totalProducts={totalProducts}
          totalUnits={totalUnits}
          inStock={inStock}
          lowStock={lowStock}
          outOfStock={outOfStock}
          activeStockFilter={activeStockFilter}
          setActiveStockFilter={setActiveStockFilter}
        />

        {/* טבלת המוצרים — מקבלת רשימה שכבר סוננה (מעבר סינון יחיד) */}
        {catalog === 'archive' ? (
          <ProductArchivePanel
            businessId={businessContext.business_id}
            search={debouncedSearchTerm}
            pending={searchPending}
            canWrite={elevated && businessContext.user_role !== 'viewer'}
            variant="legacy"
          />
        ) : (
        <>
        {searchPending || (specFilter !== 'none' && completion.isLoading) || (specFilter === 'none' && productsLoading) ? (
          <div className="flex justify-center py-12"><Loader2 className="h-8 w-8 animate-spin" /></div>
        ) : (
        <>
        <InventoryTable
          products={shownProducts as unknown as Product[]}
          searchTerm={debouncedSearchTerm}
          onEditProduct={setEditingProduct}
          onDeleteProduct={setDeletingProduct}
          onViewProductImage={setViewingProductImage}
          activeStockFilter={activeStockFilter}
        />

        {/* עימוד — הדפדפן מרנדר עמוד אחד בכל רגע נתון */}
        <div className="flex items-center justify-between gap-2 pt-2">
          <p className="text-sm text-gray-600">
            {shownTotal === 0
              ? 'לא נמצאו מוצרים'
              : `מציג ${(page - 1) * PAGE_SIZE + 1}–${Math.min(page * PAGE_SIZE, shownTotal)} מתוך ${shownTotal} מוצרים`}
          </p>
          <div className="flex items-center gap-2">
            <Button
              variant="outline"
              size="sm"
              disabled={page <= 1 || isFetching}
              onClick={() => setPage((p) => Math.max(1, p - 1))}
            >
              הקודם
            </Button>
            <span className="text-sm text-gray-600">
              עמוד {page} מתוך {totalPages}
            </span>
            <Button
              variant="outline"
              size="sm"
              disabled={page >= totalPages || isFetching}
              onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
            >
              הבא
            </Button>
          </div>
        </div>
        </>
        )}
        </>
        )}

        {/* דיאלוגים */}
        {elevated && <EditProductDialog
          product={editingProduct}
          open={!!editingProduct}
          onOpenChange={(open) => !open && setEditingProduct(null)}
          onProductUpdated={handleProductUpdated}
          position={{
            index: Math.max(0, shownProducts.findIndex((item) => item.id === editingProduct?.id)),
            total: shownTotal,
          }}
          onAdvance={() => {
            const index = shownProducts.findIndex((item) => item.id === editingProduct?.id);
            const next = index >= 0 ? shownProducts[index + 1] : undefined;
            if (next) setEditingProduct(next as Product);
            else if (page * PAGE_SIZE < shownTotal) {
              pendingFirst.current = true;
              setPage((current) => current + 1);
            }
          }}
          onRetreat={() => {
            const index = shownProducts.findIndex((item) => item.id === editingProduct?.id);
            const previous = index > 0 ? shownProducts[index - 1] : undefined;
            if (previous) setEditingProduct(previous as Product);
          }}
        />}

        {elevated && <DeleteProductDialog
          product={deletingProduct}
          open={!!deletingProduct}
          onOpenChange={(open) => !open && setDeletingProduct(null)}
          onProductDeleted={handleProductDeleted}
        />}

        <ProductImageViewer
          product={viewingProductImage}
          open={!!viewingProductImage}
          onOpenChange={(open) => !open && setViewingProductImage(null)}
        />
      </div>
      <UndoActionBanner />
    </MainLayout>
  );
};

export const Inventory: React.FC = () => {
  const v2 = useV2UiEnabled();
  if (v2) {
    return (
      <MainLayout>
        <InventoryV2 />
      </MainLayout>
    );
  }
  return <LegacyInventory />;
};
