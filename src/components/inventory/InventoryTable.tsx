
import React from 'react';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Package, Edit, Trash2, AlertTriangle, Send, ShoppingCart } from 'lucide-react';
import { RequestQuotesButton } from '@/components/procurement/RequestQuotesButton';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '@/integrations/supabase/client';
import { useNavigate } from 'react-router-dom';
import { useIsMobile, useIsSidebarDrawer } from '@/hooks/use-mobile';
import { LazyImage } from '@/components/inventory/LazyImage';
import { StockApprovalDialog } from '@/components/inventory/StockApprovalDialog';
import { useStockApprovals } from '@/hooks/useStockApprovals';
import { useBusinessAccess } from '@/hooks/useBusinessAccess';
import { useCostVisibility } from '@/hooks/useCostVisibility';
import { useManagerMode } from '@/hooks/useManagerMode';
import { useInTransitQuantities, useIncomingSummaries } from '@/hooks/useInTransitQuantities';
import { catalogStockView, incomingForCatalog } from '@/lib/v2/importIncoming';

import type { Database } from '@/integrations/supabase/types';

type Product = Database['public']['Tables']['products']['Row'] & {
  product_categories?: { name: string } | null;
  product_thresholds?: { low_stock_threshold: number } | null;
};

interface InventoryTableProps {
  products: Product[];
  searchTerm: string;
  onEditProduct: (product: Product) => void;
  onDeleteProduct: (product: Product) => void;
  onViewProductImage: (product: Product) => void;
  activeStockFilter: 'all' | 'inStock' | 'lowStock' | 'outOfStock';
}

function CatalogQuantity({ product, view }: { product: { quantity: number }; view: ReturnType<typeof catalogStockView> }) {
  return (
    <div>
      {view.showQuantity && <span className="font-medium">{product.quantity}</span>}
      {view.incomingLabel && <div className="text-xs font-normal text-[hsl(var(--v2-green))]">{view.incomingLabel}</div>}
      {view.arrivalLabel && <div className="text-xs font-normal text-gray-500">{view.arrivalLabel}</div>}
      {view.incomingUnknown && <div className="text-xs font-normal text-gray-500">בדרך לא נטען</div>}
    </div>
  );
}

