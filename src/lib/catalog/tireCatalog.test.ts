import assert from 'node:assert/strict';
import {
  SPEED_RATINGS,
  advanceAfterSave,
  buildSpecWrite,
  concurrencyTokenAfterFailure,
  emptySpec,
  isStale,
  matchesCatalogFilter,
  missingPerformanceFields,
  missingTechnicalFields,
  performanceCanBeVerified,
  performanceCompleteness,
  catalogLoadMessage,
  incompatibleModelPatch,
  manufacturerListState,
  registeredModelPatch,
  registrationErrorMessage,
  searchableManufacturer,
  specConflicts,
  SAVE_OUTCOME_MESSAGE,
  UNCERTAIN_OVERLAP_MS,
  beginSave,
  CATALOG_CONFLICT_MESSAGE,
  catalogConflictBlocksSave,
  catalogErrorMessage,
  catalogSaveDecision,
  completedStage,
  conflictSavedLabels,
  followCatalogSave,
  initialCatalogConflictSession,
  isDefinitiveConflict,
  noteCatalogConflict,
  recordCatalogConflict,
  refreshCatalogConflict,
  reopenCatalogProduct,
  confirmationOwnsTechnicalWrite,
  decideUncertainFollowUp,
  acceptedTechnicalConfirmation,
  editorSessionReset,
  keepTechnicalInspection,
  saveCompletion,
  mayStillBeRunning,
  needsReconcile,
  planEditorSave,
  planExplicitConfirmation,
  planTechnicalVerification,
  productMetadataPatch,
  reconcilePersistedBrand,
  reuseOperationKey,
  SAVE_STAGE_BUDGET_MS,
  settleSave,
  skippedStage,
  stagePlanTimings,
  thresholdWriteNeeded,
  withRegisteredManufacturer,
  speedRank,
  stockMatches,
  technicalCompleteness,
  triToBoolean,
  validateSpec,
  type SpecDraft,
} from './tireCatalog.ts';

const verified = { ...emptySpec(), verificationState: 'verified' as const, widthMm: 295, aspectRatio: 30, rimInch: 21, construction: 'R' as const, loadIndex: 102, speedRating: 'Y' };

assert.equal(triToBoolean('unknown'), null);
assert.equal(triToBoolean('no'), false);
assert.notEqual(triToBoolean('unknown'), false);
assert.ok(speedRank('H') > speedRank('U'));
assert.ok(speedRank('H') < speedRank('V'));
assert.deepEqual(SPEED_RATINGS.includes('A1' as never), false);
assert.equal(validateSpec({ ...emptySpec(), speedRating: '(Y)' }), 'קוד המהירות אינו אחד מהערכים שהמסד מקבל');
assert.equal(validateSpec({ ...emptySpec(), widthMm: 0 }), 'רוחב חייב להיות בין 1 ל-999');
assert.equal(validateSpec({ ...emptySpec(), loadIndexSecondary: 98 }), 'קוד עומס משני דורש קוד עומס ראשי');

const sku = buildSpecWrite(verified, { ...verified, internalSku: 'SKU-1' });
assert.equal(sku.columns.internal_sku, 'SKU-1');
assert.equal('verification_state' in sku.columns, false);
for (const column of ['verified_at', 'verified_by', 'verification_provenance', 'performance_verified_by']) {
  assert.equal(column in sku.columns, false);
}

const invalidated = buildSpecWrite(verified, { ...verified, loadIndexSecondary: 98 });
assert.equal(invalidated.columns.verification_state, 'unverified');
assert.equal(invalidated.columns.load_index_secondary, 98);

const performance = buildSpecWrite(verified, { ...verified, wetGrip: 'A', euApplicability: 'applicable' });
assert.equal('verification_state' in performance.columns, false);
assert.equal(performance.columns.wet_grip_class, 'A');
const confirmedPerformance = {
  ...verified,
  performanceState: 'partial' as const,
  euApplicability: 'applicable' as const,
  wetGrip: 'A',
  fuel: 'C',
  noiseDb: 67,
  noiseClass: 'A' as const,
  euEvidence: 'label' as const,
};
const clearedPerformance = buildSpecWrite(confirmedPerformance, { ...confirmedPerformance, wetGrip: 'B' });
assert.equal(clearedPerformance.columns.performance_verification_state, 'unverified');
assert.equal('verification_state' in clearedPerformance.columns, false);

const notApplicable = buildSpecWrite(emptySpec(), { ...emptySpec(), euApplicability: 'not_applicable', wetGrip: 'A' });
assert.equal(notApplicable.columns.wet_grip_class, undefined);
assert.equal(notApplicable.columns.eu_label_applicability, 'not_applicable');

