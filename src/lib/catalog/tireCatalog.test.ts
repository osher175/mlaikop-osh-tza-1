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
  withRegisteredManufacturer,
  speedRank,
  stockMatches,
  technicalCompleteness,
  triToBoolean,
  validateSpec,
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

console.log('tireCatalog.test.ts PASS');
