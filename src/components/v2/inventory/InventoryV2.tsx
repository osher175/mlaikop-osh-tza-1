import React, { useMemo } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { useQuery } from '@tanstack/react-query';
import { Box, Boxes, Download, Package, PackagePlus, ShoppingCart, TriangleAlert } from 'lucide-react';
import { supabase } from '@/integrations/supabase/client';
import { useBusinessAccess } from '@/hooks/useBusinessAccess';
import { useUserRole } from '@/hooks/useUserRole';
import { useDebounce } from '@/hooks/use-debounce';
import { useCostVisibility } from '@/hooks/useCostVisibility';
import { useManagerMode } from '@/hooks/useManagerMode';
import { OPERATIONAL_PRODUCT_SELECT, projectOperationalProducts } from '@/lib/v2/operationalCatalog';
import { attachManagerProductCosts } from '@/lib/v2/managerReads';
import { useToast } from '@/hooks/use-toast';
import {
  useInventoryProductsPage, useInventoryStockCounts, fetchAllMatchingProducts, type InventoryProduct, type StockFilter,
} from '@/hooks/useInventoryProductsPage';
import { useCatalogCompletion } from '@/hooks/useCatalogCompletion';
import type { CatalogFilter } from '@/lib/catalog/tireCatalog';
import { addDraftLine } from '@/lib/v2/saleDraft';
import { exportInventoryToCSV } from '@/utils/exportInventoryCSV';
import { archiveMigrationPending, messageOf } from '@/lib/v2/archivedProduct';
import { EditProductDialog } from '@/components/inventory/EditProductDialog';
import { ProductArchivePanel } from '@/components/inventory/ProductArchivePanel';
import { ProductImageViewer } from '@/components/inventory/ProductImageViewer';
import { SearchInput, v2Button } from '@/components/v2/Controls';
import { SEARCH_DEBOUNCE_MS, isAbortError, sanitizeSearchTerm, searchIdentity, searchInputPending, tireSizeSearchTerms } from '@/lib/v2/inventorySearch';
import { Bidi, CurrencyValue, StatusBadge } from '@/components/v2/Display';
import { EmptyState, ErrorState, LoadingSkeleton } from '@/components/v2/States';

const PAGE_SIZE = 20;
const QUERY_KEY = 'mlaiko.v2.inventoryQuery';
const num0 = new Intl.NumberFormat('he-IL');
const SIZE_IN_NAME = /\d{3}\/\d{2}\s?R\d{2}/i;

export const sizeFromName = (name: string) => name.match(SIZE_IN_NAME)?.[0] ?? null;
const thresholdOf = (product: InventoryProduct) => product.product_thresholds?.low_stock_threshold ?? 5;
const statusOf = (product: InventoryProduct) => {
  if (product.quantity <= 0) return { tone: 'error' as const, label: 'אזל מהמלאי', qty: 'text-v2-red' };
  if (product.quantity <= thresholdOf(product)) return { tone: 'warning' as const, label: 'מלאי נמוך', qty: 'text-v2-amber' };
  return { tone: 'success' as const, label: 'במלאי', qty: 'text-v2-green' };
};

const isStock = (value: string | null): value is StockFilter =>
  value === 'all' || value === 'inStock' || value === 'lowStock' || value === 'outOfStock';
const isSpec = (value: string | null): value is CatalogFilter =>
  value === 'missing_technical' || value === 'technical_unverified' || value === 'technical_partial'
  || value === 'missing_performance' || value === 'performance_unresolved' || value === 'performance_unverified' || value === 'performance_partial';

const storedImage = (product: InventoryProduct) => {
  const value = product.image?.trim();
  return value ? value : null;
};

const ProductThumb: React.FC<{
  product: InventoryProduct; broken: boolean; onOpen: () => void; onBroken: () => void;
}> = ({ product, broken, onOpen, onBroken }) => {
  const image = storedImage(product);
  if (!image || broken) {
    return <span className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-v2-table-head text-v2-muted" title="אין תמונה"><Package className="h-5 w-5" aria-hidden /></span>;
  }
  return (
    <button type="button" className="h-11 w-11 shrink-0 rounded-xl bg-v2-table-head focus:outline-none focus:ring-2 focus:ring-v2-primary" aria-label={`הצגת תמונת ${product.name}`} onClick={onOpen}>
      <img src={image} alt="" loading="lazy" decoding="async" className="h-11 w-11 rounded-xl object-contain" onError={onBroken} />
    </button>
  );
};