assert.equal(matchesCatalogFilter(null, 'missing_technical'), false);
assert.equal(matchesCatalogFilter(null, 'technical_unverified'), false);
assert.equal(matchesCatalogFilter(emptySpec(), 'performance_unresolved'), true);
assert.equal(technicalCompleteness(verified).filled, 6);
assert.equal(performanceCompleteness(emptySpec()).unresolved, true);
assert.equal(performanceCompleteness({ ...emptySpec(), euApplicability: 'not_applicable', utqgApplicability: 'not_applicable' }).filled, 7);
assert.equal(performanceCanBeVerified({ ...emptySpec(), euApplicability: 'not_applicable', utqgApplicability: 'not_applicable' }), true);
assert.deepEqual(missingPerformanceFields({
  ...emptySpec(),
  euApplicability: 'applicable',
  wetGrip: 'A',
  fuel: 'B',
  noiseDb: 71,
  noiseClass: 'B',
  utqgApplicability: 'applicable',
  utqgTraction: 'A',
  utqgTemperature: 'A',
  utqgTreadwear: 320,
}), []);
assert.deepEqual(missingTechnicalFields({ ...emptySpec(), widthMm: 205 }), ['חתך', 'קוטר', 'מבנה', 'קוד עומס', 'קוד מהירות']);
assert.ok(missingPerformanceFields(emptySpec()).includes('רלוונטיות תווית EU'));
assert.equal(missingPerformanceFields({ ...emptySpec(), euApplicability: 'not_applicable', utqgApplicability: 'not_applicable' }).length, 0);
assert.equal(performanceCanBeVerified({ ...emptySpec(), euApplicability: 'applicable', wetGrip: 'A', fuel: 'B', noiseDb: 71, noiseClass: 'B', euEvidence: 'label', utqgApplicability: 'unknown' }), false);

const failed = advanceAfterSave(false, 0, 3);
assert.equal(failed.advance, false);
assert.equal(failed.reason, 'save_failed');
assert.equal(advanceAfterSave(true, 2, 3).reason, 'last');
assert.equal(advanceAfterSave(true, 1, 3).advance, true);

assert.equal(specConflicts({ ...emptySpec(), tireModelId: 'model', modelName: 'Pilot' }, 'other-brand', 'brand').some((item) => item.code === 'cross_manufacturer'), true);
assert.equal(specConflicts({ ...emptySpec(), modelName: 'ישן' }, null, 'brand').some((item) => item.code === 'unresolved_model'), true);
assert.equal(searchableManufacturer([{ id: 'b', name: 'Continental' }], [{ brandId: 'b', alias: 'קונטיננטל' }], 'קונטי').length, 1);
assert.equal(manufacturerListState('error', 0), 'error');
assert.equal(manufacturerListState('ready', 0), 'empty');
assert.equal(manufacturerListState('loading', 0), 'loading');
assert.equal(manufacturerListState('ready', 2), 'ready');
assert.equal(catalogLoadMessage('manufacturers').includes('אינה רשימה ריקה'), true);
assert.equal(incompatibleModelPatch('next', 'current', { tireModelId: 'm', modelName: 'Pilot' }, [{ id: 'm', brandId: 'current' }])?.tireModelId, null);
assert.equal(incompatibleModelPatch('next', 'current', { tireModelId: null, modelName: 'שם ישן' }, []), null);
assert.equal(incompatibleModelPatch('same', 'same', { tireModelId: 'm', modelName: 'Pilot' }, [{ id: 'm', brandId: 'same' }]), null);
const kept = withRegisteredManufacturer({ brandId: '', name: 'טיוטה', quantity: 4 }, 'new-brand');
assert.equal(kept.brandId, 'new-brand');
assert.equal(kept.name, 'טיוטה');
assert.equal(kept.quantity, 4);
const modelPatch = registeredModelPatch({ id: 'model', name: 'Pilot' });
assert.deepEqual(Object.keys(modelPatch).sort(), ['modelName', 'tireModelId']);
assert.equal(registrationErrorMessage(new Error('manufacturer name is ambiguous')).includes('לא אוחדו'), true);
assert.equal(registrationErrorMessage(new Error('new alias cannot be attached to an existing identity')).includes('כינוי חדש'), true);
assert.equal(registrationErrorMessage(new Error('Not authorized for this business')).includes('אין הרשאה'), true);
assert.equal(stockMatches(5, 5, 'lowStock'), true);
assert.equal(stockMatches(6, 5, 'inStock'), true);
assert.equal(stockMatches(0, 5, 'outOfStock'), true);
assert.equal(concurrencyTokenAfterFailure('loaded', 'newer', null), 'loaded');
assert.equal(concurrencyTokenAfterFailure('loaded', 'newer', 'own-write'), 'loaded');
assert.equal(concurrencyTokenAfterFailure('loaded', 'own-write', 'own-write'), 'own-write');
assert.equal(isStale('loaded', 'own-write'), true);

