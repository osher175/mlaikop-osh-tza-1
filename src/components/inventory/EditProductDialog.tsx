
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
  loadProductBrandId,
  loadProductEditorFields,
  runBudgeted,
  saveTireSpec,
  setProductManufacturer,
} from '@/lib/catalog/tireCatalogApi';
import { CATALOG_CONFLICT_MESSAGE, SAVE_OUTCOME_MESSAGE, beginSave, buildSpecWrite, catalogErrorMessage, catalogLoadMessage, catalogSaveDecision, completedStage, conflictSavedLabels, decideUncertainFollowUp, editorSessionReset, emptySpec, incompatibleModelPatch, initialCatalogConflictSession, isDefinitiveConflict, keepTechnicalInspection, mayStillBeRunning, needsReconcile, planEditorSave, saveCompletion, planTechnicalVerification, productMetadataPatch, recordCatalogConflict, reconcilePersistedBrand, refreshCatalogConflict, registeredModelPatch, registrationErrorMessage, reopenCatalogProduct, reuseOperationKey, sameBrand, skippedStage, specConflicts, thresholdWriteNeeded, UNCERTAIN_OVERLAP_MS, validateSpec, withRegisteredManufacturer, type SpecDraft, type StageTiming } from '@/lib/catalog/tireCatalog';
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
  return reuseOperationKey(current, signature, crypto.randomUUID());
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
  const formProductIdRef = useRef<string | null>(null);
  const technicalIntentRef = useRef(false);
  const technicalClearedRef = useRef(false);
  const persistedRef = useRef<SpecDraft | null>(null);
  const expectedBrandRef = useRef<string | null>(null);
  const expectedBrandProductRef = useRef<string | null>(null);
  const thresholdLoadedRef = useRef<number | null>(null);
  const thresholdHydratedRef = useRef<number | null>(null);
  const conflictSessionRef = useRef(initialCatalogConflictSession());
  const uncertainHoldRef = useRef<{
    at: number;
    productId: string;
    kind: 'product' | 'threshold' | 'manufacturer' | 'spec' | 'technical_confirmation' | 'performance';
    brandId?: string | null;
    state?: 'partial' | 'verified';
  } | null>(null);
  specRef.current = spec;
  persistedRef.current = persistedSpec;
  const openProductId = open && product?.id ? product.id : null;
  if (conflictSessionRef.current.openedProductId !== openProductId) {
    conflictSessionRef.current = reopenCatalogProduct(conflictSessionRef.current, openProductId);
    expectedBrandRef.current = null;
    if (persistedSpec || spec) {
      setPersistedSpec(null);
      setSpec(null);
    }
  }

  React.useEffect(() => {
    if (!product) {
      formProductIdRef.current = null;
      technicalIntentRef.current = false;
      technicalClearedRef.current = false;
      expectedBrandProductRef.current = null;
      expectedBrandRef.current = null;
      thresholdLoadedRef.current = null;
      thresholdHydratedRef.current = null;
      return;
    }
    if (!editorSessionReset(formProductIdRef.current, product.id)) return;
    formProductIdRef.current = product.id;
    technicalIntentRef.current = false;
    technicalClearedRef.current = false;
    if (uncertainHoldRef.current?.productId !== product.id) uncertainHoldRef.current = null;
    expectedBrandProductRef.current = product.id;
    const fetchThreshold = async () => {
      const { data: thresholdData } = await supabase
        .from('product_thresholds')
        .select('low_stock_threshold')
        .eq('product_id', product.id)
        .maybeSingle();
      const loaded = typeof thresholdData?.low_stock_threshold === 'number' ? thresholdData.low_stock_threshold : null;
      const shown = loaded ?? 5;
      thresholdLoadedRef.current = loaded;
      thresholdHydratedRef.current = shown;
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
        low_stock_threshold: shown,
        enable_whatsapp_supplier_notification: product.enable_whatsapp_supplier_notification || false,
        brandId: product.brand_id || '',
      });
      setCorrectionReason('');
    };
    fetchThreshold();
    setTab('general');
    setCatalogError(null);
    setCheckedTechnical(false);
    setCheckedPerformance(false);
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
    if (!open || !product || !actingBusinessId) return;
    const productId = product.id;
    let cancelled = false;
    void (async () => {
      try {
        const [loaded, brandId] = await Promise.all([
          loadTireSpec(actingBusinessId, productId),
          loadProductBrandId(actingBusinessId, productId),
        ]);
        if (cancelled || conflictSessionRef.current.openedProductId !== productId) return;
        conflictSessionRef.current = refreshCatalogConflict(conflictSessionRef.current, productId, {
          ok: true,
          brandId,
          specUpdatedAt: loaded?.updatedAt ?? null,
        });
        if (conflictSessionRef.current.tokens?.ready) expectedBrandRef.current = conflictSessionRef.current.tokens.brandId;
        setPersistedSpec(loaded);
        setSpec(loaded);
        setActorName(await loadActorName(loaded?.verifiedBy ?? null));
        setPerformanceActorName(await loadActorName(loaded?.performanceVerifiedBy ?? null));
      } catch (error) {
        if (cancelled || conflictSessionRef.current.openedProductId !== productId) return;
        conflictSessionRef.current = refreshCatalogConflict(conflictSessionRef.current, productId, { ok: false });
        setCatalogError(catalogErrorMessage(error));
      }
    })();
    void canVerifyTechnical(actingBusinessId).then((allowed) => {
      if (!cancelled) setCanVerify(allowed);
    }).catch(() => { if (!cancelled) setCanVerify(false); });
    return () => { cancelled = true; };
  }, [open, product?.id, actingBusinessId]);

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
    if (!beginSave(saveInFlight.current).started) return false;
    saveInFlight.current = true;

    setLoading(true);
    console.log('Starting product update with data:', formData);
    const persisted: string[] = [];

    try {
      const saveDecision = catalogSaveDecision(conflictSessionRef.current, product.id);
      if (saveDecision !== 'allow') {
        toast({
          title: 'השמירה לא הושלמה',
          description: saveDecision === 'blocked'
            ? `${CATALOG_CONFLICT_MESSAGE} הטיוטה במסך נשמרה.`
            : 'המוצר לא רוענן מהשרת. השמירה לא נשלחה, והטיוטה נשמרה.',
          variant: 'destructive',
        });
        return false;
      }
      const oldQuantity = product.quantity || 0;
      const newQuantity = formData.quantity;
      const quantityDiff = newQuantity - oldQuantity;

      const resolvedCost = explicitPurchaseCost(formData.cost, product.cost ?? null);
      const metadataPatch = productMetadataPatch(
        {
          name: product.name,
          barcode: product.barcode,
          price: product.price,
          cost: product.cost,
          location: product.location,
          expirationDate: product.expiration_date,
          image: product.image,
          categoryId: product.product_category_id,
          whatsapp: product.enable_whatsapp_supplier_notification,
        },
        {
          name: formData.name,
          barcode: formData.barcode,
          price: formData.price,
          cost: formData.cost,
          location: formData.location,
          expirationDate: formData.expiration_date,
          image: formData.image,
          categoryId: formData.product_category_id,
          whatsapp: formData.enable_whatsapp_supplier_notification,
        },
        resolvedCost,
      );
      const timings: StageTiming[] = [];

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

      const draftForPlan = specRef.current;
      let adoptedVerification: 'verified' | 'partial' | null = null;
      let reconciledSpec: SpecDraft | null = null;
      const hold = uncertainHoldRef.current;
      if (hold && hold.productId === product.id) {
        let read: 'applied' | 'previous' | 'unknown' = 'unknown';
        if (hold.kind === 'manufacturer') {
          const brand = await loadProductBrandId(actingBusinessId, product.id).catch(() => undefined);
          read = brand === undefined ? 'unknown' : sameBrand(brand, hold.brandId ?? null) ? 'applied' : 'previous';
        } else if (hold.kind === 'technical_confirmation' && draftForPlan && hold.state) {
          const spec = await loadTireSpec(actingBusinessId, product.id).catch(() => null);
          reconciledSpec = spec;
          read = spec && spec.verificationState === hold.state && spec.verifiedAt && spec.verifiedBy && keepTechnicalInspection(true, spec, draftForPlan)
            ? 'applied' : spec ? 'previous' : 'unknown';
        } else if (hold.kind === 'spec' && draftForPlan) {
          const spec = await loadTireSpec(actingBusinessId, product.id).catch(() => null);
          reconciledSpec = spec;
          read = spec ? (buildSpecWrite(spec, draftForPlan).changed ? 'previous' : 'applied') : 'unknown';
        } else if (hold.kind === 'product') {
          const row = await loadProductEditorFields(actingBusinessId, product.id).catch(() => null);
          if (row) {
            const pending = productMetadataPatch({
              name: row.name, barcode: row.barcode, price: row.price, cost: row.cost, location: row.location,
              expirationDate: row.expiration_date, image: row.image, categoryId: row.product_category_id,
              whatsapp: row.enable_whatsapp_supplier_notification,
            }, {
              name: formData.name, barcode: formData.barcode, price: formData.price, cost: formData.cost,
              location: formData.location, expirationDate: formData.expiration_date, image: formData.image,
              categoryId: formData.product_category_id, whatsapp: formData.enable_whatsapp_supplier_notification,
            }, resolvedCost);
            read = Object.keys(pending).length === 0 ? 'applied' : 'previous';
          }
        }
        const decision = decideUncertainFollowUp(read, hold.at, Date.now());
        if (decision === 'hold') {
          if (reconciledSpec) setPersistedSpec(reconciledSpec);
          if (hold.kind !== 'performance') {
            const heldStage = hold.kind === 'threshold' ? 'threshold' : hold.kind === 'product' ? 'product' : hold.kind === 'manufacturer' ? 'manufacturer' : hold.kind === 'spec' ? 'spec' : 'technical_confirmation';
            timings.push(completedStage(heldStage, hold.at, 'held'));
          }
          toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'הפעולה הקודמת עדיין לא הוכרעה. לא נשלחה בקשה נוספת.' });
          return false;
        }
        if (decision === 'adopt' && hold.kind === 'technical_confirmation' && hold.state) {
          adoptedVerification = hold.state;
          setCheckedTechnical(false);
          const spec = await loadTireSpec(actingBusinessId, product.id).catch(() => null);
          if (spec) {
            setPersistedSpec(spec);
            setSpec((current) => current ? { ...current, verificationState: spec.verificationState, verifiedAt: spec.verifiedAt, verifiedBy: spec.verifiedBy, updatedAt: spec.updatedAt } : spec);
          }
        }
        uncertainHoldRef.current = null;
      }

      const stockStarted = Date.now();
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
      timings.push(plan.stock ? completedStage('stock', stockStarted) : skippedStage('stock'));

      const draft = specRef.current;
      const previousSpec = reconciledSpec ?? persistedRef.current;
      if (reconciledSpec) setPersistedSpec(reconciledSpec);
      const fullSpecChanged = Boolean(draft) && (previousSpec ? buildSpecWrite(previousSpec, draft!).changed : true);
      const modelBrand = draft ? models.find((model) => model.id === draft.tireModelId)?.brandId ?? null : null;
      const blockingConflict = Boolean(draft) && specConflicts(draft!, modelBrand, formData.brandId || null)
        .some((conflict) => conflict.code === 'oem_text' || conflict.code === 'cross_manufacturer');
      const verificationPlan = planTechnicalVerification({
        requested: adoptedVerification ? false : checkedTechnical,
        canVerify,
        draft,
        blockingConflict,
      });
      const specChanged = verificationPlan.outcome === 'verify' ? false : fullSpecChanged;
      let storedBrandId = expectedBrandRef.current;
      if (!sameBrand(storedBrandId, formData.brandId) && previousSpec) {
        const brandStarted = Date.now();
        try {
          storedBrandId = await loadProductBrandId(actingBusinessId, product.id);
          if (sameBrand(storedBrandId, formData.brandId)) {
            expectedBrandRef.current = storedBrandId;
            timings.push(skippedStage('manufacturer'));
          }
        } catch (error) {
          timings.push(completedStage('manufacturer', brandStarted, 'failed'));
          toast({
            title: 'השמירה לא הושלמה',
            description: catalogErrorMessage(error),
            variant: 'destructive',
          });
          return false;
        }
      }
      const catalogPlan = planEditorSave({
        storedBrandId,
        selectedBrandId: formData.brandId,
        specExists: Boolean(previousSpec),
        metadataPatch,
        thresholdChanged: thresholdWriteNeeded(thresholdLoadedRef.current, thresholdHydratedRef.current, formData.low_stock_threshold),
        specChanged,
        omitCost: plan.metadataOmitsCost,
        technicalVerification: verificationPlan.state,
      });

      const failProduct = (description: string) => {
        if (stockPosted === 'remove') {
          toast({ title: 'המכירה נרשמה', description: 'פרטי המוצר לא נשמרו. המלאי והתנועה כבר עודכנו.', variant: 'destructive' });
        } else if (stockPosted === 'add') {
          toast({ title: 'הקליטה נרשמה', description: 'פרטי המוצר לא נשמרו. המלאי והתנועה כבר עודכנו.', variant: 'destructive' });
        } else if (stockPosted === 'adjust') {
          toast({ title: 'התיקון נרשם', description: 'פרטי המוצר לא נשמרו. המלאי והתנועה כבר עודכנו.', variant: 'destructive' });
        } else {
          toast({ title: 'שגיאה בעדכון המוצר', description, variant: 'destructive' });
        }
        if (stockPosted) onProductUpdated();
        return false as const;
      };

      if (!catalogPlan.updateProduct) timings.push(skippedStage('product'));
      else {
        const productStarted = Date.now();
        const metadata = { ...catalogPlan.productPatch, updated_at: new Date().toISOString() };
        try {
          await runBudgeted(async (signal) => {
            const { error: productError } = await supabase
              .from('products')
              .update(metadata)
              .eq('id', product.id)
              .eq('business_id', actingBusinessId)
              .abortSignal(signal);
            if (productError) throw new Error(`${productError.code ?? ''} ${productError.message}`.trim());
          });
          if (Object.prototype.hasOwnProperty.call(catalogPlan.productPatch, 'brand_id')) {
            expectedBrandRef.current = catalogPlan.requestedBrandId;
          }
          timings.push(completedStage('product', productStarted));
          persisted.push('פרטי המוצר');
        } catch (error) {
          let applied = false;
          if (needsReconcile(error)) {
            const reloaded = await loadProductEditorFields(actingBusinessId, product.id).catch(() => null);
            if (reloaded) {
              const pending = productMetadataPatch(
                {
                  name: reloaded.name,
                  barcode: reloaded.barcode,
                  price: reloaded.price,
                  cost: reloaded.cost,
                  location: reloaded.location,
                  expirationDate: reloaded.expiration_date,
                  image: reloaded.image,
                  categoryId: reloaded.product_category_id,
                  whatsapp: reloaded.enable_whatsapp_supplier_notification,
                },
                {
                  name: formData.name,
                  barcode: formData.barcode,
                  price: formData.price,
                  cost: formData.cost,
                  location: formData.location,
                  expirationDate: formData.expiration_date,
                  image: formData.image,
                  categoryId: formData.product_category_id,
                  whatsapp: formData.enable_whatsapp_supplier_notification,
                },
                resolvedCost,
              );
              if (plan.metadataOmitsCost) delete pending.cost;
              for (const key of Object.keys(pending)) {
                if (!Object.prototype.hasOwnProperty.call(catalogPlan.productPatch, key)) delete pending[key];
              }
              const brandOk = !Object.prototype.hasOwnProperty.call(catalogPlan.productPatch, 'brand_id')
                || sameBrand(reloaded.brand_id, catalogPlan.requestedBrandId);
              applied = Object.keys(pending).length === 0 && brandOk;
              if (applied && Object.prototype.hasOwnProperty.call(catalogPlan.productPatch, 'brand_id')) {
                expectedBrandRef.current = catalogPlan.requestedBrandId;
              }
            }
          }
          if (!applied) {
            timings.push(completedStage('product', productStarted, mayStillBeRunning(error) ? 'held' : 'failed'));
            if (mayStillBeRunning(error)) {
              uncertainHoldRef.current = { at: Date.now(), productId: product.id, kind: 'product' };
              toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'פרטי המוצר לא אושרו. לא נשלחה כתיבה נוספת.' });
              return false;
            }
            return failProduct(catalogErrorMessage(error));
          }
          timings.push(completedStage('product', productStarted, 'reconciled'));
          persisted.push('פרטי המוצר');
        }
      }

      if (!catalogPlan.saveThreshold) timings.push(skippedStage('threshold'));
      else {
        const thresholdStarted = Date.now();
        try {
          await runBudgeted(async (signal) => {
            const { error: thresholdError } = await supabase
              .from('product_thresholds')
              .upsert({
                product_id: product.id,
                business_id: actingBusinessId,
                low_stock_threshold: formData.low_stock_threshold,
                updated_at: new Date().toISOString(),
              }, { onConflict: 'product_id' })
              .abortSignal(signal);
            if (thresholdError) throw new Error(`${thresholdError.code ?? ''} ${thresholdError.message}`.trim());
          });
          thresholdLoadedRef.current = formData.low_stock_threshold;
          thresholdHydratedRef.current = formData.low_stock_threshold;
          timings.push(completedStage('threshold', thresholdStarted));
          persisted.push('סף המלאי');
        } catch (error) {
          timings.push(completedStage('threshold', thresholdStarted, mayStillBeRunning(error) ? 'held' : 'failed'));
          if (mayStillBeRunning(error)) {
            uncertainHoldRef.current = { at: Date.now(), productId: product.id, kind: 'threshold' };
            toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'סף המלאי לא אושר. לא נשלחה כתיבה נוספת.' });
            return false;
          }
          const saved = persisted.length ? `נשמר: ${persisted.join(', ')}. ` : '';
          toast({
            title: 'שמירה חלקית',
            description: `${saved}סף המלאי הנמוך לא נשמר. אפשר לנסות שוב בלי לרשום מחדש תנועת מלאי. ${catalogErrorMessage(error)}`,
            variant: 'destructive',
          });
          if (persisted.length || stockPosted) onProductUpdated();
          return false;
        }
      }

      if (!catalogPlan.manufacturerRpc) {
        if (!timings.some((timing) => timing.stage === 'manufacturer')) timings.push(skippedStage('manufacturer'));
      } else {
        const manufacturerStarted = Date.now();
        try {
          await setProductManufacturer(
            actingBusinessId,
            product.id,
            catalogPlan.requestedBrandId,
            true,
            catalogPlan.expectedBrandId,
          );
          expectedBrandRef.current = catalogPlan.requestedBrandId;
          timings.push(completedStage('manufacturer', manufacturerStarted));
          persisted.push('היצרן');
        } catch (error) {
          if (isDefinitiveConflict(error)) {
            const saved = conflictSavedLabels(persisted, stockPosted);
            const reported = recordCatalogConflict(conflictSessionRef.current, product.id, saved, 'תיקון היצרן לא הושלם.', 'save');
            conflictSessionRef.current = reported.session;
            timings.push(completedStage('manufacturer', manufacturerStarted, 'failed'));
            toast({ title: reported.title, description: reported.description, variant: 'destructive' });
            if (saved.length) onProductUpdated();
            return false;
          }
          let outcome: 'applied' | 'not_applied' | 'unknown' = 'not_applied';
          if (needsReconcile(error)) {
            const reloaded = await loadProductBrandId(actingBusinessId, product.id).catch(() => undefined);
            outcome = reconcilePersistedBrand(catalogPlan.requestedBrandId, reloaded);
            if (reloaded !== undefined) expectedBrandRef.current = reloaded;
          }
          if (outcome === 'applied') {
            expectedBrandRef.current = catalogPlan.requestedBrandId;
            timings.push(completedStage('manufacturer', manufacturerStarted, 'reconciled'));
            persisted.push('היצרן');
          } else if (mayStillBeRunning(error)) {
            uncertainHoldRef.current = { at: Date.now(), productId: product.id, kind: 'manufacturer', brandId: catalogPlan.requestedBrandId };
            timings.push(completedStage('manufacturer', manufacturerStarted, 'held'));
            toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'תיקון היצרן לא אושר. לא נשלחה בקשת תיקון נוספת.' });
            return false;
          } else {
            timings.push(completedStage('manufacturer', manufacturerStarted, 'failed'));
            const saved = persisted.length ? `נשמר: ${persisted.join(', ')}. ` : '';
            toast({
              title: persisted.length ? 'שמירה חלקית' : 'השמירה לא הושלמה',
              description: `${saved}תיקון היצרן לא הושלם. ${catalogErrorMessage(error)} הטיוטה במסך נשמרה.`,
              variant: 'destructive',
            });
            if (persisted.length || stockPosted) onProductUpdated();
            return false;
          }
        }
      }

      if (!catalogPlan.saveSpec || !draft) timings.push(skippedStage('spec'));
      else {
        const validation = validateSpec(draft);
        if (validation) throw new Error(validation);
        const modelBrand = models.find((model) => model.id === draft.tireModelId)?.brandId ?? null;
        const blocking = specConflicts(draft, modelBrand, catalogPlan.requestedBrandId)
          .some((conflict) => conflict.code === 'oem_text' || conflict.code === 'cross_manufacturer');
        if (blocking) throw new Error('יש סתירה במפרט. היא לא יושבה אוטומטית.');
        const specStarted = Date.now();
        try {
          const savedSpec = await runBudgeted((signal) => saveTireSpec(actingBusinessId, product.id, previousSpec, draft, signal));
          setPersistedSpec(savedSpec);
          setSpec(savedSpec);
          timings.push(completedStage('spec', specStarted));
          persisted.push('מפרט הצמיג');
        } catch (error) {
          if (isDefinitiveConflict(error)) {
            const saved = conflictSavedLabels(persisted, stockPosted);
            const reported = recordCatalogConflict(conflictSessionRef.current, product.id, saved, 'מפרט הצמיג לא נשמר.', 'save');
            conflictSessionRef.current = reported.session;
            timings.push(completedStage('spec', specStarted, 'failed'));
            toast({ title: reported.title, description: reported.description, variant: 'destructive' });
            if (saved.length) onProductUpdated();
            return false;
          }
          let applied = false;
          if (needsReconcile(error)) {
            const reloaded = await loadTireSpec(actingBusinessId, product.id).catch(() => null);
            applied = Boolean(reloaded) && !buildSpecWrite(reloaded!, draft).changed;
            if (applied && reloaded) {
              setPersistedSpec(reloaded);
              setSpec(reloaded);
            }
          }
          if (!applied) {
            timings.push(completedStage('spec', specStarted, mayStillBeRunning(error) ? 'held' : 'failed'));
            if (mayStillBeRunning(error)) {
              uncertainHoldRef.current = { at: Date.now(), productId: product.id, kind: 'spec' };
              toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'מפרט הצמיג לא אושר. לא נשלחה כתיבה נוספת, והטיוטה נשארה במסך.' });
              return false;
            }
            const saved = persisted.length ? `נשמר: ${persisted.join(', ')}. ` : '';
            toast({
              title: 'שמירה חלקית',
              description: `${saved}מפרט הצמיג לא נשמר. ${catalogErrorMessage(error)} הקלט שנשאר במסך לא נמחק.`,
              variant: 'destructive',
            });
            if (persisted.length || stockPosted) onProductUpdated();
            return false;
          }
          timings.push(completedStage('spec', specStarted, 'reconciled'));
          persisted.push('מפרט הצמיג');
        }
      }

      let verificationResult: 'verified' | 'partial' | null = adoptedVerification;
      if (verificationPlan.outcome === 'unauthorized' || verificationPlan.outcome === 'not_allowed') {
        timings.push(skippedStage('technical_confirmation'));
        toast({
          title: persisted.length || stockPosted ? SAVE_OUTCOME_MESSAGE.verificationFailed : 'האימות לא נשמר',
          description: verificationPlan.outcome === 'unauthorized'
            ? 'אין הרשאה לפעולה הזו.'
            : blockingConflict
              ? 'יש סתירה במפרט. היא לא יושבה אוטומטית.'
              : 'אי אפשר לאמת מפרט ריק.',
          variant: 'destructive',
        });
        if (persisted.length || stockPosted) onProductUpdated();
        return false;
      }
      if (!catalogPlan.technicalVerification || !draft) timings.push(skippedStage('technical_confirmation'));
      else {
        const validation = validateSpec(draft);
        if (validation) throw new Error(validation);
        if (blockingConflict) throw new Error('יש סתירה במפרט. היא לא יושבה אוטומטית.');
        const confirmationStarted = Date.now();
        try {
          const confirmed = await confirmTechnicalSpec(actingBusinessId, product.id, previousSpec, draft, catalogPlan.technicalVerification);
          if (confirmed.verificationState !== catalogPlan.technicalVerification || !confirmed.verifiedAt || !confirmed.verifiedBy) {
            throw new Error('האימות לא נרשם בשרת.');
          }
          setPersistedSpec(confirmed);
          setSpec(confirmed);
          setCheckedTechnical(false);
          technicalIntentRef.current = false;
          technicalClearedRef.current = false;
          setActorName(await loadActorName(confirmed.verifiedBy));
          verificationResult = confirmed.verificationState;
          timings.push(completedStage('technical_confirmation', confirmationStarted));
          persisted.push('אימות טכני');
        } catch (error) {
          if (isDefinitiveConflict(error)) {
            const saved = conflictSavedLabels(persisted, stockPosted);
            const reported = recordCatalogConflict(conflictSessionRef.current, product.id, saved, 'האימות לא נשמר.', 'verification');
            conflictSessionRef.current = reported.session;
            timings.push(completedStage('technical_confirmation', confirmationStarted, 'failed'));
            toast({ title: reported.title, description: reported.description, variant: 'destructive' });
            if (saved.length) onProductUpdated();
            return false;
          }
          const recoverable = error instanceof Error && 'recoverableSpec' in error
            ? (error as Error & { recoverableSpec?: SpecDraft | null }).recoverableSpec
            : null;
          if (recoverable) setPersistedSpec(recoverable);
          timings.push(completedStage('technical_confirmation', confirmationStarted, mayStillBeRunning(error) ? 'held' : 'failed'));
          if (mayStillBeRunning(error)) {
            uncertainHoldRef.current = { at: Date.now(), productId: product.id, kind: 'technical_confirmation', state: catalogPlan.technicalVerification };
            toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'האימות לא אושר. לא נשלחה בקשת אימות נוספת, והטיוטה נשארה במסך.' });
            return false;
          }
          toast({
            title: persisted.length || stockPosted ? SAVE_OUTCOME_MESSAGE.verificationFailed : 'האימות לא נשמר',
            description: catalogErrorMessage(error),
            variant: 'destructive',
          });
          if (persisted.length || stockPosted) onProductUpdated();
          return false;
        }
      }

      if (persisted.length || stockPosted || verificationResult) onProductUpdated();
      const wrote = persisted.length > 0 || stockPosted != null;
      const completion = saveCompletion({
        verification: verificationResult,
        wrote,
        inspectionChecked: checkedTechnical,
        inspectionCleared: technicalClearedRef.current && !verificationResult,
      });
      const stockDescription = stockPosted === 'adjust'
        ? 'נרשם תיקון מלאי'
        : quantityDiff !== 0
          ? quantityDiff < 0
            ? `נרשמה מכירה של ${Math.abs(quantityDiff)} יחידות`
            : `נרשמה קנייה של ${quantityDiff} יחידות`
          : null;
      toast({
        title: completion.title,
        description: [completion.description, stockDescription].filter(Boolean).join(' '),
        variant: completion.tone === 'warning' ? 'destructive' : undefined,
      });
      if (completion.tone === 'success') technicalClearedRef.current = false;
      if (stockPosted === 'adjust') setCorrectionReason('');
      console.info('editor save stages', timings.map((item) => `${item.stage}:${item.action}:${item.ms}ms`).join(' '));

      if (closeAfter) onOpenChange(false);
      return true;
    } catch (error) {
      console.error('Error updating product:', error);
      if (isDefinitiveConflict(error)) {
        const reported = recordCatalogConflict(conflictSessionRef.current, product.id, persisted, '', 'save');
        conflictSessionRef.current = reported.session;
        toast({ title: reported.title, description: reported.description, variant: 'destructive' });
        if (persisted.length) onProductUpdated();
        return false;
      }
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
              onSpec={(patch) => {
                const current = specRef.current;
                if (current && checkedTechnical && !keepTechnicalInspection(true, current, { ...current, ...patch })) {
                  if (technicalIntentRef.current) technicalClearedRef.current = true;
                  setCheckedTechnical(false);
                }
                setSpec((value) => value ? { ...value, ...patch } : value);
              }}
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
                  if (!current || !patch) return current;
                  if (checkedTechnical && !keepTechnicalInspection(true, current, { ...current, ...patch })) {
                    if (technicalIntentRef.current) technicalClearedRef.current = true;
                    setCheckedTechnical(false);
                  }
                  return { ...current, ...patch };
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
                setSpec((current) => {
                  if (!current) return current;
                  const next = { ...current, ...registeredModelPatch(registered) };
                  if (checkedTechnical && !keepTechnicalInspection(true, current, next)) {
                    if (technicalIntentRef.current) technicalClearedRef.current = true;
                    setCheckedTechnical(false);
                  }
                  return next;
                });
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
              onCheckedTechnical={(checked) => {
                setCheckedTechnical(checked);
                technicalIntentRef.current = checked;
                if (checked) technicalClearedRef.current = false;
              }}
              onCheckedPerformance={setCheckedPerformance}
              onConfirmPerformance={(state) => { void (async () => {
                if (!product || !actingBusinessId || !specRef.current) return;
                const performanceDecision = catalogSaveDecision(conflictSessionRef.current, product.id);
                if (performanceDecision !== 'allow') {
                  toast({
                    title: 'האימות לא נשמר',
                    description: performanceDecision === 'blocked'
                      ? `${CATALOG_CONFLICT_MESSAGE} הטיוטה במסך נשמרה.`
                      : 'המוצר לא רוענן מהשרת. האימות לא נשלח, והטיוטה נשמרה.',
                    variant: 'destructive',
                  });
                  return;
                }
                const pending = uncertainHoldRef.current;
                if (pending && pending.productId === product.id && Date.now() - pending.at < UNCERTAIN_OVERLAP_MS) {
                  toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'הפעולה הקודמת עדיין לא הוכרעה. לא נשלחה בקשת אימות נוספת.' });
                  return;
                }
                if (!beginSave(saveInFlight.current).started) return;
                saveInFlight.current = true;
                setLoading(true);
                try {
                  const saved = await confirmPerformanceSpec(actingBusinessId, product.id, persistedRef.current, specRef.current, state);
                  setPersistedSpec(saved);
                  setSpec(saved);
                  setPerformanceActorName(await loadActorName(saved.performanceVerifiedBy));
                  setCheckedPerformance(false);
                  uncertainHoldRef.current = null;
                  toast({ title: 'אימות הביצועים נשמר', description: 'המאמת והזמן נרשמו בשרת.' });
                } catch (error) {
                  if (isDefinitiveConflict(error)) {
                    const reported = recordCatalogConflict(conflictSessionRef.current, product.id, [], 'אימות הביצועים לא נשמר.', 'verification');
                    conflictSessionRef.current = reported.session;
                    toast({ title: reported.title, description: reported.description, variant: 'destructive' });
                    return;
                  }
                  const recoverable = error instanceof Error && 'recoverableSpec' in error
                    ? (error as Error & { recoverableSpec?: SpecDraft | null }).recoverableSpec
                    : null;
                  if (recoverable) setPersistedSpec(recoverable);
                  if (mayStillBeRunning(error)) {
                    uncertainHoldRef.current = { at: Date.now(), productId: product.id, kind: 'performance' };
                    toast({ title: SAVE_OUTCOME_MESSAGE.uncertain, description: 'אימות הביצועים לא אושר. לא נשלחה בקשה נוספת.' });
                  } else {
                    toast({ title: 'האימות לא נשמר', description: catalogErrorMessage(error), variant: 'destructive' });
                  }
                } finally { saveInFlight.current = false; setLoading(false); }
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
