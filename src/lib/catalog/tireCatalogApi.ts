import { supabase } from '@/integrations/supabase/client';
import { attachManagerProductCosts } from '@/lib/v2/managerReads';
import type { Database } from '@/integrations/supabase/types';
import {
  acceptedTechnicalConfirmation,
  booleanToTri,
  buildSpecWrite,
  catalogErrorMessage,
  draftForOutsideWrite,
  concurrencyTokenAfterFailure,
  emptySpec,
  isStale,
  needsReconcile,
  SAVE_STAGE_BUDGET_MS,
  type Applicability,
  type SpecDraft,
  type VerificationState,
} from '@/lib/catalog/tireCatalog';

type SpecRow = Database['public']['Tables']['product_tire_specs']['Row'];

const asState = (value: string): VerificationState =>
  value === 'verified' || value === 'partial' ? value : 'unverified';

const asApplicability = (value: string): Applicability =>
  value === 'applicable' || value === 'not_applicable' ? value : 'unknown';

export const draftFromRow = (row: SpecRow): SpecDraft => ({
  tireModelId: row.tire_model_id,
  modelName: row.model_name,
  widthMm: row.width_mm,
  aspectRatio: row.aspect_ratio,
  rimInch: row.rim_inch,
  construction: row.construction === 'R' || row.construction === 'D' || row.construction === 'B' ? row.construction : null,
  loadIndex: row.load_index,
  loadIndexSecondary: row.load_index_secondary,
  speedRating: row.speed_rating,
  extraLoad: booleanToTri(row.extra_load),
  runFlat: booleanToTri(row.run_flat),
  acousticFoam: booleanToTri(row.acoustic_foam),
  oemHomologation: row.oem_homologation,
  extraMarks: row.extra_marks ?? [],
  manufacturerMarking: row.manufacturer_marking,
  internalSku: row.internal_sku,
  manufacturerSku: row.manufacturer_sku,
  verificationState: asState(row.verification_state),
  verifiedBy: row.verified_by,
  verifiedAt: row.verified_at,
  wetGrip: row.wet_grip_class,
  fuel: row.fuel_efficiency_class,
  noiseDb: row.external_noise_db,
  noiseClass: row.external_noise_class,
  euApplicability: asApplicability(row.eu_label_applicability),
  euEvidence: row.eu_label_evidence === 'label' ? 'label' : null,
  utqgTraction: row.utqg_traction,
  utqgTemperature: row.utqg_temperature,
  utqgTreadwear: row.utqg_treadwear,
  utqgApplicability: asApplicability(row.utqg_applicability),
  utqgEvidence: row.utqg_sidewall_evidence === 'sidewall' ? 'sidewall' : null,
  performanceState: asState(row.performance_verification_state),
  performanceVerifiedBy: row.performance_verified_by,
  performanceVerifiedAt: row.performance_verified_at,
  updatedAt: row.updated_at,
});

export const loadTireSpec = async (businessId: string, productId: string): Promise<SpecDraft | null> => {
  const { data, error } = await supabase
    .from('product_tire_specs')
    .select('*')
    .eq('business_id', businessId)
    .eq('product_id', productId)
    .maybeSingle();
  if (error) throw new Error(catalogErrorMessage(error));
  return data ? draftFromRow(data) : null;
};

const confirmationFailure = async (
  businessId: string,
  productId: string,
  ownWrite: string | null,
  message: string,
) => {
  const reloaded = await loadTireSpec(businessId, productId).catch(() => null);
  const token = concurrencyTokenAfterFailure(null, reloaded?.updatedAt ?? null, ownWrite);
  const error = new Error(message) as Error & { recoverableSpec?: SpecDraft | null };
  error.recoverableSpec = token && reloaded && reloaded.updatedAt === token ? reloaded : null;
  return error;
};

const PAGE_SIZE = 1000;

const readPages = async <T>(
  query: (from: number, to: number) => PromiseLike<{ data: T[] | null; error: { message: string } | null }>,
): Promise<T[]> => {
  const rows: T[] = [];
  for (let from = 0; from < PAGE_SIZE * 20; from += PAGE_SIZE) {
    const { data, error } = await query(from, from + PAGE_SIZE - 1);
    if (error) throw new Error(error.message);
    const batch = data ?? [];
    rows.push(...batch);
    if (batch.length < PAGE_SIZE) return rows;
  }
  throw new Error('catalog page limit');
};