const continental = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const technical = {
  ...emptySpec(),
  tireModelId: 'model',
  modelName: 'Eco Contact 6',
  widthMm: 195,
  aspectRatio: 65,
  rimInch: 15,
  construction: 'R' as const,
  loadIndex: 91,
  speedRating: 'V' as const,
};
const storedProduct = {
  name: 'Continental Eco Contact 6',
  barcode: '4019238055887',
  price: 320,
  cost: 180,
  location: null,
  expirationDate: null,
  image: null,
  categoryId: null,
  whatsapp: false,
};
const sameDraft = {
  name: storedProduct.name,
  barcode: storedProduct.barcode,
  price: storedProduct.price,
  cost: storedProduct.cost,
  location: '',
  expirationDate: '',
  image: '',
  categoryId: '',
  whatsapp: false,
};
const unchangedPatch = productMetadataPatch(storedProduct, sameDraft, storedProduct.cost);
const unchanged = planEditorSave({
  storedBrandId: continental,
  selectedBrandId: continental.toUpperCase(),
  specExists: true,
  metadataPatch: unchangedPatch,
  thresholdChanged: thresholdWriteNeeded(5, 5, 5),
  specChanged: false,
  omitCost: false,
});
assert.equal(technicalCompleteness(technical).filled, 6);
assert.equal(performanceCompleteness(technical).filled, 0);
assert.equal(technical.euApplicability, 'unknown');
assert.equal(technical.utqgApplicability, 'unknown');
assert.equal(unchanged.updateProduct, false);
assert.equal(unchanged.manufacturerRpc, false);
assert.equal(unchanged.saveSpec, false);
assert.equal(unchanged.technicalVerification, null);
assert.equal(unchanged.confirmPerformance, false);
assert.equal(specConflicts(technical, null, continental).some((item) => item.code === 'cross_manufacturer'), false);
const technicalOnly = planExplicitConfirmation('technical', '2026-12-13T07:00:00.000Z');
assert.equal(technicalOnly.ok, true);
if (technicalOnly.ok) {
  assert.equal(technicalOnly.technical, true);
  assert.equal(technicalOnly.performance, false);
  assert.equal(technicalOnly.expectedUpdatedAt, '2026-12-13T07:00:00.000Z');
}

const partialPerformance = { ...technical, euApplicability: 'applicable' as const, wetGrip: 'C' };
assert.equal(performanceCompleteness(partialPerformance).unresolved, true);
assert.equal(performanceCompleteness(partialPerformance).filled > 0, true);
assert.equal(buildSpecWrite(technical, partialPerformance).columns.wet_grip_class, 'C');
assert.equal(buildSpecWrite(technical, partialPerformance).columns.verification_state, undefined);
assert.equal(buildSpecWrite(technical, partialPerformance).columns.performance_verification_state, undefined);
const partialPlan = planEditorSave({
  storedBrandId: continental,
  selectedBrandId: continental,
  specExists: true,
  metadataPatch: unchangedPatch,
  thresholdChanged: false,
  specChanged: true,
  omitCost: false,
});
assert.equal(partialPlan.manufacturerRpc, false);
assert.equal(partialPlan.confirmPerformance, false);
assert.equal(partialPlan.saveSpec, true);

const completePerformance = {
  ...technical,
  euApplicability: 'applicable' as const,
  wetGrip: 'A',
  fuel: 'B',
  noiseDb: 71,
  noiseClass: 'B',
  euEvidence: 'label' as const,
  utqgApplicability: 'not_applicable' as const,
};
assert.equal(performanceCanBeVerified(completePerformance), true);
assert.equal(planEditorSave({
  storedBrandId: continental,
  selectedBrandId: continental,
  specExists: true,
  metadataPatch: unchangedPatch,
  thresholdChanged: false,
  specChanged: buildSpecWrite(technical, completePerformance).changed,
  omitCost: false,
}).technicalVerification, null);

const laterPerformance = planEditorSave({
  storedBrandId: continental,
  selectedBrandId: continental,
  specExists: true,
  metadataPatch: unchangedPatch,
  thresholdChanged: false,
  specChanged: true,
  omitCost: false,
});
assert.equal(laterPerformance.saveSpec, true);
assert.equal(laterPerformance.manufacturerRpc, false);
assert.equal(laterPerformance.updateProduct, false);

