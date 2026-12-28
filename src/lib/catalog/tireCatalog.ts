export const SPEED_KMH: Record<string, number> = {
  B: 50, C: 60, D: 65, E: 70, F: 80, G: 90, J: 100, K: 110, L: 120, M: 130,
  N: 140, P: 150, Q: 160, R: 170, S: 180, T: 190, U: 200, H: 210, V: 240, W: 270, Y: 300,
};

export const SPEED_RATINGS = [
  'B', 'C', 'D', 'E', 'F', 'G', 'J', 'K', 'L', 'M', 'N', 'P', 'Q', 'R', 'S', 'T', 'U', 'H', 'V', 'W', 'Y',
] as const;

export const EU_CLASSES = ['A', 'B', 'C', 'D', 'E'] as const;
export const NOISE_CLASSES = ['A', 'B', 'C'] as const;
export const UTQG_TRACTION = ['AA', 'A', 'B', 'C'] as const;
export const UTQG_TEMPERATURE = ['A', 'B', 'C'] as const;
export const CONSTRUCTIONS = ['R', 'D', 'B'] as const;
export const MARKS = ['xl', 'run_flat', 'foam', 'oem'] as const;

export type SpeedRating = (typeof SPEED_RATINGS)[number];
export type VerificationState = 'unverified' | 'partial' | 'verified';
export type Applicability = 'unknown' | 'applicable' | 'not_applicable';
export type TriState = 'yes' | 'no' | 'unknown';
export type CatalogFilter =
  | 'none'
  | 'missing_technical'
  | 'technical_unverified'
  | 'technical_partial'
  | 'missing_performance'
  | 'performance_unresolved'
  | 'performance_unverified'
  | 'performance_partial';

export interface SpecDraft {
  tireModelId: string | null;
  modelName: string | null;
  widthMm: number | null;
  aspectRatio: number | null;
  rimInch: number | null;
  construction: 'R' | 'D' | 'B' | null;
  loadIndex: number | null;
  loadIndexSecondary: number | null;
  speedRating: string | null;
  extraLoad: TriState;
  runFlat: TriState;
  acousticFoam: TriState;
  oemHomologation: string | null;
  extraMarks: string[];
  manufacturerMarking: string | null;
  internalSku: string | null;
  manufacturerSku: string | null;
  verificationState: VerificationState;
  verifiedBy: string | null;
  verifiedAt: string | null;
  wetGrip: string | null;
  fuel: string | null;
  noiseDb: number | null;
  noiseClass: string | null;
  euApplicability: Applicability;
  euEvidence: 'label' | null;
  utqgTraction: string | null;
  utqgTemperature: string | null;
  utqgTreadwear: number | null;
  utqgApplicability: Applicability;
  utqgEvidence: 'sidewall' | null;
  performanceState: VerificationState;
  performanceVerifiedBy: string | null;
  performanceVerifiedAt: string | null;
  updatedAt: string | null;
}

export const emptySpec = (): SpecDraft => ({
  tireModelId: null,
  modelName: null,
  widthMm: null,
  aspectRatio: null,
  rimInch: null,
  construction: null,
  loadIndex: null,
  loadIndexSecondary: null,
  speedRating: null,
  extraLoad: 'unknown',
  runFlat: 'unknown',
  acousticFoam: 'unknown',
  oemHomologation: null,
  extraMarks: [],
  manufacturerMarking: null,
  internalSku: null,
  manufacturerSku: null,
  verificationState: 'unverified',
  verifiedBy: null,
  verifiedAt: null,
  wetGrip: null,
  fuel: null,
  noiseDb: null,
  noiseClass: null,
  euApplicability: 'unknown',
  euEvidence: null,
  utqgTraction: null,
  utqgTemperature: null,
  utqgTreadwear: null,
  utqgApplicability: 'unknown',
  utqgEvidence: null,
  performanceState: 'unverified',
  performanceVerifiedBy: null,
  performanceVerifiedAt: null,
  updatedAt: null,
});

const PROTECTED_COLUMNS = [
  'verified_at',
  'verified_by',
  'verification_provenance',
  'performance_verified_at',
  'performance_verified_by',
  'performance_verification_provenance',
  'created_at',
  'product_id',
  'business_id',
] as const;

export const triToBoolean = (value: TriState): boolean | null =>
  value === 'yes' ? true : value === 'no' ? false : null;

export const booleanToTri = (value: boolean | null | undefined): TriState =>
  value === true ? 'yes' : value === false ? 'no' : 'unknown';

export const speedRank = (rating: string): number => SPEED_RATINGS.indexOf(rating as SpeedRating);

export const verificationLabel = (state: VerificationState): string =>
  state === 'verified' ? 'אומת' : state === 'partial' ? 'אימות חלקי' : 'לא אומת';

export const applicabilityLabel = (value: Applicability): string =>
  value === 'applicable' ? 'רלוונטי' : value === 'not_applicable' ? 'לא רלוונטי' : 'לא ידוע';

const same = (left: unknown, right: unknown) => left === right || (left == null && right == null);

const marksEqual = (left: string[], right: string[]) =>
  left.length === right.length && left.every((mark, index) => mark === right[index]);

export const technicalIdentityChanged = (previous: SpecDraft, next: SpecDraft): boolean =>
  previous.tireModelId !== next.tireModelId
  || !same(previous.modelName, next.modelName)
  || previous.widthMm !== next.widthMm
  || previous.aspectRatio !== next.aspectRatio
  || previous.rimInch !== next.rimInch
  || previous.construction !== next.construction
  || previous.loadIndex !== next.loadIndex
  || previous.loadIndexSecondary !== next.loadIndexSecondary
  || previous.speedRating !== next.speedRating
  || previous.extraLoad !== next.extraLoad
  || previous.runFlat !== next.runFlat
  || previous.acousticFoam !== next.acousticFoam
  || !same(previous.oemHomologation, next.oemHomologation)
  || !marksEqual(previous.extraMarks, next.extraMarks)
  || !same(previous.manufacturerMarking, next.manufacturerMarking);

export const skuChanged = (previous: SpecDraft, next: SpecDraft): boolean =>
  !same(previous.internalSku, next.internalSku) || !same(previous.manufacturerSku, next.manufacturerSku);