export const InventoryTable: React.FC<InventoryTableProps> = React.memo(({
  products,
  searchTerm,
  onEditProduct,
  onDeleteProduct,
  onViewProductImage,
  activeStockFilter,
}) => {
  const navigate = useNavigate();
  const isMobile = useIsMobile();
  const isSidebarDrawer = useIsSidebarDrawer();
  const isTablet = isSidebarDrawer && !isMobile;
  const useCardView = isSidebarDrawer; // mobile + tablet use cards; desktop keeps table

  const { businessContext } = useBusinessAccess();
  const { approveStock, isApproving, canSendToSupplier } = useStockApprovals();
  const { hidden: costHidden } = useCostVisibility();
  const { elevated } = useManagerMode();

  // Page-bounded "in transit" overlay (import orders). Only the products on the
  // current page are aggregated server side — no full-catalog scan.
  const productIds = React.useMemo(() => products.map((p) => p.id), [products]);
  const inTransitByProduct = useInTransitQuantities(productIds);
  const incomingSummaries = useIncomingSummaries(productIds);
  const stockView = (product: Product) => {
    const summary = incomingSummaries.status === 'ok' ? incomingSummaries.data.get(product.id) ?? null : null;
    const incoming = incomingForCatalog(
      incomingSummaries.status === 'ok' ? { status: 'ok', summary } : { status: 'unavailable' },
      inTransitByProduct.status === 'ok'
        ? { status: 'ok', quantity: inTransitByProduct.data.get(product.id) ?? 0 }
        : { status: 'unavailable' },
    );
    return catalogStockView({ quantity: product.quantity, incoming });
  };



  // Only show approval button for business owners
  const canApproveStock = businessContext?.is_owner;

  // Fetch active procurement requests for all products
  const { data: activeProcurementRequests = [] } = useQuery({
    queryKey: ['active-procurement-requests', businessContext?.business_id],
    queryFn: async () => {
      if (!businessContext?.business_id) return [];
      const { data } = await supabase
        .from('procurement_requests')
        .select('id, product_id')
        .eq('business_id', businessContext.business_id)
        .not('status', 'in', '("ordered","cancelled")');
      return data || [];
    },
    enabled: !!businessContext?.business_id,
  });

  // O(1) lookup instead of a linear scan per rendered row
  const activeRequestByProduct = React.useMemo(() => {
    const map = new Map<string, string>();
    (activeProcurementRequests as Array<{ id: string; product_id: string }>).forEach((r) => {
      if (r.product_id && !map.has(r.product_id)) map.set(r.product_id, r.id);
    });
    return map;
  }, [activeProcurementRequests]);

  const getActiveRequestId = React.useCallback(
    (productId: string) => activeRequestByProduct.get(productId),
    [activeRequestByProduct]
  );

  const getStatusBadge = (product: Product) => {
    const quantity = product.quantity;
    const threshold = product.product_thresholds?.low_stock_threshold || 5;
    
    if (quantity === 0 && stockView(product).incomingLabel) {
      return <Badge className="bg-[hsl(var(--v2-green))] text-white text-xs">בדרך</Badge>;
    }
    if (quantity === 0) {
      return <Badge className="bg-red-500 text-white text-xs">אזל</Badge>;
    } else if (quantity <= threshold && quantity > 0) {
      return <Badge className="bg-yellow-500 text-white flex items-center gap-1 text-xs">
        <AlertTriangle className="w-3 h-3" />
        נמוך
      </Badge>;
    } else {
      return <Badge className="bg-green-500 text-white text-xs">במלאי</Badge>;
    }
  };

  const isLowStock = (product: Product) => {
    const quantity = product.quantity;
    const threshold = product.product_thresholds?.low_stock_threshold || 5;
    return quantity > 0 && quantity <= threshold;
  };

  const getCategoryName = (product: Product) => {
    return product.product_categories?.name || '-';
  };

  // NOTE (Phase A1): filtering by search term + stock status now happens once,
  // in `src/pages/Inventory.tsx`. `products` arrives already filtered.
  const filteredProducts = products;

  const getFilterTitle = () => {
    switch (activeStockFilter) {
      case 'inStock':
        return 'מוצרים במלאי';
      case 'lowStock':
        return 'מוצרים במלאי נמוך';
      case 'outOfStock':
        return 'מוצרים שאזלו';
      case 'all':
      default:
        return 'רשימת מוצרים';
    }
  };

  // Mobile + tablet card view (desktop keeps the table below)
  if (useCardView) {

    return (
      <Card className="w-full">
        <CardHeader className="pb-3">
          <CardTitle className="text-base md:text-lg">{getFilterTitle()} ({filteredProducts.length})</CardTitle>
        </CardHeader>
        <CardContent className="p-2 md:p-4">
          {filteredProducts.length === 0 ? (
            <div className="text-center py-8">
              <Package className="h-12 w-12 text-gray-400 mx-auto mb-4" />
              <p className="text-gray-500 mb-4 text-sm md:text-base">
                {searchTerm || activeStockFilter !== 'all' 
                  ? 'לא נמצאו מוצרים מתאימים' 
                  : 'עדיין לא נוספו מוצרים'}
              </p>
              {!searchTerm && activeStockFilter === 'all' && (
                <Button 
                  className="w-full h-12 min-h-[44px] text-base md:text-lg" 
                  onClick={() => navigate('/add-product')}
                >
                  הוסף מוצר ראשון
                </Button>
              )}
            </div>
          ) : (
            <div className={isTablet ? 'grid grid-cols-2 gap-3 flex-1 overflow-y-auto' : 'space-y-2 flex-1 overflow-y-auto'}>
              {filteredProducts.map((product) => (
                <Card 
                  key={product.id} 
                  className={`${isLowStock(product) ? 'border-l-4 border-l-yellow-500 shadow-sm' : 'shadow-sm'}`}
                >
                  <CardContent className="p-2 md:p-3">
                    <div className="flex items-start gap-2 md:gap-3 mb-2 md:mb-3">
                      <LazyImage
                        src={product.image}
                        alt={product.name}
                        className="w-10 h-10 md:w-12 md:h-12 object-cover rounded-lg cursor-pointer hover:opacity-75 transition-opacity flex-shrink-0"
                        onClick={() => onViewProductImage(product)}
                        title="לחץ לצפייה בתמונה מוגדלת"
                      />
                      <div className="flex-1 min-w-0">
                        <h3 className="text-base md:text-lg font-semibold text-gray-900 truncate">
                          {product.name}
                        </h3>
                        <p className="text-xs md:text-sm text-gray-600 truncate">
                          {getCategoryName(product)}
                        </p>
                        {product.barcode && (
                          <p className="text-xs md:text-sm text-gray-500 truncate">
                            {product.barcode}
                          </p>
                        )}
                      </div>
                      <div className="flex-shrink-0">
                        {getStatusBadge(product)}
                      </div>
                    </div>
                    
                    <div className="grid grid-cols-2 gap-1 md:gap-2 text-xs md:text-sm mb-2 md:mb-3">
                      <div className="truncate">
                        <span className="text-gray-600">כמות: </span>
                        <CatalogQuantity product={product} view={stockView(product)} />
                      </div>

                      <div className="truncate">
                        <span className="text-gray-600">מחיר: </span>
                        <span className="font-medium">₪{product.price || '-'}</span>
                      </div>
                      <div className="truncate">
                        <span className="text-gray-600">מיקום: </span>
                        <span className="font-medium">{product.location || '-'}</span>
                      </div>
                      {elevated && <div className="truncate">
                        <span className="text-gray-600">עלות: </span>
                        <span className="font-medium">
                          {costHidden ? '₪●●●' : `₪${product.cost || '-'}`}
                        </span>
                      </div>}
                    </div>
                    
                    {elevated && <div className="flex flex-wrap gap-1.5 md:gap-2">
                      <Button 
                        size="sm" 
                        variant="outline"
                        onClick={() => onEditProduct(product)}
                        className="flex-1 h-10 min-h-[44px] text-base md:text-lg"
                        title="ערוך מוצר"
                      >
                        <Edit className="w-4 h-4 ml-1" />
                        ערוך
                      </Button>
                      
                      {/* Show approve button only for out of stock products that can be sent to supplier */}
                      {canApproveStock && product.quantity === 0 && canSendToSupplier(product.id) && (
                        <StockApprovalDialog
                          productName={product.name}
                          productId={product.id}
                          onApprove={(productId) => approveStock({ productId, productName: product.name })}
                          isApproving={isApproving}
                        >
                          <Button 
                            size="sm" 
                            variant="outline"
                            className="text-blue-600 hover:text-blue-700 h-10 min-h-[44px] px-2 text-base md:text-lg"
                            title="שלח לספק"
                          >
                            <Send className="w-4 h-4 ml-1" />
                            שלח לספק
                          </Button>
                        </StockApprovalDialog>
                      )}

                      {/* Procurement request button */}
                      <RequestQuotesButton
                        productId={product.id}
                        productName={product.name}
                        currentQuantity={product.quantity}
                        threshold={product.product_thresholds?.low_stock_threshold || 5}
                        existingRequestId={getActiveRequestId(product.id)}
                        size="sm"
                        className="h-10 min-h-[44px] px-2"
                      />
                      
                      <Button 
                        size="sm" 
                        variant="outline" 
                        className="text-red-600 hover:text-red-700 h-10 min-h-[44px] px-2 text-base md:text-lg"
                        onClick={() => onDeleteProduct(product)}
                        title="מחק מוצר"
                      >
                        <Trash2 className="w-4 h-4" />
                      </Button>
                    </div>}
                  </CardContent>
                </Card>
              ))}
            </div>
          )}
        </CardContent>
      </Card>
    );
  }

  // Desktop table view - optimized
  return (
    <Card className="w-full">
      <CardHeader>
        <CardTitle>{getFilterTitle()} ({filteredProducts.length})</CardTitle>
      </CardHeader>
      <CardContent className="p-0">
        {filteredProducts.length === 0 ? (
          <div className="text-center py-8">
            <Package className="h-12 w-12 text-gray-400 mx-auto mb-4" />
            <p className="text-gray-500">
              {searchTerm || activeStockFilter !== 'all' 
                ? 'לא נמצאו מוצרים מתאימים' 
                : 'עדיין לא נוספו מוצרים'}
            </p>
            {!searchTerm && activeStockFilter === 'all' && (
              <Button 
                className="mt-4" 
                onClick={() => navigate('/add-product')}
              >
                הוסף מוצר ראשון
              </Button>
            )}
          </div>
        ) : (
          <div className="max-h-[70vh] overflow-x-auto overflow-y-auto">
            <table className="w-full min-w-[900px]">
              <thead className="sticky top-0 bg-gray-50 z-10">
                <tr className="border-b">
                  <th className="text-right p-3 font-medium text-sm min-w-[60px]">תמונה</th>
                  <th className="text-right p-3 font-medium text-sm min-w-[150px]">שם המוצר</th>
                  <th className="text-right p-3 font-medium text-sm min-w-[120px] hidden md:table-cell">ברקוד</th>
                  <th className="text-right p-3 font-medium text-sm min-w-[120px]">קטגוריה</th>
                  <th className="text-right p-3 font-medium text-sm min-w-[80px]">כמות</th>
                  <th className="text-right p-3 font-medium text-sm min-w-[100px]">מחיר</th>
                  {elevated && <th className="text-right p-3 font-medium text-sm min-w-[100px]">עלות</th>}
                  <th className="text-right p-3 font-medium text-sm min-w-[120px] hidden md:table-cell">מיקום</th>
                  <th className="text-right p-3 font-medium text-sm min-w-[100px]">סטטוס</th>
                  <th className="text-right p-3 font-medium text-sm min-w-[150px]">פעולות</th>
                </tr>
              </thead>
              <tbody>
                {filteredProducts.map((product) => (
                  <tr 
                    key={product.id} 
                    className={`border-b hover:bg-gray-50 transition-colors ${
                      isLowStock(product) ? 'bg-yellow-50 border-l-4 border-l-yellow-400' : ''
                    }`}
                  >
                    <td className="p-3 min-w-[60px]">
                      <LazyImage
                        src={product.image}
                        alt={product.name}
                        className="w-10 h-10 object-cover rounded-lg cursor-pointer hover:opacity-75 transition-opacity"
                        onClick={() => onViewProductImage(product)}
                        title="לחץ לצפייה בתמונה מוגדלת"
                      />
                    </td>
                    <td className="p-3 font-medium text-sm max-w-[150px] min-w-[150px] truncate">
                      {isLowStock(product) && <AlertTriangle className="w-4 h-4 text-yellow-600 inline ml-2" />}
                      {product.name}
                    </td>
                    <td className="p-3 text-gray-600 text-sm max-w-[100px] min-w-[120px] truncate hidden md:table-cell">{product.barcode || '-'}</td>
                    <td className="p-3 text-gray-600 text-sm max-w-[100px] min-w-[120px] truncate">{getCategoryName(product)}</td>
                    <td className="p-3 font-medium text-sm min-w-[80px]">
                      <CatalogQuantity product={product} view={stockView(product)} />
                    </td>

                    <td className="p-3 text-sm min-w-[100px]">₪{product.price || '-'}</td>
                    {elevated && <td className="p-3 text-sm min-w-[100px]">{costHidden ? '₪●●●' : `₪${product.cost || '-'}`}</td>}
                    <td className="p-3 text-sm max-w-[100px] min-w-[120px] truncate hidden md:table-cell">{product.location || '-'}</td>
                    <td className="p-3 min-w-[100px]">{getStatusBadge(product)}</td>
                    <td className="p-3 min-w-[150px]">
                      {elevated && <div className="flex gap-1">
                        <Button 
                          size="sm" 
                          variant="outline"
                          onClick={() => onEditProduct(product)}
                          title="ערוך מוצר"
                          className="h-7 w-7 p-0"
                        >
                          <Edit className="w-3 h-3" />
                        </Button>
                        
                        {/* Show approve button only for out of stock products that can be sent to supplier */}
                        {canApproveStock && product.quantity === 0 && canSendToSupplier(product.id) && (
                          <StockApprovalDialog
                            productName={product.name}
                            productId={product.id}
                            onApprove={(productId) => approveStock({ productId, productName: product.name })}
                            isApproving={isApproving}
                          >
                            <Button 
                              size="sm" 
                              variant="outline"
                              className="text-blue-600 hover:text-blue-700 h-7 w-7 p-0"
                              title="שלח לספק"
                            >
                              <Send className="w-3 h-3" />
                            </Button>
                          </StockApprovalDialog>
                        )}

                        {/* Procurement request button */}
                        <RequestQuotesButton
                          productId={product.id}
                          productName={product.name}
                          currentQuantity={product.quantity}
                          threshold={product.product_thresholds?.low_stock_threshold || 5}
                          existingRequestId={getActiveRequestId(product.id)}
                          size="sm"
                          className="h-7 w-7 p-0"
                        />
                        
                        <Button 
                          size="sm" 
                          variant="outline" 
                          className="text-red-600 hover:text-red-700 h-7 w-7 p-0"
                          onClick={() => onDeleteProduct(product)}
                          title="מחק מוצר"
                        >
                          <Trash2 className="w-3 h-3" />
                        </Button>
                      </div>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </CardContent>
    </Card>
  );
});

InventoryTable.displayName = 'InventoryTable';