assert.equal(unchanged.saveThreshold, false);
const reopen = stagePlanTimings({
  stock: false,
  product: unchanged.updateProduct,
  threshold: unchanged.saveThreshold,
  manufacturer: unchanged.manufacturerRpc,
  spec: unchanged.saveSpec,
  technical_confirmation: false,
});
assert.deepEqual(reopen.map((item) => item.action), ['skipped', 'skipped', 'skipped', 'skipped', 'skipped', 'skipped']);
assert.ok(reopen.every((item) => item.ms === 0));

const reverify = planExplicitConfirmation('technical', 'persisted-token');
assert.equal(reverify.ok && reverify.expectedUpdatedAt, 'persisted-token');
assert.equal(planExplicitConfirmation('performance', null).ok, false);

const technicalWrite = buildSpecWrite(technical, { ...technical, widthMm: 205 });
assert.equal(technicalWrite.columns.width_mm, 205);
assert.equal(technicalWrite.columns.wet_grip_class, undefined);
const performanceWrite = buildSpecWrite(technical, { ...partialPerformance });
assert.equal(performanceWrite.columns.width_mm, undefined);
assert.equal(performanceWrite.columns.wet_grip_class, 'C');
const combinedWrite = buildSpecWrite(technical, { ...partialPerformance, widthMm: 205 });
assert.equal(combinedWrite.columns.width_mm, 205);
assert.equal(combinedWrite.columns.wet_grip_class, 'C');

const registered = planEditorSave({
  storedBrandId: continental,
  selectedBrandId: continental,
  specExists: true,
  metadataPatch: unchangedPatch,
  thresholdChanged: false,
  specChanged: false,
  omitCost: false,
});
assert.equal(registered.manufacturerRpc, false);
const realManufacturerChange = planEditorSave({
  storedBrandId: continental,
  selectedBrandId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  specExists: true,
  metadataPatch: unchangedPatch,
  thresholdChanged: false,
  specChanged: false,
  omitCost: false,
});
assert.equal(realManufacturerChange.manufacturerRpc, true);
assert.equal(realManufacturerChange.expectedBrandId, continental);
assert.equal(Object.prototype.hasOwnProperty.call(realManufacturerChange.productPatch, 'brand_id'), false);
const directBrand = planEditorSave({
  storedBrandId: null,
  selectedBrandId: continental,
  specExists: false,
  metadataPatch: {},
  thresholdChanged: false,
  specChanged: false,
  omitCost: false,
});
assert.equal(directBrand.manufacturerRpc, false);
assert.equal(directBrand.productPatch.brand_id, continental);

assert.equal(catalogErrorMessage(new Error('40001 manufacturer changed before correction')), CATALOG_CONFLICT_MESSAGE);
assert.equal(catalogErrorMessage(new Error('PT409 manufacturer changed before correction')), CATALOG_CONFLICT_MESSAGE);
assert.equal(catalogErrorMessage(new Error('PT409 specification changed before confirmation')), CATALOG_CONFLICT_MESSAGE);
assert.equal(isDefinitiveConflict(new Error('PT409 manufacturer changed before correction')), true);
assert.equal(isDefinitiveConflict(new Error('40001 specification changed before confirmation')), true);
assert.equal(isDefinitiveConflict(new Error('specification or brand changed before verification')), true);
assert.equal(catalogErrorMessage(new Error('specification or brand changed before verification')), CATALOG_CONFLICT_MESSAGE);
const postgrestConflict = { code: 'PT409', message: 'manufacturer changed before correction', details: '', hint: '' };
assert.equal(isDefinitiveConflict(postgrestConflict), true);
assert.equal(catalogErrorMessage(postgrestConflict), CATALOG_CONFLICT_MESSAGE);
assert.equal(needsReconcile(postgrestConflict), false);
assert.equal(mayStillBeRunning(postgrestConflict), false);
assert.equal(isDefinitiveConflict({ code: 'PT409', message: 'conflict' }), true);
assert.equal(isDefinitiveConflict({ error: { code: '40001', message: 'manufacturer changed before correction' } }), true);
const coded = new Error('conflict') as Error & { code?: string };
coded.code = 'PT409';
assert.equal(isDefinitiveConflict(coded), true);
assert.equal(isDefinitiveConflict({ code: '23505', message: 'duplicate key' }), false);
assert.equal(mayStillBeRunning({ message: 'catalog request timed out' }), true);
assert.equal(needsReconcile({ code: '57014', message: 'canceling statement due to statement timeout' }), true);
assert.equal(needsReconcile(new Error('PT409 manufacturer changed before correction')), false);
assert.equal(needsReconcile(new Error('40001 manufacturer changed before correction')), false);
assert.equal(isStale('loaded-token', 'server-token'), true);
assert.equal(concurrencyTokenAfterFailure('loaded-token', 'server-token', null), 'loaded-token');