export const performanceChanged = (previous: SpecDraft, next: SpecDraft): boolean =>
  previous.wetGrip !== next.wetGrip
  || previous.fuel !== next.fuel
  || previous.noiseDb !== next.noiseDb
  || previous.noiseClass !== next.noiseClass
  || previous.euApplicability !== next.euApplicability
  || previous.euEvidence !== next.euEvidence
  || previous.utqgTraction !== next.utqgTraction
  || previous.utqgTemperature !== next.utqgTemperature
  || previous.utqgTreadwear !== next.utqgTreadwear
  || previous.utqgApplicability !== next.utqgApplicability
  || previous.utqgEvidence !== next.utqgEvidence;

const blank = (value: string | null | undefined) => value == null || value.trim() === '';

export const syncMarks = (draft: SpecDraft): SpecDraft => {
  const marks = new Set(draft.extraMarks.filter((mark) => (MARKS as readonly string[]).includes(mark)));
  const apply = (flag: TriState, mark: string) => {
    if (flag === 'yes') marks.add(mark);
    if (flag === 'no') marks.delete(mark);
  };
  apply(draft.extraLoad, 'xl');
  apply(draft.runFlat, 'run_flat');
  apply(draft.acousticFoam, 'foam');
  return { ...draft, extraMarks: MARKS.filter((mark) => marks.has(mark)) };
};

export interface SpecConflict {
  code: 'legacy_mark' | 'oem_text' | 'unresolved_model' | 'cross_manufacturer';
  message: string;
}

export const specConflicts = (
  draft: SpecDraft,
  modelBrandId: string | null,
  productBrandId: string | null,
): SpecConflict[] => {
  const conflicts: SpecConflict[] = [];
  const flag = (value: TriState, mark: string, label: string) => {
    const present = draft.extraMarks.includes(mark);
    if (value === 'unknown' && present) {
      conflicts.push({
        code: 'legacy_mark',
        message: `הסימון ${label} קיים במפרט הישן ולא סווג. בחרו כן או לא, או השאירו את הסימון בלי לשנות אותו.`,
      });
    }
  };
  flag(draft.extraLoad, 'xl', 'XL');
  flag(draft.runFlat, 'run_flat', 'Run Flat');
  flag(draft.acousticFoam, 'foam', 'קצף אקוסטי');
  if (!blank(draft.oemHomologation) && !blank(draft.manufacturerMarking) && draft.oemHomologation !== draft.manufacturerMarking) {
    conflicts.push({
      code: 'oem_text',
      message: 'סימון היצרן אינו זהה לקוד ה-OEM. היישור צריך להיות ידני.',
    });
  }
  if (draft.tireModelId == null && !blank(draft.modelName)) {
    conflicts.push({
      code: 'unresolved_model',
      message: 'שם הדגם הישן אינו מקושר לדגם קנוני. הוא נשאר לא מזוהה.',
    });
  }
  if (draft.tireModelId != null && modelBrandId != null && normalizeBrandId(modelBrandId) !== normalizeBrandId(productBrandId)) {
    conflicts.push({
      code: 'cross_manufacturer',
      message: 'הדגם שנבחר שייך ליצרן אחר.',
    });
  }
  return conflicts;
};

export const validateSpec = (draft: SpecDraft): string | null => {
  const range = (value: number | null, min: number, max: number, label: string) => {
    if (value == null) return null;
    if (!Number.isInteger(value) || value < min || value > max) return `${label} חייב להיות בין ${min} ל-${max}`;
    return null;
  };
  return range(draft.widthMm, 1, 999, 'רוחב')
    ?? range(draft.aspectRatio, 1, 100, 'חתך')
    ?? (draft.rimInch != null && !(draft.rimInch > 0 && draft.rimInch < 100) ? 'קוטר החישוק חייב להיות גדול מ-0 וקטן מ-100' : null)
    ?? range(draft.loadIndex, 1, 279, 'קוד עומס')
    ?? (draft.loadIndexSecondary != null && draft.loadIndex == null ? 'קוד עומס משני דורש קוד עומס ראשי' : null)
    ?? range(draft.loadIndexSecondary, 0, 279, 'קוד עומס משני')
    ?? (draft.speedRating != null && !SPEED_RATINGS.includes(draft.speedRating as SpeedRating)
      ? 'קוד המהירות אינו אחד מהערכים שהמסד מקבל'
      : null)
    ?? (draft.noiseDb != null && (draft.noiseDb < 50 || draft.noiseDb > 99) ? 'רעש חיצוני חייב להיות בין 50 ל-99' : null)
    ?? (draft.utqgTreadwear != null && (draft.utqgTreadwear < 1 || draft.utqgTreadwear > 1000) ? 'Treadwear חייב להיות בין 1 ל-1000' : null)
    ?? (draft.euApplicability !== 'applicable' && (draft.wetGrip || draft.fuel || draft.noiseDb || draft.noiseClass || draft.euEvidence)
      ? 'דירוג אירופאי נשמר רק כשהתווית רלוונטית'
      : null)
    ?? (draft.utqgApplicability !== 'applicable' && (draft.utqgTraction || draft.utqgTemperature || draft.utqgTreadwear || draft.utqgEvidence)
      ? 'דירוג אמריקאי נשמר רק כשהוא רלוונטי'
      : null);
};

const count = (values: Array<string | number | null>) => values.filter((value) => value != null && value !== '').length;

export const technicalCompleteness = (draft: SpecDraft) => {
  const filled = count([
    draft.widthMm, draft.aspectRatio, draft.rimInch, draft.construction, draft.loadIndex, draft.speedRating,
  ]);
  return { filled, total: 6, unresolved: filled < 6 };
};

const groupScore = (
  applicability: Applicability,
  values: Array<string | number | null>,
) => {
  if (applicability === 'not_applicable') return { filled: values.length, total: values.length, unresolved: false };
  if (applicability === 'unknown') return { filled: 0, total: values.length, unresolved: true };
  const filled = count(values);
  return { filled, total: values.length, unresolved: filled < values.length };
};