export const InventoryV2: React.FC = () => {
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const { toast } = useToast();
  const { businessContext } = useBusinessAccess();
  const { permissions } = useUserRole();
  const { hidden: costHidden, toggle: toggleCost } = useCostVisibility();
  const { elevated } = useManagerMode();
  const [editing, setEditing] = React.useState<InventoryProduct | null>(null);
  const [viewingImage, setViewingImage] = React.useState<InventoryProduct | null>(null);
  const [brokenImages, setBrokenImages] = React.useState<ReadonlySet<string>>(() => new Set());
  const [exporting, setExporting] = React.useState(false);

  const search = params.get('q') ?? '';
  const catalog = elevated && params.get('catalog') === 'archive' ? 'archive' : 'active';
  const stockFilter: StockFilter = isStock(params.get('stock')) ? params.get('stock') as StockFilter : 'all';
  const specFilter: CatalogFilter = elevated && isSpec(params.get('spec')) ? params.get('spec') as CatalogFilter : 'none';
  const availableOnly = params.get('available') === '1';
  const page = Math.max(1, Number(params.get('page')) || 1);
  const debounced = useDebounce(search, SEARCH_DEBOUNCE_MS);
  const searchPending = searchInputPending(search, debounced);
  const businessId = businessContext?.business_id ?? null;
  const canEdit = !!permissions.canEditProducts;
  const canManage = elevated && canEdit;
  const hideOutOfStock = availableOnly && stockFilter === 'all';

  const update = (patch: Record<string, string | null>) => {
    const next = new URLSearchParams(params);
    for (const [key, value] of Object.entries(patch)) {
      if (!value) next.delete(key);
      else next.set(key, value);
    }
    setParams(next, { replace: true });
    try { sessionStorage.setItem(QUERY_KEY, next.toString()); } catch { /* draft navigation still works */ }
  };

  const listed = useInventoryProductsPage(debounced, hideOutOfStock ? 'all' : stockFilter, page, PAGE_SIZE);
  const available = useQuery({
    queryKey: ['v2-inventory-available', businessId, searchIdentity(debounced), page, elevated],
    enabled: !!businessId && hideOutOfStock,
    queryFn: async ({ signal }) => {
      const load = async (excludeArchived: boolean) => {
        let query = supabase.from('products').select(OPERATIONAL_PRODUCT_SELECT, { count: 'exact' }).eq('business_id', businessId!).gt('quantity', 0);
        if (excludeArchived) query = query.is('archived_at', null);
        const terms = tireSizeSearchTerms(debounced).map(sanitizeSearchTerm).filter(Boolean);
        if (terms.length) {
          query = query.or(terms.flatMap((term) => [`name.ilike.%${term}%`, `barcode.ilike.%${term}%`, `location.ilike.%${term}%`]).join(','));
        }
        const from = (page - 1) * PAGE_SIZE;
        let request = query.order('created_at', { ascending: false }).range(from, from + PAGE_SIZE - 1);
        if (signal) request = request.abortSignal(signal);
        return request;
      };
      let result = await load(true);
      if (result.error && archiveMigrationPending(result.error)) result = await load(false);
      if (result.error) throw result.error;
      const projected = projectOperationalProducts((result.data ?? []) as Record<string, unknown>[]) as InventoryProduct[];
      const items = elevated ? await attachManagerProductCosts(businessId, projected) as InventoryProduct[] : projected;
      return { items, total: result.count ?? 0 };
    },
  });
  const { counts, isLoading: countsLoading } = useInventoryStockCounts();
  const brands = useQuery({
    queryKey: ['v2-brands'],
    queryFn: async () => {
      const { data, error } = await supabase.from('brands').select('id, name');
      if (error) throw error;
      return new Map((data ?? []).map((brand) => [brand.id, brand.name]));
    },
    staleTime: 5 * 60 * 1000,
  });

  const completion = useCatalogCompletion(businessId, debounced, stockFilter, specFilter, page, PAGE_SIZE);
  const specActive = specFilter !== 'none';
  const products = specActive ? completion.products : hideOutOfStock ? (available.data?.items ?? []) : listed.products;
  const total = specActive ? completion.total : hideOutOfStock ? (available.data?.total ?? 0) : listed.total;
  const isLoading = specActive ? completion.isLoading : hideOutOfStock ? available.isLoading : listed.isLoading;
  const isFetching = specActive ? completion.isFetching : hideOutOfStock ? available.isFetching : listed.isFetching;
  const rawError = specActive ? completion.error : hideOutOfStock ? available.error : listed.error;
  const error = isAbortError(rawError) ? null : rawError;
  const resultsPending = searchPending || isLoading || isAbortError(rawError);
  const pages = Math.max(1, Math.ceil(total / PAGE_SIZE));
  const statusCounts = counts.inStock + counts.lowStock + counts.outOfStock;

  const startSale = (product: InventoryProduct) => {
    if (!businessId || product.quantity <= 0) return;
    addDraftLine(businessId, {
      productId: product.id,
      name: product.name,
      barcode: product.barcode,
      quantity: 1,
      available: product.quantity,
      unitPriceGross: product.price,
      listUnitGross: product.price,
      unitCost: elevated ? product.cost : null,
      axle: 'single',
      image: product.image,
      sizeLabel: sizeFromName(product.name),
    });
    navigate('/sale');
  };

  const exportExcel = async () => {
    if (!businessId || total === 0) return;
    setExporting(true);
    try {
      const rows = hideOutOfStock
        ? [...await fetchAllMatchingProducts(businessId, debounced, 'inStock'), ...await fetchAllMatchingProducts(businessId, debounced, 'lowStock')]
        : await fetchAllMatchingProducts(businessId, debounced, stockFilter);
      const unique = [...new Map(rows.map((row) => [row.id, row])).values()];
      await exportInventoryToCSV(unique);
    } catch (error) {
      toast({ title: 'הייצוא נכשל', description: messageOf(error) || 'יצירת קובץ האקסל נכשלה.', variant: 'destructive' });
    } finally {
      setExporting(false);
    }
  };

  const kpis = useMemo(() => [
    { label: 'סה״כ מוצרים', value: counts.total, hint: 'מוצרים בקטלוג', icon: Box, card: 'bg-white border-v2-border', valueClass: 'text-v2-navy' },
    { label: 'סה״כ יחידות במלאי', value: counts.totalUnits, hint: 'יחידות פיזיות', icon: Boxes, card: 'bg-[#e7f4ff] border-[#d5e8ff]', valueClass: 'text-[#1d6fe0]' },
    { label: 'במלאי', value: counts.inStock, hint: 'מעל 5 יחידות', icon: Package, card: 'bg-[#e9f9ef] border-[#d7f3e2]', valueClass: 'text-v2-green' },
    { label: 'מלאי נמוך', value: counts.lowStock, hint: '1 עד 5 יחידות', icon: TriangleAlert, card: 'bg-[#fff6e8] border-[#ffe7c2]', valueClass: 'text-v2-amber' },
    { label: 'אזל מהמלאי', value: counts.outOfStock, hint: '0 יחידות', icon: Package, card: 'bg-[#fff1f3] border-[#ffd9df]', valueClass: 'text-v2-red' },
  ], [counts]);

  if (businessContext === null) {
    return (
      <div dir="rtl" className="font-[Heebo] py-16 text-center">
        <Package className="mx-auto mb-4 h-16 w-16 text-v2-muted" aria-hidden />
        <h2 className="text-xl font-bold">לא נמצא עסק מקושר</h2>
        <p className="mt-2 text-v2-muted">אנא וודא שהצטרפת לעסק או יצרת עסק חדש</p>
        <button type="button" className={`${v2Button.primary} mt-6`} onClick={() => navigate('/onboarding')}>חזור להגדרת העסק</button>
      </div>
    );
  }

  return (
    <div dir="rtl" className="font-[Heebo] text-v2-text min-w-0">
      <div className="flex flex-col gap-3 lg:flex-row lg:items-start lg:justify-between mb-4">
        <div className="flex items-start gap-3 min-w-0">
          <Box className="h-9 w-9 text-v2-primary shrink-0" aria-hidden />
          <div>
            <h1 className="text-[26px] md:text-[30px] font-extrabold leading-tight">חיפוש מלאי</h1>
            <p className="text-sm text-v2-muted">איתור צמיגים, בדיקת זמינות ומעבר מהיר למכירה</p>
          </div>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <button type="button" className={v2Button.primary} onClick={() => navigate('/sale')}><ShoppingCart className="h-4 w-4" aria-hidden /> מכירה חדשה</button>
          {canManage && <button type="button" className={v2Button.secondary} onClick={() => navigate('/add-product')}><PackagePlus className="h-4 w-4" aria-hidden /> הוספת מוצר</button>}
          {elevated && <button type="button" className={v2Button.secondary} disabled={exporting || total === 0} onClick={exportExcel}><Download className="h-4 w-4" aria-hidden /> {exporting ? 'מייצא…' : 'ייצוא לאקסל'}</button>}
          {elevated && <button type="button" className={v2Button.secondary} onClick={toggleCost}>{costHidden ? 'הצג עלות' : 'הסתר עלות'}</button>}
        </div>
      </div>

      <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-5 gap-3 mb-4">
        {kpis.map((kpi) => {
          const Icon = kpi.icon;
          return (
            <article key={kpi.label} className={`rounded-[18px] border shadow-[var(--v2-shadow)] px-4 py-3 min-w-0 ${kpi.card}`}>
              <div className="flex items-center justify-between gap-2">
                <p className="text-[13px] font-semibold text-v2-navy">{kpi.label}</p>
                <Icon className="h-5 w-5 text-v2-muted" aria-hidden />
              </div>
              <p className={`text-[30px] font-extrabold leading-tight mt-1 ${kpi.valueClass}`}>{countsLoading ? '…' : num0.format(kpi.value)}</p>
              <p className="text-[11px] text-v2-muted mt-1">{kpi.hint}</p>
            </article>
          );
        })}
      </div>
      {!countsLoading && statusCounts !== counts.total && (
        <p className="mb-3 text-xs text-v2-amber font-semibold">מוצרים בכמות שלילית אינם נכללים בכרטיסי הסטטוס.</p>
      )}

      <div className="rounded-[18px] bg-v2-surface border border-v2-border shadow-[var(--v2-shadow)] p-3 mb-3 flex flex-col gap-3">
        <div className="flex flex-wrap gap-2" role="tablist" aria-label="קטלוג מוצרים">
          <button type="button" role="tab" aria-selected={catalog === 'active'} className={catalog === 'active' ? v2Button.primary : v2Button.secondary} onClick={() => update({ catalog: null, page: null })}>מלאי פעיל</button>
          {elevated && <button type="button" role="tab" aria-selected={catalog === 'archive'} className={catalog === 'archive' ? v2Button.primary : v2Button.secondary} onClick={() => update({ catalog: 'archive', page: null })}>ארכיון</button>}
        </div>
        <SearchInput value={search} onChange={(value) => update({ q: value || null, page: null })} label={catalog === 'archive' ? 'חיפוש בארכיון' : 'חיפוש מלאי'} placeholder={catalog === 'archive' ? 'חיפוש לפי שם או ברקוד' : 'חיפוש לפי שם, מידה בתוך השם, מותג בתוך השם, ברקוד או מיקום'} />
        {catalog === 'active' && <div className="flex flex-wrap items-center gap-3 min-w-0">
          <label className="text-sm font-semibold text-v2-navy max-w-full min-w-0">
            סטטוס מלאי
            <select className="mr-2 h-11 max-w-full min-w-0 rounded-v2-control border border-v2-border bg-v2-surface px-3 text-base md:text-sm" value={stockFilter} onChange={(event) => update({ stock: event.target.value === 'all' ? null : event.target.value, page: null })}>
              <option value="all">כל הסטטוסים</option>
              <option value="inStock">במלאי</option>
              <option value="lowStock">מלאי נמוך</option>
              <option value="outOfStock" disabled={availableOnly}>אזל</option>
            </select>
          </label>
          <label className="inline-flex items-center gap-2 text-sm font-semibold min-h-11">
            <input
              type="checkbox"
              className="h-5 w-5 accent-[hsl(var(--v2-primary))]"
              checked={availableOnly}
              onChange={(event) => update({ available: event.target.checked ? '1' : null, stock: event.target.checked && stockFilter === 'outOfStock' ? null : stockFilter === 'all' ? null : stockFilter, page: null })}
            />
            הצג רק מוצרים זמינים
          </label>
          {elevated && <label className="text-sm font-semibold text-v2-navy max-w-full min-w-0">
            השלמת מפרט צמיג
            <select className="mr-2 h-11 max-w-full min-w-0 rounded-v2-control border border-v2-border bg-v2-surface px-3 text-base md:text-sm" value={specFilter} onChange={(event) => update({ spec: event.target.value === 'none' ? null : event.target.value, page: null })}>
              <option value="none">כל המוצרים</option>
              <option value="missing_technical">מפרט טכני חסר</option>
              <option value="technical_unverified">מפרט טכני לא מאומת</option>
              <option value="technical_partial">מפרט טכני מאומת חלקית</option>
              <option value="missing_performance">דירוג ביצועים חסר</option>
              <option value="performance_unresolved">רלוונטיות ביצועים לא ידועה</option>
              <option value="performance_unverified">ביצועים לא מאומתים</option>
              <option value="performance_partial">ביצועים מאומתים חלקית</option>
            </select>
          </label>}
        </div>}
      </div>

      {catalog === 'archive' && businessId ? (
        <ProductArchivePanel businessId={businessId} search={debounced} pending={searchPending} canWrite={canManage} />
      ) : null}
      {catalog === 'active' && <div className="v2-inventory-results rounded-[18px] bg-v2-surface border border-v2-border shadow-[var(--v2-shadow)] overflow-hidden max-w-full min-w-0">
        {resultsPending ? <LoadingSkeleton variant="panel" /> : error ? <ErrorState onRetry={() => { void listed.refetch(); void available.refetch(); void completion.refetch(); }} /> : products.length === 0 ? (
          <EmptyState title="לא נמצאו מוצרים" description="נסו חיפוש אחר או סטטוס מלאי אחר." />
        ) : (
          <>
            <ul className="v2-inventory-compact divide-y divide-v2-border max-w-full min-w-0" aria-label="תוצאות מלאי">
              {products.map((product) => {
                const status = statusOf(product);
                const brand = product.brand_id ? brands.data?.get(product.brand_id) : null;
                const size = sizeFromName(product.name);
                return (
                  <li key={product.id} className="p-3 min-w-0">
                    <div className="flex items-start gap-2 min-w-0">
                      <ProductThumb product={product} broken={brokenImages.has(product.id)} onOpen={() => setViewingImage(product)} onBroken={() => setBrokenImages((current) => { if (current.has(product.id)) return current; const next = new Set(current); next.add(product.id); return next; })} />
                      <div className="min-w-0 flex-1">
                        <div className="flex items-start justify-between gap-2 min-w-0">
                          <p className="font-bold break-words">{product.name}</p>
                          <StatusBadge tone={status.tone}>{status.label}</StatusBadge>
                        </div>
                        <p className="mt-0.5 text-[12px] text-v2-muted break-all">{product.barcode ? <Bidi>{product.barcode}</Bidi> : '—'}</p>
                        <p className="mt-1 text-sm font-semibold break-words"><span className="text-v2-muted font-medium">מותג </span>{brand ?? '—'}</p>
                        <p className="text-sm"><span className="text-v2-muted">מידה </span>{size ? <Bidi>{size}</Bidi> : '—'}</p>
                      </div>
                    </div>
                    <dl className="mt-2 grid grid-cols-2 gap-x-3 gap-y-1 text-sm min-w-0">
                      <div className="min-w-0"><dt className="text-v2-muted">מלאי</dt><dd className={`font-extrabold ${status.qty}`}>{num0.format(product.quantity)}</dd></div>
                      <div className="min-w-0"><dt className="text-v2-muted">מחיר מכירה</dt><dd className="font-bold text-v2-primary-dark"><CurrencyValue value={product.price} /></dd></div>
                      {elevated && <div className="min-w-0"><dt className="text-v2-muted">עלות</dt><dd>{costHidden ? 'מוסתר' : <CurrencyValue value={product.cost} />}</dd></div>}
                      <div className="min-w-0"><dt className="text-v2-muted">מיקום</dt><dd className="break-words">{product.location ?? '—'}</dd></div>
                    </dl>
                    <div className="mt-2 flex flex-wrap gap-2">
                      {canManage && <button type="button" className="h-10 px-3 rounded-v2-control text-v2-blue font-semibold" onClick={() => setEditing(product)}>פרטים</button>}
                      <button type="button" className="h-10 px-3 rounded-v2-control bg-v2-primary text-white font-semibold inline-flex items-center gap-1 disabled:opacity-40" disabled={product.quantity <= 0} onClick={() => startSale(product)}><ShoppingCart className="h-4 w-4" aria-hidden /> מכירה</button>
                    </div>
                  </li>
                );
              })}
            </ul>
          <div className="v2-inventory-table overflow-x-auto max-w-full min-w-0">
            <table className="w-full min-w-[920px] text-sm">
              <thead className="bg-v2-table-head text-v2-muted">
                <tr>
                  {(elevated ? ['מוצר', 'מותג', 'מידה', 'מלאי', 'מחיר מכירה', 'עלות', 'מיקום', 'סטטוס', 'פעולות'] : ['מוצר', 'מותג', 'מידה', 'מלאי', 'מחיר מכירה', 'מיקום', 'סטטוס', 'פעולות']).map((heading) => (
                    <th key={heading} className="px-3 py-3 text-right font-semibold">{heading}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {products.map((product) => {
                  const status = statusOf(product);
                  const brand = product.brand_id ? brands.data?.get(product.brand_id) : null;
                  const size = sizeFromName(product.name);
                  return (
                    <tr key={product.id} className="border-t border-v2-border hover:bg-[#f8fbff]">
                      <td className="px-3 py-2.5">
                        <div className="flex items-center gap-2 min-w-0">
                          <ProductThumb product={product} broken={brokenImages.has(product.id)} onOpen={() => setViewingImage(product)} onBroken={() => setBrokenImages((current) => { if (current.has(product.id)) return current; const next = new Set(current); next.add(product.id); return next; })} />
                          <span className="min-w-0">
                            <span className="block font-bold truncate">{product.name}</span>
                            {product.barcode && <Bidi className="block text-[11px] text-v2-muted">{product.barcode}</Bidi>}
                          </span>
                        </div>
                      </td>
                      <td className="px-3 py-2.5 font-semibold">{brand ?? '—'}</td>
                      <td className="px-3 py-2.5">{size ? <Bidi>{size}</Bidi> : '—'}</td>
                      <td className={`px-3 py-2.5 font-extrabold ${status.qty}`}>{num0.format(product.quantity)}</td>
                      <td className="px-3 py-2.5 font-bold text-v2-primary-dark"><CurrencyValue value={product.price} /></td>
                      {elevated && <td className="px-3 py-2.5">{costHidden ? 'מוסתר' : <CurrencyValue value={product.cost} />}</td>}
                      <td className="px-3 py-2.5">{product.location ?? '—'}</td>
                      <td className="px-3 py-2.5"><StatusBadge tone={status.tone}>{status.label}</StatusBadge></td>
                      <td className="px-3 py-2.5">
                        <div className="flex flex-wrap gap-1">
                          {canManage && <button type="button" className="h-10 px-3 rounded-v2-control text-v2-blue font-semibold" onClick={() => setEditing(product)}>פרטים</button>}
                          <button type="button" className="h-10 px-3 rounded-v2-control bg-v2-primary text-white font-semibold inline-flex items-center gap-1 disabled:opacity-40" disabled={product.quantity <= 0} onClick={() => startSale(product)}><ShoppingCart className="h-4 w-4" aria-hidden /> מכירה</button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          </>
        )}
        <div className="flex items-center justify-between gap-2 px-3 py-2 border-t border-v2-border text-sm">
          <span>{resultsPending || isFetching ? 'מרענן…' : `${num0.format(total)} מוצרים`}</span>
          <div className="flex items-center gap-2">
            <button type="button" className={v2Button.secondary} disabled={page <= 1} onClick={() => update({ page: page <= 2 ? null : String(page - 1) })}>הקודם</button>
            <span>{page} / {pages}</span>
            <button type="button" className={v2Button.secondary} disabled={page >= pages} onClick={() => update({ page: String(page + 1) })}>הבא</button>
          </div>
        </div>
      </div>}

      {canManage && (
        <EditProductDialog
          product={editing}
          open={!!editing}
          showAgingSection
          position={{ index: Math.max(0, products.findIndex((item) => item.id === editing?.id)), total }}
          onAdvance={() => {
            const index = products.findIndex((item) => item.id === editing?.id);
            const next = index >= 0 ? products[index + 1] : undefined;
            if (next) setEditing(next);
            else if (page * PAGE_SIZE < total) update({ page: String(page + 1) });
          }}
          onRetreat={() => {
            const index = products.findIndex((item) => item.id === editing?.id);
            const previous = index > 0 ? products[index - 1] : undefined;
            if (previous) setEditing(previous);
          }}
          onOpenChange={(open) => { if (!open) setEditing(null); }}
          onProductUpdated={() => { void listed.refetch(); void available.refetch(); void completion.refetch(); }}
        />
      )}
      <ProductImageViewer product={viewingImage} open={!!viewingImage} onOpenChange={(open) => { if (!open) setViewingImage(null); }} />
    </div>
  );
};