const failedNetwork = await settleSave(async () => { throw new Error('Failed to fetch'); });
assert.equal(failedNetwork.ok, false);
assert.equal(failedNetwork.pending, false);
assert.equal(catalogErrorMessage(new Error('Failed to fetch')).includes('החיבור נקטע'), true);
assert.equal(catalogErrorMessage(new Error('catalog request timed out')).includes('מעבר לזמן'), true);
assert.equal(catalogErrorMessage(new Error('57014 canceling statement due to statement timeout')).includes('לא סומנה הצלחה'), true);
assert.equal(catalogErrorMessage(new Error('product manufacturer conflicts with the assigned tire model')).includes('לא עודכן'), true);
assert.equal(beginSave(true).started, false);
assert.equal(beginSave(false).started, true);

assert.equal(needsReconcile(new Error('catalog request timed out')), true);
assert.equal(needsReconcile(new Error('57014 canceling statement due to statement timeout')), true);
assert.equal(needsReconcile(new Error('23514 product manufacturer conflicts with the assigned tire model')), false);
assert.equal(reconcilePersistedBrand(continental, continental.toUpperCase()), 'applied');
assert.equal(reconcilePersistedBrand(continental, null), 'not_applied');
assert.equal(reconcilePersistedBrand(continental, undefined), 'unknown');

const stockKey = reuseOperationKey(null, 'sale-1', 'key-a');
assert.equal(reuseOperationKey(stockKey, 'sale-1', 'key-b').key, 'key-a');
assert.equal(reuseOperationKey(stockKey, 'sale-2', 'key-b').key, 'key-b');

const advanced = advanceAfterSave(true, 0, 2);
assert.equal(advanced.advance, true);
assert.equal(advanceAfterSave(false, 0, 2).advance, false);
assert.equal(advanceAfterSave(unchanged.updateProduct === false && unchanged.manufacturerRpc === false, 0, 2).advance, true);

const measured = completedStage('manufacturer', Date.now() - 12);
assert.equal(measured.action, 'completed');
assert.ok(measured.ms >= 12 && measured.ms < SAVE_STAGE_BUDGET_MS);
assert.equal(skippedStage('manufacturer').ms, 0);
const plannedVerification = (requested: boolean, draft: SpecDraft, canVerify = true, blockingConflict = false) => {
  const verification = planTechnicalVerification({ requested, canVerify, draft, blockingConflict });
  const specChanged = verification.outcome === 'verify' ? false : buildSpecWrite(technical, draft).changed;
  return {
    verification,
    plan: planEditorSave({
      storedBrandId: continental,
      selectedBrandId: continental,
      specExists: true,
      metadataPatch: unchangedPatch,
      thresholdChanged: false,
      specChanged,
      omitCost: false,
      technicalVerification: verification.state,
    }),
  };
};

const zeroPerformance = plannedVerification(true, technical);
assert.equal(zeroPerformance.verification.state, 'verified');
assert.equal(zeroPerformance.plan.confirmPerformance, false);
assert.equal(zeroPerformance.plan.saveSpec, false);
assert.equal(technical.euApplicability, 'unknown');

const partialRatings = plannedVerification(true, partialPerformance);
assert.equal(partialRatings.verification.state, 'verified');
assert.equal(partialRatings.plan.confirmPerformance, false);
assert.equal(partialRatings.plan.technicalVerification, 'verified');

const withoutInspection = plannedVerification(false, { ...technical, widthMm: 205 });
assert.equal(withoutInspection.verification.outcome, 'skip');
assert.equal(withoutInspection.plan.technicalVerification, null);
assert.equal(withoutInspection.plan.saveSpec, true);
assert.equal(withoutInspection.plan.confirmPerformance, false);

const fullConfirmation = plannedVerification(true, technical);
assert.equal(fullConfirmation.verification.outcome, 'verify');
assert.equal(fullConfirmation.plan.technicalVerification, 'verified');
assert.equal(SAVE_OUTCOME_MESSAGE.verified, 'המפרט הטכני נשמר ואומת בהצלחה');

const oneField = { ...emptySpec(), widthMm: 195 };
const partialConfirmation = plannedVerification(true, oneField);
assert.equal(partialConfirmation.verification.state, 'partial');
assert.equal(partialConfirmation.plan.saveSpec, false);
assert.equal(SAVE_OUTCOME_MESSAGE.partial, 'המפרט הטכני נשמר ואומת חלקית');

const unauthorized = plannedVerification(true, technical, false);
assert.equal(unauthorized.verification.outcome, 'unauthorized');
assert.equal(unauthorized.plan.technicalVerification, null);
assert.equal(unauthorized.plan.saveSpec, false);