export const performanceCompleteness = (draft: SpecDraft) => {
  const eu = groupScore(draft.euApplicability, [draft.wetGrip, draft.fuel, draft.noiseDb, draft.noiseClass]);
  const utqg = groupScore(draft.utqgApplicability, [draft.utqgTraction, draft.utqgTemperature, draft.utqgTreadwear]);
  return {
    filled: eu.filled + utqg.filled,
    total: eu.total + utqg.total,
    unresolved: eu.unresolved || utqg.unresolved,
  };
};

export const missingTechnicalFields = (draft: SpecDraft): string[] => {
  const missing: string[] = [];
  if (draft.widthMm == null) missing.push('רוחב');
  if (draft.aspectRatio == null) missing.push('חתך');
  if (draft.rimInch == null) missing.push('קוטר');
  if (draft.construction == null) missing.push('מבנה');
  if (draft.loadIndex == null) missing.push('קוד עומס');
  if (draft.speedRating == null) missing.push('קוד מהירות');
  return missing;
};

export const missingPerformanceFields = (draft: SpecDraft): string[] => {
  const missing: string[] = [];
  if (draft.euApplicability === 'unknown') missing.push('רלוונטיות תווית EU');
  if (draft.euApplicability === 'applicable') {
    if (!draft.wetGrip) missing.push('אחיזה בכביש רטוב');
    if (!draft.fuel) missing.push('יעילות דלק');
    if (draft.noiseDb == null) missing.push('רעש בדציבלים');
    if (!draft.noiseClass) missing.push('קוד רעש');
  }
  if (draft.utqgApplicability === 'unknown') missing.push('רלוונטיות UTQG');
  if (draft.utqgApplicability === 'applicable') {
    if (!draft.utqgTraction) missing.push('UTQG Traction');
    if (!draft.utqgTemperature) missing.push('UTQG Temperature');
    if (draft.utqgTreadwear == null) missing.push('UTQG Treadwear');
  }
  return missing;
};

export const formatVerifiedAt = (value: string | null): string => {
  if (!value) return '';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value;
  return new Intl.DateTimeFormat('he-IL', {
    day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit',
  }).format(date);
};

export const performanceCanBeVerified = (draft: SpecDraft): boolean => {
  const eu = draft.euApplicability === 'not_applicable'
    || (draft.euApplicability === 'applicable' && draft.wetGrip && draft.fuel && draft.noiseDb && draft.noiseClass && draft.euEvidence === 'label');
  const utqg = draft.utqgApplicability === 'not_applicable'
    || (draft.utqgApplicability === 'applicable' && draft.utqgTraction && draft.utqgTemperature && draft.utqgTreadwear && draft.utqgEvidence === 'sidewall');
  return Boolean(eu && utqg);
};

export const technicalCanBePartial = (draft: SpecDraft): boolean =>
  technicalCompleteness(draft).filled > 0;

export const matchesCatalogFilter = (draft: SpecDraft | null, filter: CatalogFilter): boolean => {
  if (filter === 'none') return true;
  if (!draft) return false;
  const technical = technicalCompleteness(draft);
  const performance = performanceCompleteness(draft);
  if (filter === 'missing_technical') return technical.filled < technical.total;
  if (filter === 'technical_unverified') return draft.verificationState === 'unverified';
  if (filter === 'technical_partial') return draft.verificationState === 'partial';
  if (filter === 'missing_performance') return performance.unresolved || performance.filled < performance.total;
  if (filter === 'performance_unresolved') return draft.euApplicability === 'unknown' || draft.utqgApplicability === 'unknown';
  if (filter === 'performance_unverified') return draft.performanceState === 'unverified';
  return draft.performanceState === 'partial';
};

export const advanceAfterSave = (saved: boolean, index: number, total: number) => {
  if (!saved) return { advance: false, reason: 'save_failed' as const };
  if (index + 1 >= total) return { advance: false, reason: 'last' as const };
  return { advance: true, reason: 'next' as const, nextIndex: index + 1 };
};

export const isStale = (loadedUpdatedAt: string | null, currentUpdatedAt: string | null) =>
  loadedUpdatedAt !== currentUpdatedAt;

/** A failed save keeps its token. Only the caller's own write may replace it, and only while that write is still current. */
export const concurrencyTokenAfterFailure = (
  current: string | null,
  reloaded: string | null,
  ownWrite: string | null,
): string | null => (ownWrite != null && reloaded === ownWrite ? ownWrite : current);

export interface SpecWrite {
  columns: Record<string, string | number | boolean | string[] | null>;
  changed: boolean;
}

export const buildSpecWrite = (previous: SpecDraft, next: SpecDraft): SpecWrite => {
  const synced = syncMarks(next);
  const columns: SpecWrite['columns'] = {};
  const assign = (column: string, value: string | number | boolean | string[] | null, before: unknown) => {
    if (PROTECTED_COLUMNS.includes(column as (typeof PROTECTED_COLUMNS)[number])) return;
    if (before === value || (before == null && value == null)) return;
    if (Array.isArray(before) && Array.isArray(value) && marksEqual(before, value)) return;
    columns[column] = value;
  };
  assign('tire_model_id', synced.tireModelId, previous.tireModelId);
  assign('model_name', synced.modelName, previous.modelName);
  assign('width_mm', synced.widthMm, previous.widthMm);
  assign('aspect_ratio', synced.aspectRatio, previous.aspectRatio);
  assign('rim_inch', synced.rimInch, previous.rimInch);
  assign('construction', synced.construction, previous.construction);
  assign('load_index', synced.loadIndex, previous.loadIndex);
  assign('load_index_secondary', synced.loadIndexSecondary, previous.loadIndexSecondary);
  assign('speed_rating', synced.speedRating, previous.speedRating);
  assign('extra_load', triToBoolean(synced.extraLoad), triToBoolean(previous.extraLoad));
  assign('run_flat', triToBoolean(synced.runFlat), triToBoolean(previous.runFlat));
  assign('acoustic_foam', triToBoolean(synced.acousticFoam), triToBoolean(previous.acousticFoam));
  assign('oem_homologation', synced.oemHomologation, previous.oemHomologation);
  assign('extra_marks', synced.extraMarks, previous.extraMarks);
  assign('manufacturer_marking', synced.manufacturerMarking, previous.manufacturerMarking);
  assign('internal_sku', synced.internalSku, previous.internalSku);
  assign('manufacturer_sku', synced.manufacturerSku, previous.manufacturerSku);
  assign('wet_grip_class', synced.euApplicability === 'applicable' ? synced.wetGrip : null, previous.wetGrip);
  assign('fuel_efficiency_class', synced.euApplicability === 'applicable' ? synced.fuel : null, previous.fuel);
  assign('external_noise_db', synced.euApplicability === 'applicable' ? synced.noiseDb : null, previous.noiseDb);
  assign('external_noise_class', synced.euApplicability === 'applicable' ? synced.noiseClass : null, previous.noiseClass);
  assign('eu_label_applicability', synced.euApplicability, previous.euApplicability);
  assign('eu_label_evidence', synced.euApplicability === 'applicable' ? synced.euEvidence : null, previous.euEvidence);
  assign('utqg_traction', synced.utqgApplicability === 'applicable' ? synced.utqgTraction : null, previous.utqgTraction);
  assign('utqg_temperature', synced.utqgApplicability === 'applicable' ? synced.utqgTemperature : null, previous.utqgTemperature);
  assign('utqg_treadwear', synced.utqgApplicability === 'applicable' ? synced.utqgTreadwear : null, previous.utqgTreadwear);
  assign('utqg_applicability', synced.utqgApplicability, previous.utqgApplicability);
  assign('utqg_sidewall_evidence', synced.utqgApplicability === 'applicable' ? synced.utqgEvidence : null, previous.utqgEvidence);
  const technical = technicalIdentityChanged(previous, synced);
  const performance = performanceChanged(previous, synced);
  if (technical && previous.verificationState !== 'unverified') columns.verification_state = 'unverified';
  if (performance && previous.performanceState !== 'unverified') columns.performance_verification_state = 'unverified';
  for (const column of PROTECTED_COLUMNS) delete columns[column];
  return { columns, changed: Object.keys(columns).length > 0 };
};