export const loadManufacturers = async () => {
  let brands: Array<{ id: string; name: string }> = [];
  let brandError: string | null = null;
  try {
    brands = await readPages((from, to) => supabase.from('brands').select('id, name').order('name').range(from, to));
  } catch (error) {
    brandError = error instanceof Error ? error.message : 'manufacturer load failed';
  }
  let aliases: Array<{ brandId: string; alias: string }> = [];
  let aliasError: string | null = null;
  if (!brandError) {
    try {
      const rows = await readPages((from, to) => supabase.from('brand_aliases').select('brand_id, alias_name').range(from, to));
      aliases = rows.map((alias) => ({ brandId: alias.brand_id, alias: alias.alias_name }));
    } catch (error) {
      aliasError = error instanceof Error ? error.message : 'alias load failed';
    }
  }
  return { brands, aliases, brandError, aliasError };
};

export const loadModelsForBrand = async (brandId: string) => {
  try {
    const rows = await readPages((from, to) => supabase
      .from('tire_models')
      .select('id, brand_id, model_name')
      .eq('brand_id', brandId)
      .order('model_name')
      .range(from, to));
    let modelAliases: Array<{ modelId: string; alias: string }> = [];
    let aliasError: string | null = null;
    try {
      const aliasRows = await readPages((from, to) => supabase
        .from('tire_model_aliases')
        .select('tire_model_id, alias_name')
        .eq('brand_id', brandId)
        .range(from, to));
      modelAliases = aliasRows.map((alias) => ({ modelId: alias.tire_model_id, alias: alias.alias_name }));
    } catch (error) {
      aliasError = error instanceof Error ? error.message : 'model alias load failed';
    }
    return {
      models: rows.map((model) => ({ id: model.id, brandId: model.brand_id, name: model.model_name })),
      modelAliases,
      error: null as string | null,
      aliasError,
    };
  } catch (error) {
    return {
      models: [],
      modelAliases: [],
      error: error instanceof Error ? error.message : 'model load failed',
      aliasError: null as string | null,
    };
  }
};

const registrationResult = (data: unknown) => {
  const row = data && typeof data === 'object' ? data as Record<string, unknown> : null;
  const id = typeof row?.id === 'string' ? row.id : '';
  const name = typeof row?.name === 'string' ? row.name : '';
  const outcome = row?.outcome === 'resolved' ? 'resolved' as const : 'created' as const;
  if (!id || !name) throw new Error('הרישום לא החזיר זהות קנונית.');
  return { id, name, outcome };
};

export const registerManufacturer = async (businessId: string, name: string, aliases: string[]) => {
  const { data, error } = await supabase.rpc('register_catalog_manufacturer', {
    p_business_id: businessId,
    p_name: name,
    p_aliases: aliases,
  });
  if (error) throw new Error(error.message);
  return registrationResult(data);
};

export const registerTireModel = async (businessId: string, brandId: string, name: string, aliases: string[]) => {
  const { data, error } = await supabase.rpc('register_catalog_tire_model', {
    p_business_id: businessId,
    p_brand_id: brandId,
    p_name: name,
    p_aliases: aliases,
  });
  if (error) throw new Error(error.message);
  return registrationResult(data);
};

export const loadActorName = async (userId: string | null): Promise<string | null> => {
  if (!userId) return null;
  const { data, error } = await supabase.from('profiles').select('display_name, first_name, last_name').eq('id', userId).maybeSingle();
  if (error || !data) return null;
  const named = data.display_name?.trim() || [data.first_name, data.last_name].filter(Boolean).join(' ').trim();
  return named || null;
};

export const canVerifyTechnical = async (businessId: string): Promise<boolean> => {
  const { data, error } = await supabase.rpc('can_verify_product_tire_spec', { p_business_id: businessId });
  if (error) return false;
  return data === true;
};

const rawCatalogError = (error: { message?: string; code?: string } | null) => {
  if (!error) return;
  throw new Error(`${error.code ?? ''} ${error.message ?? 'catalog rpc failed'}`.trim());
};