assert.equal(advanceAfterSave(true, 0, 2).advance, true);
assert.equal(advanceAfterSave(false, 0, 2).advance, false);

const emptyRequest = planTechnicalVerification({ requested: true, canVerify: true, draft: emptySpec(), blockingConflict: false });
assert.equal(emptyRequest.outcome, 'not_allowed');
assert.equal(SAVE_OUTCOME_MESSAGE.verificationFailed, 'הנתונים נשמרו, אך האימות לא הושלם');

const nextProduct = { ...technical, tireModelId: 'other-model' };
assert.equal(keepTechnicalInspection(true, technical, nextProduct), false);
assert.equal(keepTechnicalInspection(true, technical, { ...technical, widthMm: 205 }), false);
assert.equal(keepTechnicalInspection(true, technical, { ...technical, internalSku: 'SKU-1' }), true);
assert.equal(keepTechnicalInspection(true, technical, partialPerformance), true);
assert.equal(keepTechnicalInspection(false, technical, technical), false);

const verifiedTechnical = { ...technical, verificationState: 'verified' as const, updatedAt: 'token-1' };
const skuWrite = buildSpecWrite(verifiedTechnical, { ...verifiedTechnical, internalSku: 'SKU-1' });
assert.equal(skuWrite.columns.verification_state, undefined);
assert.equal(skuWrite.columns.internal_sku, 'SKU-1');
const identityWrite = buildSpecWrite(verifiedTechnical, { ...verifiedTechnical, widthMm: 205 });
assert.equal(identityWrite.columns.verification_state, 'unverified');

const repeat = plannedVerification(false, technical);
assert.equal(repeat.plan.updateProduct, false);
assert.equal(repeat.plan.manufacturerRpc, false);
assert.equal(repeat.plan.saveSpec, false);
assert.equal(repeat.plan.saveThreshold, false);
assert.equal(repeat.plan.technicalVerification, null);

const recheck = confirmationOwnsTechnicalWrite(verifiedTechnical, verifiedTechnical);
assert.equal(recheck.outsideChanged, false);
assert.equal(recheck.technicalColumnsChanged, false);
assert.equal(recheck.duplicatesTechnicalColumns, false);
const widthOwned = confirmationOwnsTechnicalWrite(verifiedTechnical, { ...verifiedTechnical, widthMm: 205 });
assert.equal(widthOwned.duplicatesTechnicalColumns, false);
assert.equal(widthOwned.technicalColumnsChanged, true);
assert.equal(Object.prototype.hasOwnProperty.call(widthOwned.outsideColumns, 'width_mm'), false);

assert.equal(unchanged.manufacturerRpc, false);
assert.equal(planEditorSave({
  storedBrandId: continental,
  selectedBrandId: continental.toUpperCase(),
  specExists: true,
  metadataPatch: unchangedPatch,
  thresholdChanged: false,
  specChanged: false,
  omitCost: false,
}).manufacturerRpc, false);

assert.equal(mayStillBeRunning(new Error('40001 manufacturer changed before correction')), false);
assert.equal(mayStillBeRunning(new Error('PT409 manufacturer changed before correction')), false);
const conflictHold = noteCatalogConflict('product-1');
assert.equal(followCatalogSave({ error: new Error('PT409 manufacturer changed before correction'), hold: null, productId: 'product-1', reloadedProductId: 'product-1' }), 'conflict');
assert.equal(followCatalogSave({ error: null, hold: conflictHold, productId: 'product-1', reloadedProductId: 'product-1' }), 'conflict');
assert.equal(catalogConflictBlocksSave(conflictHold, 'product-1'), true);
assert.equal(followCatalogSave({ error: null, hold: conflictHold, productId: 'product-2', reloadedProductId: 'product-2' }), 'allow');
assert.equal(followCatalogSave({ error: new Error('catalog request timed out'), hold: null, productId: 'product-1', reloadedProductId: 'product-1' }), 'uncertain');
assert.equal(followCatalogSave({ error: postgrestConflict, hold: null, productId: 'product-1', reloadedProductId: 'product-1' }), 'conflict');
assert.equal(advanceAfterSave(false, 0, 2).advance, false);