/** Full writable snapshot used by the manager editor RPC, including cleared fields. */
export const specSnapshot = (draft: SpecDraft): SpecWrite['columns'] => {
  const synced = syncMarks(draft);
  return {
    tire_model_id: synced.tireModelId,
    model_name: synced.modelName,
    width_mm: synced.widthMm,
    aspect_ratio: synced.aspectRatio,
    rim_inch: synced.rimInch,
    construction: synced.construction,
    load_index: synced.loadIndex,
    load_index_secondary: synced.loadIndexSecondary,
    speed_rating: synced.speedRating,
    extra_load: triToBoolean(synced.extraLoad),
    run_flat: triToBoolean(synced.runFlat),
    acoustic_foam: triToBoolean(synced.acousticFoam),
    oem_homologation: synced.oemHomologation,
    extra_marks: synced.extraMarks,
    manufacturer_marking: synced.manufacturerMarking,
    internal_sku: synced.internalSku,
    manufacturer_sku: synced.manufacturerSku,
    wet_grip_class: synced.euApplicability === 'applicable' ? synced.wetGrip : null,
    fuel_efficiency_class: synced.euApplicability === 'applicable' ? synced.fuel : null,
    external_noise_db: synced.euApplicability === 'applicable' ? synced.noiseDb : null,
    external_noise_class: synced.euApplicability === 'applicable' ? synced.noiseClass : null,
    eu_label_applicability: synced.euApplicability,
    eu_label_evidence: synced.euApplicability === 'applicable' ? synced.euEvidence : null,
    utqg_traction: synced.utqgApplicability === 'applicable' ? synced.utqgTraction : null,
    utqg_temperature: synced.utqgApplicability === 'applicable' ? synced.utqgTemperature : null,
    utqg_treadwear: synced.utqgApplicability === 'applicable' ? synced.utqgTreadwear : null,
    utqg_applicability: synced.utqgApplicability,
    utqg_sidewall_evidence: synced.utqgApplicability === 'applicable' ? synced.utqgEvidence : null,
  };
};

export const formatSize = (draft: Pick<SpecDraft, 'widthMm' | 'aspectRatio' | 'rimInch' | 'construction' | 'loadIndex' | 'speedRating'>) => {
  if (draft.widthMm == null || draft.aspectRatio == null || draft.rimInch == null) return null;
  const construction = draft.construction ?? '';
  const loadSpeed = draft.loadIndex != null && draft.speedRating ? `${draft.loadIndex}${draft.speedRating}` : '';
  return `${draft.widthMm}/${draft.aspectRatio}${construction}${draft.rimInch}${loadSpeed ? ` ${loadSpeed}` : ''}`;
};

export const searchableManufacturer = (
  brands: Array<{ id: string; name: string }>,
  aliases: Array<{ brandId: string; alias: string }>,
  query: string,
) => {
  const needle = query.trim().toLowerCase();
  if (!needle) return brands;
  const aliasHits = new Set(aliases.filter((alias) => alias.alias.toLowerCase().includes(needle)).map((alias) => alias.brandId));
  return brands.filter((brand) => brand.name.toLowerCase().includes(needle) || aliasHits.has(brand.id));
};

export type CatalogListStatus = 'loading' | 'error' | 'ready';

/** A failed read stays an error even when zero rows were kept. An empty registry is a successful read of nothing. */
export const manufacturerListState = (
  status: CatalogListStatus,
  count: number,
): 'loading' | 'error' | 'empty' | 'ready' => {
  if (status === 'error') return 'error';
  if (status === 'loading') return 'loading';
  return count === 0 ? 'empty' : 'ready';
};

export const incompatibleModelPatch = (
  nextBrandId: string,
  currentBrandId: string,
  spec: Pick<SpecDraft, 'tireModelId' | 'modelName'> | null,
  models: Array<{ id: string; brandId: string }>,
): Partial<Pick<SpecDraft, 'tireModelId' | 'modelName'>> | null => {
  if (!spec || nextBrandId === currentBrandId || !spec.tireModelId) return null;
  const model = models.find((item) => item.id === spec.tireModelId);
  if (model && model.brandId === nextBrandId) return null;
  return { tireModelId: null, modelName: null };
};

export const withRegisteredManufacturer = <T extends { brandId: string }>(draft: T, brandId: string): T => ({
  ...draft,
  brandId,
});

export const registeredModelPatch = (model: { id: string; name: string }) => ({
  tireModelId: model.id,
  modelName: model.name,
});