export const runBudgeted = async <T>(run: (signal: AbortSignal) => Promise<T>): Promise<T> => {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), SAVE_STAGE_BUDGET_MS);
  try {
    return await run(controller.signal);
  } catch (error) {
    if (controller.signal.aborted) throw new Error('catalog request timed out');
    throw error;
  } finally {
    clearTimeout(timer);
  }
};

const persistColumns = async (
  businessId: string,
  productId: string,
  previous: SpecDraft | null,
  next: SpecDraft,
  signal?: AbortSignal,
) => {
  const write = buildSpecWrite(previous ?? emptySpec(), next);
  if (!previous) {
    const { data, error } = await supabase
      .from('product_tire_specs')
      .insert({ product_id: productId, business_id: businessId, ...write.columns })
      .select('*')
      .abortSignal(signal ?? new AbortController().signal)
      .single();
    if (error) throw new Error(catalogErrorMessage(error));
    return draftFromRow(data);
  }
  if (!write.changed) return previous;
  if (!previous.updatedAt) throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  const { data, error } = await supabase
    .from('product_tire_specs')
    .update(write.columns)
    .eq('business_id', businessId)
    .eq('product_id', productId)
    .eq('updated_at', previous.updatedAt)
    .select('*')
    .abortSignal(signal ?? new AbortController().signal);
  if (error) throw new Error(catalogErrorMessage(error));
  const row = data?.[0];
  if (!row) throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  return draftFromRow(row);
};

export const saveTireSpec = async (
  businessId: string,
  productId: string,
  previous: SpecDraft | null,
  next: SpecDraft,
  signal?: AbortSignal,
) => persistColumns(businessId, productId, previous, next, signal);

export const confirmTechnicalSpec = async (
  businessId: string,
  productId: string,
  previous: SpecDraft | null,
  next: SpecDraft,
  state: 'partial' | 'verified',
) => {
  const baseline = previous ?? emptySpec();
  const outside = draftForOutsideWrite(baseline, next);
  const outsideWrite = buildSpecWrite(baseline, outside);
  const saved = !previous || outsideWrite.changed
    ? await runBudgeted((signal) => persistColumns(businessId, productId, previous, outside, signal))
    : previous;
  const fresh = await loadTireSpec(businessId, productId);
  if (!fresh || isStale(saved.updatedAt, fresh.updatedAt)) {
    throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  }
  if (!fresh.updatedAt) throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  try {
    await runBudgeted(async (signal) => {
      const { error } = await supabase.rpc('confirm_product_tire_specification_at', {
        p_business_id: businessId,
        p_product_id: productId,
        p_tire_model_id: next.tireModelId,
        p_width_mm: next.widthMm,
        p_aspect_ratio: next.aspectRatio,
        p_rim_inch: next.rimInch,
        p_construction: next.construction,
        p_load_index: next.loadIndex,
        p_speed_rating: next.speedRating,
        p_extra_load: next.extraLoad === 'yes' ? true : next.extraLoad === 'no' ? false : null,
        p_run_flat: next.runFlat === 'yes' ? true : next.runFlat === 'no' ? false : null,
        p_acoustic_foam: next.acousticFoam === 'yes' ? true : next.acousticFoam === 'no' ? false : null,
        p_oem_homologation: next.oemHomologation,
        p_verification_state: state,
        p_expected_updated_at: fresh.updatedAt,
      }).abortSignal(signal);
      rawCatalogError(error);
    });
  } catch (error) {
    if (needsReconcile(error)) {
      const current = await loadTireSpec(businessId, productId).catch(() => null);
      if (
        current
        && current.updatedAt
        && current.updatedAt !== fresh.updatedAt
        && acceptedTechnicalConfirmation(current, state)
      ) return current;
      throw error instanceof Error ? error : new Error('catalog request timed out');
    }
    throw await confirmationFailure(businessId, productId, saved.updatedAt, catalogErrorMessage(error));
  }
  const confirmed = await loadTireSpec(businessId, productId);
  if (!acceptedTechnicalConfirmation(confirmed, state)) {
    throw new Error('האימות לא נרשם בשרת.');
  }
  return confirmed;
};