const listedProduct = { brandId: 'listed-stale-brand', specUpdatedAt: 'listed-stale-token' };
const userDraft = { name: 'טיוטת משתמש', brandId: 'wanted-brand' };
let conflictSession = reopenCatalogProduct(initialCatalogConflictSession(), 'product-1');
assert.equal(conflictSession.tokens?.brandId, null);
assert.equal(conflictSession.tokens?.specUpdatedAt, null);
assert.notEqual(conflictSession.tokens?.brandId, listedProduct.brandId);
assert.equal(catalogSaveDecision(conflictSession, 'product-1'), 'wait_for_tokens');
conflictSession = refreshCatalogConflict(conflictSession, 'product-1', { ok: true, brandId: 'server-brand', specUpdatedAt: 'token-1' });
assert.equal(catalogSaveDecision(conflictSession, 'product-1'), 'allow');
assert.equal(conflictSession.tokens?.brandId, 'server-brand');
const partial = conflictSavedLabels(['פרטי המוצר'], 'remove');
const conflicted = recordCatalogConflict(conflictSession, 'product-1', partial, 'תיקון היצרן לא הושלם.', 'save');
conflictSession = conflicted.session;
assert.equal(conflicted.advance, false);
assert.equal(conflicted.draftPreserved, true);
assert.equal(conflicted.title, 'שמירה חלקית');
assert.equal(conflicted.description.includes('המכירה'), true);
assert.equal(conflicted.description.includes('פרטי המוצר'), true);
assert.equal(conflicted.description.includes('תיקון היצרן לא הושלם.'), true);
assert.equal(conflicted.description.includes(CATALOG_CONFLICT_MESSAGE), true);
assert.equal(conflicted.description.includes('wanted-brand'), false);
assert.equal(catalogSaveDecision(conflictSession, 'product-1'), 'blocked');
assert.equal(advanceAfterSave(conflicted.advance, 0, 3).advance, false);
assert.deepEqual(userDraft, { name: 'טיוטת משתמש', brandId: 'wanted-brand' });
const failedRefresh = refreshCatalogConflict(conflictSession, 'product-1', { ok: false });
assert.equal(failedRefresh.hold?.productId, 'product-1');
assert.equal(failedRefresh.tokens?.brandId, 'server-brand');
assert.equal(failedRefresh.tokens?.specUpdatedAt, 'token-1');
assert.equal(catalogSaveDecision(failedRefresh, 'product-1'), 'blocked');
const reopened = reopenCatalogProduct(failedRefresh, 'product-1');
assert.equal(reopened.hold?.productId, 'product-1');
assert.equal(reopened.tokens?.ready, false);
assert.equal(reopened.tokens?.brandId, null);
assert.notEqual(reopened.tokens?.brandId, listedProduct.brandId);
assert.notEqual(reopened.tokens?.specUpdatedAt, listedProduct.specUpdatedAt);
const failedReopen = refreshCatalogConflict(reopened, 'product-1', { ok: false });
assert.equal(failedReopen.hold?.productId, 'product-1');
assert.equal(failedReopen.tokens?.ready, false);
assert.equal(catalogSaveDecision(failedReopen, 'product-1'), 'blocked');
const recovered = refreshCatalogConflict(failedReopen, 'product-1', { ok: true, brandId: 'fresh-brand', specUpdatedAt: 'token-2' });
assert.equal(recovered.hold, null);
assert.equal(recovered.tokens?.ready, true);
assert.equal(recovered.tokens?.brandId, 'fresh-brand');
assert.equal(recovered.tokens?.specUpdatedAt, 'token-2');
assert.equal(catalogSaveDecision(recovered, 'product-1'), 'allow');
assert.deepEqual(userDraft, { name: 'טיוטת משתמש', brandId: 'wanted-brand' });
const otherProduct = refreshCatalogConflict(recordCatalogConflict(recovered, 'product-1', [], 'האימות לא נשמר.', 'verification').session, 'product-2', { ok: true, brandId: 'other', specUpdatedAt: 'other-token' });
assert.equal(otherProduct.hold?.productId, 'product-1');
assert.equal(otherProduct.tokens, recovered.tokens);
assert.equal(mayStillBeRunning(new Error('57014 canceling statement due to statement timeout')), false);
assert.equal(mayStillBeRunning(new Error('40P01 deadlock detected')), false);
assert.equal(mayStillBeRunning(new Error('catalog request timed out')), true);
assert.equal(decideUncertainFollowUp('previous', 1_000, 1_000 + UNCERTAIN_OVERLAP_MS - 1), 'hold');
assert.equal(decideUncertainFollowUp('unknown', 1_000, 1_500), 'hold');
assert.equal(decideUncertainFollowUp('applied', 1_000, 1_500), 'adopt');
assert.equal(decideUncertainFollowUp('previous', 1_000, 1_000 + UNCERTAIN_OVERLAP_MS), 'proceed');
assert.equal(SAVE_OUTCOME_MESSAGE.uncertain, 'לא ניתן לאשר את תוצאת השמירה כרגע');
assert.equal(SAVE_OUTCOME_MESSAGE.changes, 'השינויים נשמרו בהצלחה');
assert.equal(editorSessionReset(null, 'product-1'), true);
assert.equal(editorSessionReset('product-1', 'product-1'), false);
assert.equal(editorSessionReset('product-1', 'product-2'), true);
const verifiedCompletion = saveCompletion({ verification: 'verified', wrote: true, inspectionChecked: true, inspectionCleared: false });
assert.equal(verifiedCompletion.title, SAVE_OUTCOME_MESSAGE.verified);
assert.equal(verifiedCompletion.description, null);
assert.equal(verifiedCompletion.tone, 'success');
const ordinarySave = saveCompletion({ verification: null, wrote: true, inspectionChecked: false, inspectionCleared: false });
assert.equal(ordinarySave.title, SAVE_OUTCOME_MESSAGE.changes);
assert.equal(ordinarySave.description, SAVE_OUTCOME_MESSAGE.notVerified);
assert.equal(ordinarySave.tone, 'neutral');
const untouched = saveCompletion({ verification: null, wrote: false, inspectionChecked: false, inspectionCleared: false });
assert.equal(untouched.title, 'אין שינויים לשמירה');
assert.equal(untouched.description, SAVE_OUTCOME_MESSAGE.notVerified);
const clearedInspection = saveCompletion({ verification: null, wrote: false, inspectionChecked: false, inspectionCleared: true });
assert.equal(clearedInspection.title, 'האימות לא נשלח');
assert.equal(clearedInspection.description, SAVE_OUTCOME_MESSAGE.inspectionCleared);
assert.equal(clearedInspection.tone, 'warning');
const unconfirmedCheck = saveCompletion({ verification: null, wrote: true, inspectionChecked: true, inspectionCleared: false });
assert.equal(unconfirmedCheck.title, 'האימות לא נרשם');
assert.equal(unconfirmedCheck.tone, 'warning');
assert.equal(catalogErrorMessage(new Error('42501 access denied')), 'אין הרשאה לפעולה הזו.');
assert.equal(catalogErrorMessage(new Error('unknown performance value cannot be verified')), 'אי אפשר לאמת דירוג כשחלק מהקבוצות עדיין לא ידועות.');
assert.notEqual(catalogErrorMessage(new Error('האימות לא נרשם בשרת.')), SAVE_OUTCOME_MESSAGE.verified);
assert.equal(acceptedTechnicalConfirmation(null, 'verified'), false);
assert.equal(acceptedTechnicalConfirmation({ verificationState: 'unverified', verifiedAt: null, verifiedBy: null }, 'verified'), false);
assert.equal(acceptedTechnicalConfirmation({ verificationState: 'verified', verifiedAt: '2026-12-17T00:00:00Z', verifiedBy: null }, 'verified'), false);
assert.equal(acceptedTechnicalConfirmation({ verificationState: 'verified', verifiedAt: '2026-12-17T00:00:00Z', verifiedBy: 'actor' }, 'partial'), false);
assert.equal(acceptedTechnicalConfirmation({ verificationState: 'verified', verifiedAt: '2026-12-17T00:00:00Z', verifiedBy: 'actor' }, 'verified'), true);