export const registrationErrorMessage = (error: unknown): string => {
  const message = error instanceof Error ? error.message : String(error ?? '');
  if (/cannot be attached to an existing/i.test(message)) {
    return 'היצרן או הדגם כבר קיימים. אי אפשר לצרף להם כינוי חדש מכאן.';
  }
  if (/ambiguous|already owned|already used|collides|another manufacturer|another model/i.test(message)) {
    return 'השם או הכינוי כבר שייך לזהות אחרת. לא נוצרה רשומה כפולה ולא אוחדו רשומות.';
  }
  if (/invalid manufacturer|invalid tire model|invalid manufacturer alias|invalid tire model alias/i.test(message)) {
    return 'השם אינו תקין. נדרש שם אחד, עד 80 תווים.';
  }
  if (/not authorized|access denied|42501|permission denied/i.test(message)) return 'אין הרשאה לרשום יצרן או דגם.';
  if (/manufacturer does not exist/i.test(message)) return 'היצרן שנבחר אינו קיים.';
  if (/failed to fetch|network|timeout/i.test(message)) return 'הרישום לא הושלם בגלל תקלת רשת. המוצר לא שונה.';
  if (/could not find the function|PGRST202|schema cache/i.test(message)) return 'רישום היצרנים עדיין לא מותקן בשרת. הפעולה לא בוצעה.';
  return 'הרישום נכשל. המוצר לא נשמר ולא אומת.';
};

export const catalogLoadMessage = (section: 'manufacturers' | 'models'): string =>
  section === 'manufacturers'
    ? 'טעינת היצרנים נכשלה. זו אינה רשימה ריקה.'
    : 'טעינת הדגמים נכשלה. זו אינה רשימה ריקה.';

export const modelsForManufacturer = <T extends { brandId: string }>(models: T[], brandId: string | null) =>
  brandId ? models.filter((model) => model.brandId === brandId) : [];

export const stockMatches = (
  quantity: number,
  threshold: number,
  filter: 'all' | 'inStock' | 'lowStock' | 'outOfStock',
) => {
  if (filter === 'all') return true;
  if (filter === 'outOfStock') return quantity === 0;
  if (filter === 'lowStock') return quantity > 0 && quantity <= threshold;
  return quantity > threshold;
};

/** Client budget for one editor write. The database timeout is unchanged. */
export const SAVE_STAGE_BUDGET_MS = 8000;

export const normalizeBrandId = (value: string | null | undefined): string | null => {
  const trimmed = value?.trim() ?? '';
  if (trimmed === '' || trimmed === 'none') return null;
  return trimmed.toLowerCase();
};

export const sameBrand = (left: string | null | undefined, right: string | null | undefined) =>
  normalizeBrandId(left) === normalizeBrandId(right);

const emptyToNull = (value: string | null | undefined) => {
  const trimmed = value?.trim() ?? '';
  return trimmed === '' ? null : trimmed;
};

const moneyOrNull = (value: number | string | null | undefined) => {
  if (value == null || value === '') return null;
  const number = typeof value === 'number' ? value : Number(value);
  return Number.isFinite(number) ? number : null;
};

export interface EditorSavePlan {
  productPatch: Record<string, string | number | boolean | null>;
  updateProduct: boolean;
  manufacturerRpc: boolean;
  expectedBrandId: string | null;
  requestedBrandId: string | null;
  saveThreshold: boolean;
  saveSpec: boolean;
  technicalVerification: 'verified' | 'partial' | null;
  confirmPerformance: false;
}

/** Performance confirmation stays on its own action. A real manufacturer change still uses the guarded RPC. */
export const planEditorSave = (input: {
  storedBrandId: string | null;
  selectedBrandId: string | null;
  specExists: boolean;
  metadataPatch: Record<string, string | number | boolean | null>;
  thresholdChanged: boolean;
  specChanged: boolean;
  omitCost: boolean;
  technicalVerification?: 'verified' | 'partial' | null;
}): EditorSavePlan => {
  const productPatch = { ...input.metadataPatch };
  if (input.omitCost) delete productPatch.cost;
  const expectedBrandId = normalizeBrandId(input.storedBrandId);
  const requestedBrandId = normalizeBrandId(input.selectedBrandId);
  const brandChanged = expectedBrandId !== requestedBrandId;
  if (brandChanged && !input.specExists) productPatch.brand_id = requestedBrandId;
  return {
    productPatch,
    updateProduct: Object.keys(productPatch).length > 0,
    manufacturerRpc: brandChanged && input.specExists,
    expectedBrandId,
    requestedBrandId,
    saveThreshold: input.thresholdChanged,
    saveSpec: input.specChanged,
    technicalVerification: input.technicalVerification ?? null,
    confirmPerformance: false,
  };
};

export const planTechnicalVerification = (input: {
  requested: boolean;
  canVerify: boolean;
  draft: SpecDraft | null;
  blockingConflict: boolean;
}): { state: 'verified' | 'partial' | null; outcome: 'skip' | 'verify' | 'unauthorized' | 'not_allowed' } => {
  if (!input.requested) return { state: null, outcome: 'skip' };
  if (!input.canVerify) return { state: null, outcome: 'unauthorized' };
  if (!input.draft || input.blockingConflict) return { state: null, outcome: 'not_allowed' };
  if (!technicalCompleteness(input.draft).unresolved) return { state: 'verified', outcome: 'verify' };
  if (technicalCanBePartial(input.draft)) return { state: 'partial', outcome: 'verify' };
  return { state: null, outcome: 'not_allowed' };
};

/** Inspection applies to the draft that was checked. A later technical identity edit requires a new check. */
export const keepTechnicalInspection = (checked: boolean, previous: SpecDraft, next: SpecDraft) =>
  checked && !technicalIdentityChanged(previous, next);

export const draftForOutsideWrite = (baseline: SpecDraft, next: SpecDraft): SpecDraft => ({
  ...next,
  tireModelId: baseline.tireModelId,
  widthMm: baseline.widthMm,
  aspectRatio: baseline.aspectRatio,
  rimInch: baseline.rimInch,
  construction: baseline.construction,
  loadIndex: baseline.loadIndex,
  speedRating: baseline.speedRating,
  extraLoad: baseline.extraLoad,
  runFlat: baseline.runFlat,
  acousticFoam: baseline.acousticFoam,
  oemHomologation: baseline.oemHomologation,
  verificationState: baseline.verificationState,
  verifiedAt: baseline.verifiedAt,
  verifiedBy: baseline.verifiedBy,
});

