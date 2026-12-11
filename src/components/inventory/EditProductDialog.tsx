
import React, { useRef, useState } from 'react';
import { Dialog, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { LazyBarcodeScanner } from '@/components/ui/lazy-barcode-scanner';
import { useToast } from '@/hooks/use-toast';
import { supabase } from '@/integrations/supabase/client';
import { useBusiness } from '@/hooks/useBusiness';
import { useBusinessAccess } from '@/hooks/useBusinessAccess';
import { AddProductCategoryDialog } from '@/components/inventory/AddProductCategoryDialog';
import { SaleModal, SaleData } from '@/components/inventory/SaleModal';
import { PurchaseModal, PurchaseData } from '@/components/inventory/PurchaseModal';
import { rememberReversibleAction } from '@/hooks/useReversibleAction';
import { LEGACY_SALE_ATTRIBUTION_READY } from '@/lib/v2/employeeAttribution';
import { EDITOR_OPERATION, explicitPurchaseCost, planLegacyProductSave, purchaseCostFromInput, readLedgerActionId } from '@/lib/v2/legacyInventoryWrite';
import { STOCK_ADJUSTMENT_RPC_READY } from '@/lib/v2/inventoryFlags';
import { recordStockAdjustment } from '@/lib/v2/inventoryLifecycle';
import { LEGACY_SALE_ATOMIC_READY, legacySaleError, recordLegacySaleAtomic, resolveLegacySaleWrite } from '@/lib/v2/legacySaleAtomic';
import { TireProductEditor, type EditorTab } from '@/components/inventory/catalog/TireProductEditor';
import {
  canVerifyTechnical,
  confirmPerformanceSpec,
  confirmTechnicalSpec,
  loadActorName,
  loadManufacturers,
  loadModelsForBrand,
  loadTireSpec,
  registerManufacturer,
  registerTireModel,
  saveTireSpec,
  setProductManufacturer,
} from '@/lib/catalog/tireCatalogApi';
import { catalogErrorMessage, catalogLoadMessage, emptySpec, incompatibleModelPatch, registeredModelPatch, registrationErrorMessage, specConflicts, validateSpec, withRegisteredManufacturer, type SpecDraft } from '@/lib/catalog/tireCatalog';
import { useCategories } from '@/hooks/useCategories';
import { useAuth } from '@/hooks/useAuth';
import { useUserRole } from '@/hooks/useUserRole';
import type { Database } from '@/integrations/supabase/types';

// Extended product type that matches what InventoryTable passes
type Product = Database['public']['Tables']['products']['Row'] & {
  product_categories?: { name: string } | null;
  product_thresholds?: { low_stock_threshold: number } | null;
};

function sameOperationKey(
  current: { signature: string; key: string } | null,
  signature: string,
): { signature: string; key: string } {
  if (current?.signature === signature) return current;
  return { signature, key: crypto.randomUUID() };
}

interface EditProductDialogProps {
  product: Product | null;
  open: boolean;
  onOpenChange: (open: boolean) => void;
  onProductUpdated: () => void;
  showAgingSection?: boolean;
  position?: { index: number; total: number };
  onAdvance?: () => void;
  onRetreat?: () => void;
}

export const EditProductDialog: React.FC<EditProductDialogProps> = ({
  product,
  open,
  onOpenChange,
  onProductUpdated,
  showAgingSection = false,
  position,
  onAdvance,
  onRetreat,
}) => {
  const { toast } = useToast();
  const { business } = useBusiness();
  const { businessContext } = useBusinessAccess();
  const actingBusinessId = businessContext?.business_id ?? business?.id ?? null;
  const { user } = useAuth();
  const { permissions } = useUserRole();
  const { categories } = useCategories();
  const [loading, setLoading] = useState(false);
  const saveInFlight = useRef(false);
  const saleOperation = useRef<{ signature: string; key: string } | null>(null);
  const purchaseOperation = useRef<{ signature: string; key: string } | null>(null);
  const correctionOperation = useRef<{ signature: string; key: string } | null>(null);
  const [correctionReason, setCorrectionReason] = useState('');
  const [showAddCategory, setShowAddCategory] = useState(false);
  const [showBarcodeScanner, setShowBarcodeScanner] = useState(false);
  
  // Modal states for sale/purchase
  const [showSaleModal, setShowSaleModal] = useState(false);
  const [showPurchaseModal, setShowPurchaseModal] = useState(false);
  const [pendingQuantityDelta, setPendingQuantityDelta] = useState(0);
  
  const [formData, setFormData] = useState({
    name: product?.name || '',
    barcode: product?.barcode || '',
    quantity: product?.quantity || 0,
    price: product?.price || 0,
    cost: product?.cost ?? null,
    location: product?.location || '',
    expiration_date: product?.expiration_date || '',
    image: product?.image || '',
    product_category_id: product?.product_category_id || '',
    low_stock_threshold: 5,
    enable_whatsapp_supplier_notification: product?.enable_whatsapp_supplier_notification || false,
    brandId: product?.brand_id || '',
  });
  const [tab, setTab] = useState<EditorTab>('general');
  const [brandQuery, setBrandQuery] = useState('');
  const [modelQuery, setModelQuery] = useState('');
  const [brands, setBrands] = useState<Array<{ id: string; name: string }>>([]);
  const [aliases, setAliases] = useState<Array<{ brandId: string; alias: string }>>([]);
  const [models, setModels] = useState<Array<{ id: string; brandId: string; name: string }>>([]);
  const [modelAliases, setModelAliases] = useState<Array<{ modelId: string; alias: string }>>([]);
  const [manufacturerStatus, setManufacturerStatus] = useState<'loading' | 'error' | 'ready'>('loading');
  const [modelStatus, setModelStatus] = useState<'loading' | 'error' | 'ready'>('ready');
  const [persistedSpec, setPersistedSpec] = useState<SpecDraft | null>(null);
  const [spec, setSpec] = useState<SpecDraft | null>(null);
  const [canVerify, setCanVerify] = useState(false);
  const [checkedTechnical, setCheckedTechnical] = useState(false);
  const [checkedPerformance, setCheckedPerformance] = useState(false);
  const [catalogError, setCatalogError] = useState<string | null>(null);
  const [actorName, setActorName] = useState<string | null>(null);
  const [performanceActorName, setPerformanceActorName] = useState<string | null>(null);
  const specRef = useRef<SpecDraft | null>(null);
  const persistedRef = useRef<SpecDraft | null>(null);
  const expectedBrandRef = useRef<string | null>(null);
  const expectedBrandProductRef = useRef<string | null>(null);
  specRef.current = spec;
  persistedRef.current = persistedSpec;

  React.useEffect(() => {
    if (product) {
      // Fetch threshold from product_thresholds table
      const fetchThreshold = async () => {
        const { data: thresholdData } = await supabase
          .from('product_thresholds')
          .select('low_stock_threshold')
          .eq('product_id', product.id)
          .single();

        setFormData({
          name: product.name || '',
          barcode: product.barcode || '',
          quantity: product.quantity || 0,
          price: product.price || 0,
          cost: product.cost ?? null,
          location: product.location || '',
          expiration_date: product.expiration_date || '',
          image: product.image || '',
          product_category_id: product.product_category_id || '',
          low_stock_threshold: thresholdData?.low_stock_threshold || 5,
          enable_whatsapp_supplier_notification: product.enable_whatsapp_supplier_notification || false,
          brandId: product.brand_id || '',
        });
        setCorrectionReason('');
      };

      if (expectedBrandProductRef.current !== product.id) {
        expectedBrandProductRef.current = product.id;
        expectedBrandRef.current = product.brand_id ?? null;
      }
      fetchThreshold();
      setTab('general');
      setCatalogError(null);
      setCheckedTechnical(false);
      setCheckedPerformance(false);
    }
  }, [product]);

  React.useEffect(() => {
    if (!product) return;
    let cancelled = false;
    setManufacturerStatus('loading');
    void loadManufacturers().then((result) => {
      if (cancelled) return;
      if (result.brandError) {
        setManufacturerStatus('error');
        setCatalogError(catalogLoadMessage('manufacturers'));
        return;
      }
      setBrands(result.brands);
      setAliases(result.aliases);
      setManufacturerStatus('ready');
      if (result.aliasError) setCatalogError('שמות היצרנים נטענו. חיפוש לפי כינוי אינו זמין כרגע.');
    });
    return () => { cancelled = true; };
  }, [product?.id]);

  React.useEffect(() => {
    if (!product || !actingBusinessId) return;
    void loadTireSpec(actingBusinessId, product.id).then(async (loaded) => {
      setPersistedSpec(loaded);
      setSpec(loaded);
      setActorName(await loadActorName(loaded?.verifiedBy ?? null));
      setPerformanceActorName(await loadActorName(loaded?.performanceVerifiedBy ?? null));
    }).catch((error) => setCatalogError(catalogErrorMessage(error)));
    void canVerifyTechnical(actingBusinessId).then(setCanVerify).catch(() => setCanVerify(false));
  }, [product, actingBusinessId]);

  React.useEffect(() => {
    const brandId = formData.brandId;
    if (!brandId) {
      setModels([]);
      setModelAliases([]);
      setModelStatus('ready');
      return;
    }
    let cancelled = false;
    setModels([]);
    setModelAliases([]);
    setModelStatus('loading');
    void loadModelsForBrand(brandId).then((result) => {
      if (cancelled) return;
      if (result.error) {
        setModelStatus('error');
        setCatalogError(catalogLoadMessage('models'));
        return;
      }
      setModels(result.models);
      setModelAliases(result.modelAliases);
      setModelStatus('ready');
    });
    return () => { cancelled = true; };
  }, [formData.brandId]);

  const handleBarcodeScanned = (barcode: string) => {
    setFormData(prev => ({ ...prev, barcode }));
    setShowBarcodeScanner(false);
    toast({
      title: "ברקוד נסרק בהצלחה",
      description: `ברקוד: ${barcode}`,
    });
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!product || !actingBusinessId) return;

    const oldQuantity = product.quantity || 0;
    const newQuantity = formData.quantity;
    const quantityDiff = newQuantity - oldQuantity;

    // If quantity changed, open appropriate modal
    if (quantityDiff < 0) {
      // Sale - quantity decreased
      setPendingQuantityDelta(quantityDiff);
      setShowSaleModal(true);
      return;
    } else if (quantityDiff > 0) {
      // Purchase - quantity increased
      setPendingQuantityDelta(quantityDiff);
      setShowPurchaseModal(true);
      return;
    }

    // No quantity change - save normally
    await saveProduct();
  };

  const saveProduct = async (saleData?: SaleData, purchaseData?: PurchaseData, correctionReasonText?: string, closeAfter = true) => {
    if (!product || !actingBusinessId || !user?.id) return;
    if (saveInFlight.current) return false;
    saveInFlight.current = true;

    setLoading(true);
    console.log('Starting product update with data:', formData);
    const persisted: string[] = [];

    try {
      const oldQuantity = product.quantity || 0;
      const newQuantity = formData.quantity;
      const quantityDiff = newQuantity - oldQuantity;

      const updateData: any = {
        name: formData.name,
        barcode: formData.barcode || null,
        price: formData.price || null,
        cost: explicitPurchaseCost(formData.cost, product.cost ?? null),
        location: formData.location || null,
        expiration_date: formData.expiration_date || null,
        image: formData.image || null,
        product_category_id: formData.product_category_id || null,
        enable_whatsapp_supplier_notification: formData.enable_whatsapp_supplier_notification,
        updated_at: new Date().toISOString(),
      };
      const expectedBrand = expectedBrandRef.current;
      const brandChanged = (formData.brandId || null) !== (expectedBrand || null);
      if (brandChanged && !persistedRef.current) updateData.brand_id = formData.brandId || null;

      const plan = planLegacyProductSave({
        businessId: actingBusinessId,
        productId: product.id,
        oldQuantity,
        newQuantity,
        listUnitIls: product.price == null ? null : Number(product.price),
        costSnapshotIls: product.cost == null ? null : Number(product.cost),
        sale: saleData ? { saleTotalIls: saleData.saleTotalIls, notes: saleData.notes } : null,
        purchase: purchaseData
          ? {
              purchaseUnitIls: purchaseData.purchaseUnitIls,
              purchaseTotalIls: purchaseData.purchaseTotalIls,
              supplierId: purchaseData.supplierId ?? null,
              notes: purchaseData.notes,
            }
          : null,
        correctionReason: correctionReasonText,
      });
      if (plan.error) throw new Error(plan.error);

      let stockPosted: 'remove' | 'add' | 'adjust' | null = null;
      if (plan.stock) {
        const stock = plan.stock;
        const salespersonEmployeeId = saleData?.salespersonEmployeeId ?? null;
        const signature = JSON.stringify({
          productId: plan.productId,
          actionType: stock.actionType,
          quantityChanged: stock.quantityChanged,
          saleTotal: stock.saleTotalIls ?? null,
          purchaseUnit: stock.purchaseUnitIls ?? null,
          supplierId: stock.supplierId ?? null,
          notes: stock.notes,
          salespersonEmployeeId,
        });
        const slot = stock.actionType === 'remove'
          ? saleOperation
          : stock.actionType === 'add'
            ? purchaseOperation
            : correctionOperation;
        const operation = sameOperationKey(slot.current, signature);
        slot.current = operation;
        if (stock.actionType === 'remove') {
          const route = resolveLegacySaleWrite({
            atomicReady: LEGACY_SALE_ATOMIC_READY,
            attributionReady: LEGACY_SALE_ATTRIBUTION_READY,
            salespersonEmployeeId,
          });
          if (route.mode === 'blocked') throw new Error(route.error);
          if (route.mode === 'atomic') {
            let result;
            try {
              result = await recordLegacySaleAtomic({
                businessId: plan.businessId,
                productId: plan.productId,
                quantitySold: Math.abs(stock.quantityChanged),
                saleTotalIls: stock.saleTotalIls ?? 0,
                notes: stock.notes,
                salespersonEmployeeId: route.salespersonEmployeeId,
                idempotencyKey: operation.key,
              });
            } catch (error) {
              const message = error instanceof Error ? error.message : '';
              if (/[\u0590-\u05FF]/.test(message)) throw error;
              throw new Error(legacySaleError(error));
            }
            stockPosted = 'remove';
            rememberReversibleAction({
              action_id: result.action_id,
              product_name: product.name,
              quantity: Math.abs(stock.quantityChanged),
              action_type: 'sale',
              created_at: new Date().toISOString(),
            });
          }
        }
        if (stockPosted === null && stock.actionType === 'adjust' && STOCK_ADJUSTMENT_RPC_READY) {
          await recordStockAdjustment({
            businessId: plan.businessId,
            productId: plan.productId,
            quantityChanged: stock.quantityChanged,
            idempotencyKey: operation.key,
            reason: stock.notes ?? '',
          });
          stockPosted = 'adjust';
        }
        if (stockPosted === null) {
        const { data: ledger, error: stockError } = await supabase.rpc('execute_inventory_transaction', {
          p_business_id: plan.businessId,
          p_user_id: user.id,
          p_product_id: plan.productId,
          p_action_type: stock.actionType,
          p_quantity_changed: stock.quantityChanged,
          p_sale_total_ils: stock.saleTotalIls,
          p_sale_unit_ils: stock.saleUnitIls,
          p_list_unit_ils: stock.listUnitIls ?? undefined,
          p_discount_ils: stock.discountIls ?? undefined,
          p_discount_percent: stock.discountPercent ?? undefined,
          p_cost_snapshot_ils: stock.costSnapshotIls,
          p_purchase_unit_ils: stock.purchaseUnitIls,
          p_purchase_total_ils: stock.purchaseTotalIls,
          p_supplier_id: stock.supplierId ?? undefined,
          p_notes: stock.notes,
          p_source: 'legacy_product_editor',
          p_reference_type: EDITOR_OPERATION,
          p_reference_id: operation.key,
        });
        if (stockError) throw stockError;
        stockPosted = stock.actionType;
        const actionId = readLedgerActionId(ledger);
        if (stock.actionType === 'remove' && actionId) {
          rememberReversibleAction({
            action_id: actionId,
            product_name: product.name,
            quantity: Math.abs(stock.quantityChanged),
            action_type: 'sale',
            created_at: new Date().toISOString(),
          });
        }
        }
      }

      const metadata = { ...updateData };
      if (plan.metadataOmitsCost) delete metadata.cost;
      console.log('Updating product with data:', metadata);

      const { error: productError } = await supabase
        .from('products')
        .update(metadata)
        .eq('id', product.id)
        .eq('business_id', actingBusinessId);

      if (productError) {
        console.error('Product update error:', productError);
        if (stockPosted === 'remove') {
          toast({
            title: 'המכירה נרשמה',
            description: 'פרטי המוצר לא נשמרו. המלאי והתנועה כבר עודכנו.',
            variant: 'destructive',
          });
          onProductUpdated();
          return false;
        }
        if (stockPosted === 'add') {
          toast({
            title: 'הקליטה נרשמה',
            description: 'פרטי המוצר לא נשמרו. המלאי והתנועה כבר עודכנו.',
            variant: 'destructive',
          });
          onProductUpdated();
          return false;
        }
        if (stockPosted === 'adjust') {
          toast({
            title: 'התיקון נרשם',
            description: 'פרטי המוצר לא נשמרו. המלאי והתנועה כבר עודכנו.',
            variant: 'destructive',
          });
          onProductUpdated();
          return false;
        }
        throw productError;
      }

      console.log('Product updated successfully, now updating threshold:', formData.low_stock_threshold);

      // Update or insert threshold
      const { error: thresholdError } = await supabase
        .from('product_thresholds')
        .upsert({
          product_id: product.id,
          business_id: actingBusinessId,
          low_stock_threshold: formData.low_stock_threshold,
          updated_at: new Date().toISOString(),
        }, {
          onConflict: 'product_id'
        });

      if (thresholdError) console.error('Threshold update error:', thresholdError);

      persisted.push('פרטי המוצר');
      if (thresholdError) {
        toast({
          title: 'שמירה חלקית',
          description: 'פרטי המוצר נשמרו. סף המלאי הנמוך לא נשמר. אפשר לנסות שוב בלי לרשום מחדש תנועת מלאי.',
          variant: 'destructive',
        });
        onProductUpdated();
        return false;
      }
      try {
        if (brandChanged && persistedRef.current) {
          await setProductManufacturer(actingBusinessId, product.id, formData.brandId || null, true, expectedBrand);
          expectedBrandRef.current = formData.brandId || null;
          persisted.push('היצרן');
        }
      } catch (error) {
        toast({
          title: 'שמירה חלקית',
          description: `נשמר: ${persisted.join(', ')}. תיקון היצרן נכשל ולא הושלם. ${catalogErrorMessage(error)}`,
          variant: 'destructive',
        });
        onProductUpdated();
        return false;
      }
      const draft = specRef.current;
      if (draft) {
        const validation = validateSpec(draft);
        if (validation) throw new Error(validation);
        const modelBrand = models.find((model) => model.id === draft.tireModelId)?.brandId ?? null;
        const blocking = specConflicts(draft, modelBrand, formData.brandId || null)
          .some((conflict) => conflict.code === 'oem_text' || conflict.code === 'cross_manufacturer');
        if (blocking) throw new Error('יש סתירה במפרט. היא לא יושבה אוטומטית.');
        try {
          const savedSpec = await saveTireSpec(actingBusinessId, product.id, persistedRef.current, draft);
          setPersistedSpec(savedSpec);
          setSpec(savedSpec);
          persisted.push('מפרט הצמיג');
        } catch (error) {
          toast({
            title: 'שמירה חלקית',
            description: `נשמר: ${persisted.join(', ')}. מפרט הצמיג לא נשמר. ${catalogErrorMessage(error)} הקלט שנשאר במסך לא נמחק.`,
            variant: 'destructive',
          });
          onProductUpdated();
          return false;
        }
      }

      onProductUpdated();
      toast({
        title: "מוצר עודכן בהצלחה",
        description: stockPosted === 'adjust'
          ? 'נרשם תיקון מלאי'
          : quantityDiff !== 0 
          ? quantityDiff < 0 
            ? `נרשמה מכירה של ${Math.abs(quantityDiff)} יחידות`
            : `נרשמה קנייה של ${quantityDiff} יחידות`
          : "הפרטים נשמרו במערכת",
      });
      if (stockPosted === 'adjust') setCorrectionReason('');

      if (closeAfter) onOpenChange(false);
      return true;
    } catch (error) {
      console.error('Error updating product:', error);
      const message = error instanceof Error ? error.message : '';
      const detail = /[\u0590-\u05FF]/.test(message) ? message : catalogErrorMessage(error) || legacySaleError(error);
      const saved = persisted.length ? `נשמר: ${persisted.join(', ')}. ` : '';
      toast({
        title: persisted.length ? 'שמירה חלקית' : 'שגיאה בעדכון המוצר',
        description: `${saved}${detail}`,
        variant: "destructive",
      });
      return false;
    } finally {
      saveInFlight.current = false;
      setLoading(false);
    }
  };

  const handleSaleConfirm = (data: SaleData) => {
    setShowSaleModal(false);
    saveProduct(data, undefined);
  };

  const handlePurchaseConfirm = (data: PurchaseData) => {
    setShowPurchaseModal(false);
    saveProduct(undefined, data);
  };

  return (
    <>
      <Dialog open={open} onOpenChange={onOpenChange}>
        <DialogContent className="flex h-[92vh] max-h-[92vh] max-w-6xl flex-col gap-0 overflow-hidden p-4 sm:p-5" dir="rtl">
          <DialogHeader className="mb-3 shrink-0">
            <DialogTitle className="text-lg sm:text-xl">עריכת מוצר</DialogTitle>
          </DialogHeader>
          <form onSubmit={handleSubmit} className="flex min-h-0 flex-1 flex-col">
            <TireProductEditor
              productName={product?.name || ''}
              barcode={formData.barcode}
              tab={tab}
              onTab={setTab}
              general={{ ...formData, correctionReason, quantityChanged: !!product && formData.quantity !== (product.quantity || 0) }}
              onGeneral={(patch) => {
                if ('correctionReason' in patch) setCorrectionReason(patch.correctionReason || '');
                const { correctionReason: _ignored, quantityChanged: _changed, ...rest } = patch;
                if ('cost' in rest) {
                  const parsed = purchaseCostFromInput(rest.cost == null ? '' : String(rest.cost));
                  if (Number.isNaN(parsed)) delete rest.cost;
                  else rest.cost = parsed;
                }
                if (Object.keys(rest).length > 0) setFormData((current) => ({ ...current, ...rest }));
              }}
              categories={categories}
              onAddCategory={business?.business_category_id ? () => setShowAddCategory(true) : undefined}
              onScan={() => setShowBarcodeScanner(true)}
              brands={brands}
              aliases={aliases}
              modelAliases={modelAliases}
              manufacturerStatus={manufacturerStatus}
              modelStatus={modelStatus}
              brandQuery={brandQuery}
              onBrandQuery={setBrandQuery}
              models={models}
              modelQuery={modelQuery}
              onModelQuery={setModelQuery}
              spec={spec}
              drafting={spec != null && persistedSpec == null}
              onStartTire={() => { setSpec(emptySpec()); setTab('technical'); }}
              onSpec={(patch) => setSpec((current) => current ? { ...current, ...patch } : current)}
              actorName={actorName}
              performanceActorName={performanceActorName}
              canVerify={canVerify}
              canRegisterModel={permissions.isPlatformAdmin || permissions.canEditProducts || businessContext?.is_owner === true || businessContext?.user_role === 'OWNER' || businessContext?.user_role === 'admin'}
              onRegisterManufacturer={async (name, aliasList) => {
                if (!actingBusinessId) throw new Error('לא נמצא עסק מקושר. המוצר לא נשמר.');
                const registered = await registerManufacturer(actingBusinessId, name, aliasList).catch((error) => {
                  throw new Error(registrationErrorMessage(error));
                });
                const previousBrandId = formData.brandId;
                setFormData((current) => withRegisteredManufacturer(current, registered.id));
                setSpec((current) => {
                  const patch = incompatibleModelPatch(registered.id, previousBrandId, current, models);
                  return current && patch ? { ...current, ...patch } : current;
                });
                setBrands((current) => current.some((brand) => brand.id === registered.id) ? current : [...current, { id: registered.id, name: registered.name }].sort((a, b) => a.name.localeCompare(b.name)));
                const refreshed = await loadManufacturers();
                if (!refreshed.brandError) {
                  setBrands(refreshed.brands);
                  setAliases(refreshed.aliases);
                  setManufacturerStatus('ready');
                }
                toast({
                  title: registered.outcome === 'created' ? 'היצרן נרשם ונבחר' : 'היצרן כבר היה קיים ונבחר',
                  description: 'המוצר עצמו לא נשמר והמפרט לא אומת.',
                });
              }}
              onRegisterModel={async (name, aliasList) => {
                if (!actingBusinessId || !formData.brandId) throw new Error('בחרו יצרן לפני רישום דגם. המוצר לא נשמר.');
                const brandId = formData.brandId;
                const registered = await registerTireModel(actingBusinessId, brandId, name, aliasList).catch((error) => {
                  throw new Error(registrationErrorMessage(error));
                });
                setSpec((current) => current ? { ...current, ...registeredModelPatch(registered) } : current);
                setModels((current) => current.some((model) => model.id === registered.id) ? current : [...current, { id: registered.id, brandId, name: registered.name }]);
                const refreshed = await loadModelsForBrand(brandId);
                if (!refreshed.error) {
                  setModels(refreshed.models);
                  setModelAliases(refreshed.modelAliases);
                  setModelStatus('ready');
                }
                toast({
                  title: registered.outcome === 'created' ? 'הדגם נרשם ונבחר' : 'הדגם כבר היה קיים ונבחר',
                  description: 'שאר שדות המוצר לא נשמרו והמפרט לא אומת.',
                });
              }}
              checkedTechnical={checkedTechnical}
              checkedPerformance={checkedPerformance}
              onCheckedTechnical={setCheckedTechnical}
              onCheckedPerformance={setCheckedPerformance}
              onConfirmTechnical={(state) => { void (async () => {
                if (!product || !actingBusinessId || !specRef.current) return;
                setLoading(true);
                try {
                  const saved = await confirmTechnicalSpec(actingBusinessId, product.id, persistedRef.current, specRef.current, state);
                  setPersistedSpec(saved);
                  setSpec(saved);
                  setActorName(await loadActorName(saved.verifiedBy));
                  setCheckedTechnical(false);
                  toast({ title: 'האימות הטכני נשמר', description: 'המאמת והזמן נרשמו בשרת.' });
                } catch (error) {
                  const recoverable = error instanceof Error && 'recoverableSpec' in error
                    ? (error as Error & { recoverableSpec?: SpecDraft | null }).recoverableSpec
                    : null;
                  if (recoverable) setPersistedSpec(recoverable);
                  toast({ title: 'האימות לא נשמר', description: catalogErrorMessage(error), variant: 'destructive' });
                } finally { setLoading(false); }
              })(); }}
              onConfirmPerformance={(state) => { void (async () => {
                if (!product || !actingBusinessId || !specRef.current) return;
                setLoading(true);
                try {
                  const saved = await confirmPerformanceSpec(actingBusinessId, product.id, persistedRef.current, specRef.current, state);
                  setPersistedSpec(saved);
                  setSpec(saved);
                  setPerformanceActorName(await loadActorName(saved.performanceVerifiedBy));
                  setCheckedPerformance(false);
                  toast({ title: 'אימות הביצועים נשמר', description: 'המאמת והזמן נרשמו בשרת.' });
                } catch (error) {
                  const recoverable = error instanceof Error && 'recoverableSpec' in error
                    ? (error as Error & { recoverableSpec?: SpecDraft | null }).recoverableSpec
                    : null;
                  if (recoverable) setPersistedSpec(recoverable);
                  toast({ title: 'האימות לא נשמר', description: catalogErrorMessage(error), variant: 'destructive' });
                } finally { setLoading(false); }
              })(); }}
              loading={loading}
              catalogError={catalogError}
              positionLabel={position ? `מוצר ${position.index + 1} מתוך ${position.total}` : ''}
              onPrevious={onRetreat ? () => { if (window.confirm('לעבור למוצר אחר בלי לשמור שינויים?')) onRetreat(); } : undefined}
              onNext={onAdvance ? () => { if (window.confirm('לעבור למוצר אחר בלי לשמור שינויים?')) onAdvance(); } : undefined}
              onCancel={() => {
                if (window.confirm('לסגור בלי לשמור שינויים שטרם נשמרו?')) onOpenChange(false);
              }}
              onSave={() => { void handleSubmit({ preventDefault() {} } as React.FormEvent); }}
              onSaveNext={() => {
                if (product && formData.quantity !== (product.quantity || 0)) {
                  void handleSubmit({ preventDefault() {} } as React.FormEvent);
                  return;
                }
                void (async () => {
                  const saved = await saveProduct(undefined, undefined, correctionReason.trim() || undefined, false);
                  if (!saved) return;
                  if (position && position.index + 1 >= position.total) {
                    toast({ title: 'נשמר', description: 'אין מוצר נוסף ברשימה המסוננת.' });
                    return;
                  }
                  if (onAdvance) onAdvance();
                  else toast({ title: 'נשמר', description: 'אין מוצר נוסף ברשימה המסוננת.' });
                })();
              }}
              showAging={showAgingSection}
            />
            <button type="submit" className="hidden" aria-hidden tabIndex={-1} />
          </form>
        </DialogContent>
      </Dialog>

      {/* Barcode Scanner Dialog */}
      <LazyBarcodeScanner
        open={showBarcodeScanner}
        onClose={() => setShowBarcodeScanner(false)}
        onBarcodeScanned={handleBarcodeScanned}
      />

      {/* Add Category Dialog */}
      {business?.business_category_id && (
        <AddProductCategoryDialog
          open={showAddCategory}
          onOpenChange={setShowAddCategory}
          businessCategoryId={business.business_category_id}
        />
      )}

      {/* Sale Modal - when quantity decreased */}
      {product && (
        <SaleModal
          open={showSaleModal}
          onOpenChange={(open) => {
            setShowSaleModal(open);
            if (!open) {
              // Reset quantity if user cancels
              setFormData(prev => ({ ...prev, quantity: product.quantity || 0 }));
            }
          }}
          onConfirm={handleSaleConfirm}
          quantitySold={Math.abs(pendingQuantityDelta)}
          productName={product.name}
          listPrice={Number(product.price) || 0}
          costPrice={Number(product.cost) || 0}
          isLoading={loading}
        />
      )}

      {/* Purchase Modal - when quantity increased */}
      {product && (
        <PurchaseModal
          open={showPurchaseModal}
          onOpenChange={(open) => {
            setShowPurchaseModal(open);
            if (!open) {
              // Reset quantity if user cancels
              setFormData(prev => ({ ...prev, quantity: product.quantity || 0 }));
            }
          }}
          onConfirm={handlePurchaseConfirm}
          quantityAdded={pendingQuantityDelta}
          productName={product.name}
          currentCost={Number(product.cost) || 0}
          currentQuantity={product.quantity || 0}
          defaultSupplierId={product.supplier_id}
          isLoading={loading}
        />
      )}
    </>
  );
};