const performanceOnly = planExplicitConfirmation('performance', 'token-performance');
assert.equal(performanceOnly.ok, true);
if (performanceOnly.ok) {
  assert.equal(performanceOnly.technical, false);
  assert.equal(performanceOnly.performance, true);
}
assert.equal(plannedVerification(true, completePerformance).plan.confirmPerformance, false);

const verificationStages = stagePlanTimings({
  stock: false,
  product: false,
  threshold: false,
  manufacturer: false,
  spec: fullConfirmation.plan.saveSpec,
  technical_confirmation: fullConfirmation.plan.technicalVerification != null,
});
assert.deepEqual(verificationStages.map((item) => item.action), ['skipped', 'skipped', 'skipped', 'skipped', 'skipped', 'scheduled']);

console.log(
  'S42B34 unchanged Continental stages',
  reopen.map((item) => `${item.stage}:${item.action}:${item.ms}ms`).join(' '),
  `budget=${SAVE_STAGE_BUDGET_MS}ms`,
  `overlap=${UNCERTAIN_OVERLAP_MS}ms`,
  `measuredManufacturer=${measured.ms}ms`,
);
console.log(
  'S42B34 verification stages',
  verificationStages.map((item) => `${item.stage}:${item.action}:${item.ms}ms`).join(' '),
  `followUp=hold:${decideUncertainFollowUp('previous', 0, 1)}`,
  `adopt:${decideUncertainFollowUp('applied', 0, 1)}`,
  `proceed:${decideUncertainFollowUp('previous', 0, UNCERTAIN_OVERLAP_MS)}`,
);

console.log('tireCatalog.test.ts PASS');