/** The confirmation RPC writes these fields. A preceding save must leave them out. */
export const confirmationOwnsTechnicalWrite = (previous: SpecDraft | null, next: SpecDraft) => {
  const baseline = previous ?? emptySpec();
  const outside = buildSpecWrite(baseline, draftForOutsideWrite(baseline, next));
  const full = buildSpecWrite(baseline, next);
  const outsideKeys = Object.keys(outside.columns);
  return {
    outsideColumns: outside.columns,
    outsideChanged: outside.changed || (!previous && outsideKeys.length === 0),
    duplicatesTechnicalColumns: CONFIRMATION_WRITE_COLUMNS.some((column) => Object.prototype.hasOwnProperty.call(outside.columns, column)),
    technicalColumnsChanged: CONFIRMATION_WRITE_COLUMNS.some((column) => Object.prototype.hasOwnProperty.call(full.columns, column)),
  };
};

const CONFIRMATION_WRITE_COLUMNS = [
  'tire_model_id', 'width_mm', 'aspect_ratio', 'rim_inch', 'construction', 'load_index', 'speed_rating',
  'extra_load', 'run_flat', 'acoustic_foam', 'oem_homologation',
] as const;

export const SAVE_OUTCOME_MESSAGE = {
  changes: 'השינויים נשמרו בהצלחה',
  verified: 'המפרט הטכני נשמר ואומת בהצלחה',
  partial: 'המפרט הטכני נשמר ואומת חלקית',
  verificationFailed: 'הנתונים נשמרו, אך האימות לא הושלם',
  uncertain: 'לא ניתן לאשר את תוצאת השמירה כרגע',
  notVerified: 'השמירה אינה אימות. המפרט נשאר לא מאומת עד שסימון הבדיקה נרשם בשרת.',
  inspectionCleared: 'סימון הבדיקה בוטל כי שדה התאמה השתנה אחרי הסימון. המפרט נשאר לא מאומת.',
} as const;

/** A new object for the same product must not clear an inspection that is still in progress. */
export const editorSessionReset = (previousProductId: string | null, nextProductId: string | null) =>
  previousProductId !== nextProductId;

/** A verification message is allowed only when the reloaded row carries the requested state and both server stamps. */
export const acceptedTechnicalConfirmation = (
  row: { verificationState: string; verifiedAt: string | null; verifiedBy: string | null } | null,
  state: 'verified' | 'partial',
) => Boolean(row && row.verificationState === state && row.verifiedAt && row.verifiedBy);

export const saveCompletion = (input: {
  verification: 'verified' | 'partial' | null;
  wrote: boolean;
  inspectionChecked: boolean;
  inspectionCleared: boolean;
}): { title: string; description: string | null; tone: 'success' | 'neutral' | 'warning' } => {
  if (input.verification === 'verified') {
    return { title: SAVE_OUTCOME_MESSAGE.verified, description: null, tone: 'success' };
  }
  if (input.verification === 'partial') {
    return { title: SAVE_OUTCOME_MESSAGE.partial, description: null, tone: 'success' };
  }
  if (input.inspectionCleared) {
    return { title: 'האימות לא נשלח', description: SAVE_OUTCOME_MESSAGE.inspectionCleared, tone: 'warning' };
  }
  if (input.inspectionChecked) {
    return { title: 'האימות לא נרשם', description: 'הבקשה לא אושרה מול הרשומה בשרת.', tone: 'warning' };
  }
  return {
    title: input.wrote ? SAVE_OUTCOME_MESSAGE.changes : 'אין שינויים לשמירה',
    description: SAVE_OUTCOME_MESSAGE.notVerified,
    tone: 'neutral',
  };
};

/** A timed-out request may still be running. Do not send another correction until that window has passed. */
export const UNCERTAIN_OVERLAP_MS = 180_000;

export const decideUncertainFollowUp = (
  read: 'applied' | 'previous' | 'unknown',
  openedAt: number | null,
  now: number,
): 'adopt' | 'hold' | 'proceed' => {
  if (read === 'applied') return 'adopt';
  if (openedAt != null && now - openedAt < UNCERTAIN_OVERLAP_MS) return 'hold';
  return 'proceed';
};

export const productMetadataPatch = (
  stored: {
    name: string | null;
    barcode: string | null;
    price: number | string | null;
    cost: number | string | null;
    location: string | null;
    expirationDate: string | null;
    image: string | null;
    categoryId: string | null;
    whatsapp: boolean | null;
  },
  draft: {
    name: string;
    barcode: string;
    price: number | null;
    cost: number | null;
    location: string;
    expirationDate: string;
    image: string;
    categoryId: string;
    whatsapp: boolean;
  },
  resolvedCost: number | null,
): Record<string, string | number | boolean | null> => {
  const patch: Record<string, string | number | boolean | null> = {};
  if (draft.name !== (stored.name ?? '')) patch.name = draft.name;
  const barcode = emptyToNull(draft.barcode);
  if (barcode !== emptyToNull(stored.barcode)) patch.barcode = barcode;
  const price = draft.price || null;
  if (price !== (moneyOrNull(stored.price) || null)) patch.price = price;
  if (resolvedCost !== moneyOrNull(stored.cost)) patch.cost = resolvedCost;
  const location = emptyToNull(draft.location);
  if (location !== emptyToNull(stored.location)) patch.location = location;
  const expiration = emptyToNull(draft.expirationDate);
  if (expiration !== emptyToNull(stored.expirationDate)) patch.expiration_date = expiration;
  const image = emptyToNull(draft.image);
  if (image !== emptyToNull(stored.image)) patch.image = image;
  const category = emptyToNull(draft.categoryId);
  if (category !== emptyToNull(stored.categoryId)) patch.product_category_id = category;
  if (draft.whatsapp !== (stored.whatsapp ?? false)) patch.enable_whatsapp_supplier_notification = draft.whatsapp;
  return patch;
};