export const confirmPerformanceSpec = async (
  businessId: string,
  productId: string,
  previous: SpecDraft | null,
  next: SpecDraft,
  state: 'partial' | 'verified',
) => {
  const saved = await runBudgeted((signal) => persistColumns(businessId, productId, previous, next, signal));
  const fresh = await loadTireSpec(businessId, productId);
  if (!fresh || isStale(saved.updatedAt, fresh.updatedAt)) {
    throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  }
  if (!fresh.updatedAt) throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  try {
    await runBudgeted(async (signal) => {
      const { error } = await supabase.rpc('confirm_product_tire_performance_at', {
        p_business_id: businessId,
        p_product_id: productId,
        p_wet_grip_class: fresh.wetGrip,
        p_fuel_efficiency_class: fresh.fuel,
        p_external_noise_db: fresh.noiseDb,
        p_external_noise_class: fresh.noiseClass,
        p_eu_label_applicability: fresh.euApplicability,
        p_eu_label_evidence: fresh.euEvidence,
        p_utqg_traction: fresh.utqgTraction,
        p_utqg_temperature: fresh.utqgTemperature,
        p_utqg_treadwear: fresh.utqgTreadwear,
        p_utqg_applicability: fresh.utqgApplicability,
        p_utqg_sidewall_evidence: fresh.utqgEvidence,
        p_performance_verification_state: state,
        p_expected_updated_at: fresh.updatedAt,
      }).abortSignal(signal);
      rawCatalogError(error);
    });
  } catch (error) {
    if (needsReconcile(error)) {
      const current = await loadTireSpec(businessId, productId).catch(() => null);
      if (
        current
        && current.performanceState === state
        && current.updatedAt
        && current.updatedAt !== fresh.updatedAt
        && current.performanceVerifiedAt
      ) return current;
      throw error instanceof Error ? error : new Error('catalog request timed out');
    }
    throw await confirmationFailure(businessId, productId, saved.updatedAt, catalogErrorMessage(error));
  }
  const confirmed = await loadTireSpec(businessId, productId);
  if (!confirmed || confirmed.performanceState !== state || !confirmed.performanceVerifiedAt) {
    throw new Error('אימות הביצועים לא נרשם בשרת.');
  }
  return confirmed;
};

export const setProductManufacturer = async (
  businessId: string,
  productId: string,
  brandId: string | null,
  specExists: boolean,
  expectedBrandId: string | null,
) => {
  if (!specExists) return 'direct' as const;
  await runBudgeted(async (signal) => {
    const { error } = await supabase.rpc('catalog_set_product_manufacturer_at', {
      p_business_id: businessId,
      p_product_id: productId,
      p_brand_id: brandId,
      p_expected_brand_id: expectedBrandId,
    }).abortSignal(signal);
    rawCatalogError(error);
  });
  return 'rpc' as const;
};

export const loadProductEditorFields = async (businessId: string, productId: string) => {
  const data = await runBudgeted(async (signal) => {
    const result = await supabase
      .from('products')
      .select('name, barcode, price, location, expiration_date, image, product_category_id, enable_whatsapp_supplier_notification, brand_id')
      .eq('id', productId)
      .eq('business_id', businessId)
      .abortSignal(signal)
      .maybeSingle();
    rawCatalogError(result.error);
    return result.data;
  });
  if (!data) return data;
  const [withCost] = await attachManagerProductCosts(businessId, [{ id: productId, ...data }]);
  return { ...data, cost: withCost.cost };
};

export const loadProductBrandId = async (businessId: string, productId: string): Promise<string | null> => {
  const data = await runBudgeted(async (signal) => {
    const result = await supabase
      .from('products')
      .select('brand_id')
      .eq('id', productId)
      .eq('business_id', businessId)
      .abortSignal(signal)
      .maybeSingle();
    rawCatalogError(result.error);
    return result.data;
  });
  return data?.brand_id ?? null;
};

export const listBusinessSpecs = async (businessId: string) => {
  const { data, error } = await supabase
    .from('product_tire_specs')
    .select('product_id, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating, verification_state, eu_label_applicability, utqg_applicability, wet_grip_class, fuel_efficiency_class, external_noise_db, external_noise_class, utqg_traction, utqg_temperature, utqg_treadwear, performance_verification_state')
    .eq('business_id', businessId);
  if (error) throw new Error(catalogErrorMessage(error));
  return data ?? [];
};