/** A missing threshold row is not filled with the displayed default unless the operator changes it. */
export const thresholdWriteNeeded = (loaded: number | null, hydrated: number | null, draft: number) => {
  if (hydrated == null) return false;
  if (loaded == null) return draft !== hydrated;
  return draft !== loaded;
};

export const planExplicitConfirmation = (
  domain: 'technical' | 'performance',
  updatedAt: string | null,
) => {
  if (!updatedAt) return { ok: false as const, reason: 'missing_token' as const };
  return {
    ok: true as const,
    technical: domain === 'technical',
    performance: domain === 'performance',
    expectedUpdatedAt: updatedAt,
  };
};

export const reuseOperationKey = (
  current: { signature: string; key: string } | null,
  signature: string,
  nextKey: string,
) => (current?.signature === signature ? current : { signature, key: nextKey });

export const reconcilePersistedBrand = (
  requestedBrandId: string | null,
  reloadedBrandId: string | null | undefined,
): 'applied' | 'not_applied' | 'unknown' => {
  if (reloadedBrandId === undefined) return 'unknown';
  return sameBrand(requestedBrandId, reloadedBrandId) ? 'applied' : 'not_applied';
};

/** PostgREST rejects with a plain object: `{ code, message, details, hint }`, not always an Error. */
export const catalogErrorParts = (error: unknown): { code: string; message: string } => {
  if (typeof error === 'string') return { code: '', message: error };
  if (error == null || typeof error !== 'object') return { code: '', message: '' };
  const record = error as { code?: unknown; message?: unknown; details?: unknown; error?: unknown };
  const nested = record.error != null && typeof record.error === 'object'
    ? record.error as { code?: unknown; message?: unknown }
    : null;
  const code = [record.code, nested?.code].find((item) => typeof item === 'string') ?? '';
  const message = [
    error instanceof Error ? error.message : null,
    typeof record.message === 'string' ? record.message : null,
    typeof record.details === 'string' ? record.details : null,
    typeof nested?.message === 'string' ? nested.message : null,
  ].find((item): item is string => Boolean(item)) ?? '';
  return { code, message };
};

const catalogErrorSignal = (error: unknown) => {
  const parts = catalogErrorParts(error);
  return `${parts.code} ${parts.message}`.trim();
};

export const needsReconcile = (error: unknown): boolean => {
  if (isDefinitiveConflict(error)) return false;
  return /catalog request timed out|failed to fetch|networkerror|network request failed|load failed|aborterror|the user aborted|gateway timeout|504|502|503|statement timeout|57014|canceling statement|lock timeout|55P03|deadlock|40P01/i.test(catalogErrorSignal(error));
};

export const CATALOG_CONFLICT_MESSAGE = 'המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.';

/** PT409 is the business conflict. 40001 remains recognized so an older response is not treated as uncertain. */
export const isDefinitiveConflict = (error: unknown): boolean =>
  /\bPT409\b|\b40001\b|changed before confirmation|changed before correction|changed before verification|המפרט השתנה בינתיים/i.test(catalogErrorSignal(error));

/** A browser abort or a dropped response does not prove the database transaction ended. A SQLSTATE does. */
export const mayStillBeRunning = (error: unknown): boolean => {
  if (isDefinitiveConflict(error)) return false;
  const signal = catalogErrorSignal(error);
  if (/57014|40P01|55P03|23514|42501/i.test(signal)) return false;
  return /catalog request timed out|failed to fetch|networkerror|network request failed|load failed|aborterror|the user aborted|gateway timeout|\b504\b|\b502\b|\b503\b/i.test(signal);
};

export type CatalogConflictHold = { productId: string } | null;

export const noteCatalogConflict = (productId: string): CatalogConflictHold => ({ productId });

export const catalogConflictBlocksSave = (hold: CatalogConflictHold, productId: string) =>
  Boolean(hold && hold.productId === productId);

/** Closing the editor or opening another product does not reconcile the conflict. */
export const catalogConflictAfterProductChange = (
  hold: CatalogConflictHold,
  _nextProductId: string | null,
): CatalogConflictHold => hold;

export type CatalogConflictTokens = {
  productId: string;
  brandId: string | null;
  specUpdatedAt: string | null;
  ready: boolean;
};

export type CatalogConflictSession = {
  hold: CatalogConflictHold;
  openedProductId: string | null;
  tokens: CatalogConflictTokens | null;
};

export const initialCatalogConflictSession = (): CatalogConflictSession => ({
  hold: null,
  openedProductId: null,
  tokens: null,
});

/** Reopening invalidates concurrency tokens. The list row is not copied in, and a hold stays until a successful refresh. */
export const reopenCatalogProduct = (session: CatalogConflictSession, productId: string | null): CatalogConflictSession => ({
  hold: session.hold,
  openedProductId: productId,
  tokens: productId ? { productId, brandId: null, specUpdatedAt: null, ready: false } : null,
});

export const catalogSaveDecision = (session: CatalogConflictSession, productId: string): 'allow' | 'blocked' | 'wait_for_tokens' => {
  if (catalogConflictBlocksSave(session.hold, productId)) return 'blocked';
  if (!session.tokens || session.tokens.productId !== productId || !session.tokens.ready) return 'wait_for_tokens';
  return 'allow';
};

export const conflictSavedLabels = (persisted: string[], stockPosted: 'remove' | 'add' | 'adjust' | null) => {
  const stock = stockPosted === 'remove' ? 'המכירה' : stockPosted === 'add' ? 'הקליטה' : stockPosted === 'adjust' ? 'תיקון המלאי' : null;
  return stock && !persisted.includes(stock) ? [stock, ...persisted] : [...persisted];
};

/** The failed stage is reported separately from writes that already succeeded. The draft is left untouched. */
export const recordCatalogConflict = (
  session: CatalogConflictSession,
  productId: string,
  saved: string[],
  failed: string,
  kind: 'save' | 'verification',
) => {
  const prefix = saved.length ? `נשמר: ${saved.join(', ')}. ` : '';
  const detail = failed ? `${failed} ` : '';
  const title = saved.length
    ? (kind === 'verification' ? 'הנתונים נשמרו, אך האימות לא הושלם' : 'שמירה חלקית')
    : (kind === 'verification' ? 'האימות לא נשמר' : 'השמירה לא הושלמה');
  return {
    session: { ...session, hold: noteCatalogConflict(productId) },
    title,
    description: `${prefix}${detail}${CATALOG_CONFLICT_MESSAGE} הטיוטה במסך נשמרה.`,
    advance: false as const,
    draftPreserved: true as const,
  };
};

/** A failed refresh keeps the hold and the previous tokens. Success replaces the tokens and releases that product's hold. */
export const refreshCatalogConflict = (
  session: CatalogConflictSession,
  productId: string,
  result: { ok: false } | { ok: true; brandId: string | null; specUpdatedAt: string | null },
): CatalogConflictSession => {
  if (!result.ok || session.openedProductId !== productId) return session;
  return {
    ...session,
    hold: session.hold?.productId === productId ? null : session.hold,
    tokens: { productId, brandId: result.brandId, specUpdatedAt: result.specUpdatedAt, ready: true },
  };
};

/** A conflict is never retried. A timeout stays uncertain. Another product can still be saved. */
export const followCatalogSave = (input: {
  error: unknown | null;
  hold: CatalogConflictHold;
  productId: string;
  reloadedProductId: string | null;
}): 'allow' | 'conflict' | 'uncertain' | 'failed' => {
  if (input.reloadedProductId && input.hold && input.reloadedProductId !== input.hold.productId) return 'allow';
  const holdNow = catalogConflictAfterProductChange(input.hold, input.reloadedProductId ?? input.productId);
  if (input.error && isDefinitiveConflict(input.error)) return 'conflict';
  if (catalogConflictBlocksSave(holdNow, input.productId)) return 'conflict';
  if (input.error && mayStillBeRunning(input.error)) return 'uncertain';
  if (input.error) return 'failed';
  return 'allow';
};

export const settleSave = async (run: () => Promise<boolean>): Promise<{ ok: boolean; pending: false }> => {
  try {
    return { ok: await run() === true, pending: false };
  } catch {
    return { ok: false, pending: false };
  }
};

export const beginSave = (inFlight: boolean) => (inFlight ? { started: false as const } : { started: true as const });

export interface StageTiming {
  stage: 'stock' | 'product' | 'threshold' | 'manufacturer' | 'spec' | 'technical_confirmation';
  action: 'skipped' | 'scheduled' | 'completed' | 'failed' | 'reconciled' | 'held';
  ms: number;
}

export const skippedStage = (stage: StageTiming['stage']): StageTiming => ({ stage, action: 'skipped', ms: 0 });

export const completedStage = (
  stage: StageTiming['stage'],
  startedAt: number,
  action: StageTiming['action'] = 'completed',
): StageTiming => ({ stage, action, ms: Math.max(0, Date.now() - startedAt) });

export const stagePlanTimings = (actions: Record<StageTiming['stage'], boolean>): StageTiming[] =>
  (['stock', 'product', 'threshold', 'manufacturer', 'spec', 'technical_confirmation'] as const).map((stage) =>
    actions[stage] ? { stage, action: 'scheduled' as const, ms: 0 } : skippedStage(stage));

export const catalogErrorMessage = (error: unknown): string => {
  const message = catalogErrorSignal(error);
  if (/not authorized|access denied|42501|permission denied|manager elevation required/i.test(message)) return 'אין הרשאה לפעולה הזו.';
  if (isDefinitiveConflict(error)) return CATALOG_CONFLICT_MESSAGE;
  if (/catalog request timed out|statement timeout|57014|canceling statement/i.test(message)) return 'השמירה נמשכה מעבר לזמן הסביר. נבדק מה נשמר, ולא סומנה הצלחה כל עוד התוצאה לא אומתה.';
  if (/lock timeout|55P03/i.test(message)) return 'השמירה המתינה לנעילה ולא הושלמה. לא סומנה הצלחה.';
  if (/deadlock|40P01/i.test(message)) return 'השמירה התנגשה בפעולה אחרת ולא הושלמה. לא סומנה הצלחה.';
  if (/failed to fetch|networkerror|network request failed|load failed|aborterror|the user aborted/i.test(message)) return 'החיבור נקטע לפני שהתקבלה תשובה. לא סומן שהשמירה הצליחה.';
  if (/product manufacturer conflicts with the assigned tire model/i.test(message)) return 'היצרן שנבחר אינו היצרן של הדגם השמור. היצרן לא עודכן.';
  if (/changing a verified manufacturer requires explicit correction/i.test(message)) return 'שינוי יצרן במפרט מאומת נדחה. היצרן לא עודכן.';
  if (/manufacturer correction ticket was not consumed/i.test(message)) return 'תיקון היצרן לא הושלם. היצרן לא עודכן.';
  if (/manufacturer does not exist/i.test(message)) return 'היצרן שנבחר אינו קיים.';
  if (/could not find the function|PGRST202|schema cache/i.test(message)) return 'בדיקת המקביליות עדיין לא מותקנת בשרת. הפעולה לא בוצעה.';
  if (/model name does not match/i.test(message)) return 'שם הדגם אינו תואם לדגם הקנוני.';
  if (/different manufacturer/i.test(message)) return 'הדגם שייך ליצרן אחר.';
  if (/structured variant|contradict/i.test(message)) return 'השדות המובנים סותרים את הסימונים הקיימים. לא בוצע יישור אוטומטי.';
  if (/technical change/i.test(message)) return 'שינוי במפרט מאומת דורש אישור מפורש או ביטול אימות.';
  if (/performance change/i.test(message)) return 'שינוי בדירוג מאומת דורש אישור מפורש או ביטול אימות.';
  if (/platform administrator|shared catalog/i.test(message)) return 'רישום דגם או כינוי חדש שמור למנהל הפלטפורמה.';
  if (/unknown performance value cannot be verified/i.test(message)) return 'אי אפשר לאמת דירוג כשחלק מהקבוצות עדיין לא ידועות.';
  if (/empty specification cannot be verified/i.test(message)) return 'אי אפשר לאמת מפרט ריק.';
  if (/[\u0590-\u05FF]/.test(message)) return message;
  return 'השמירה נדחתה והנתונים שנשמרו קודם לא הוצגו כהצלחה מלאה.';
};
