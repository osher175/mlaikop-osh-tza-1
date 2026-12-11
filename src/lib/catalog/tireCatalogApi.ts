import { supabase } from '@/integrations/supabase/client';
import type { Database } from '@/integrations/supabase/types';
import {
  booleanToTri,
  buildSpecWrite,
  catalogErrorMessage,
  concurrencyTokenAfterFailure,
  emptySpec,
  isStale,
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

export const loadCatalogChoices = async (brandId: string | null) => {
  const [brands, aliases, models] = await Promise.all([
    supabase.from('brands').select('id, name').order('name'),
    supabase.from('brand_aliases').select('brand_id, alias_name'),
    brandId
      ? supabase.from('tire_models').select('id, brand_id, model_name').eq('brand_id', brandId).order('model_name')
      : Promise.resolve({ data: [], error: null }),
  ]);
  if (brands.error) throw new Error(catalogErrorMessage(brands.error));
  if (aliases.error) throw new Error(catalogErrorMessage(aliases.error));
  if (models.error) throw new Error(catalogErrorMessage(models.error));
  return {
    brands: brands.data ?? [],
    aliases: (aliases.data ?? []).map((alias) => ({ brandId: alias.brand_id, alias: alias.alias_name })),
    models: (models.data ?? []).map((model) => ({ id: model.id, brandId: model.brand_id, name: model.model_name })),
  };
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

const persistColumns = async (
  businessId: string,
  productId: string,
  previous: SpecDraft | null,
  next: SpecDraft,
) => {
  const write = buildSpecWrite(previous ?? emptySpec(), next);
  if (!previous) {
    const { data, error } = await supabase
      .from('product_tire_specs')
      .insert({ product_id: productId, business_id: businessId, ...write.columns })
      .select('*')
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
    .select('*');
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
) => persistColumns(businessId, productId, previous, next);

export const confirmTechnicalSpec = async (
  businessId: string,
  productId: string,
  previous: SpecDraft | null,
  next: SpecDraft,
  state: 'partial' | 'verified',
) => {
  const saved = await persistColumns(businessId, productId, previous, next);
  const fresh = await loadTireSpec(businessId, productId);
  if (!fresh || isStale(saved.updatedAt, fresh.updatedAt)) {
    throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  }
  if (!fresh.updatedAt) throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  const { error } = await supabase.rpc('confirm_product_tire_specification_at', {
    p_business_id: businessId,
    p_product_id: productId,
    p_tire_model_id: fresh.tireModelId,
    p_width_mm: fresh.widthMm,
    p_aspect_ratio: fresh.aspectRatio,
    p_rim_inch: fresh.rimInch,
    p_construction: fresh.construction,
    p_load_index: fresh.loadIndex,
    p_speed_rating: fresh.speedRating,
    p_extra_load: fresh.extraLoad === 'yes' ? true : fresh.extraLoad === 'no' ? false : null,
    p_run_flat: fresh.runFlat === 'yes' ? true : fresh.runFlat === 'no' ? false : null,
    p_acoustic_foam: fresh.acousticFoam === 'yes' ? true : fresh.acousticFoam === 'no' ? false : null,
    p_oem_homologation: fresh.oemHomologation,
    p_verification_state: state,
    p_expected_updated_at: fresh.updatedAt,
  });
  if (error) throw await confirmationFailure(businessId, productId, saved.updatedAt, catalogErrorMessage(error));
  const confirmed = await loadTireSpec(businessId, productId);
  if (!confirmed || confirmed.verificationState !== state || !confirmed.verifiedAt || !confirmed.verifiedBy) {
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
  const saved = await persistColumns(businessId, productId, previous, next);
  const fresh = await loadTireSpec(businessId, productId);
  if (!fresh || isStale(saved.updatedAt, fresh.updatedAt)) {
    throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
  }
  if (!fresh.updatedAt) throw new Error('המפרט השתנה בינתיים. רעננו את המוצר לפני שמירה.');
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
  });
  if (error) throw await confirmationFailure(businessId, productId, saved.updatedAt, catalogErrorMessage(error));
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
  const { error } = await supabase.rpc('catalog_set_product_manufacturer_at', {
    p_business_id: businessId,
    p_product_id: productId,
    p_brand_id: brandId,
    p_expected_brand_id: expectedBrandId,
  });
  if (error) throw new Error(catalogErrorMessage(error));
  return 'rpc' as const;
};

export const listBusinessSpecs = async (businessId: string) => {
  const { data, error } = await supabase
    .from('product_tire_specs')
    .select('product_id, width_mm, aspect_ratio, rim_inch, construction, load_index, speed_rating, verification_state, eu_label_applicability, utqg_applicability, wet_grip_class, fuel_efficiency_class, external_noise_db, external_noise_class, utqg_traction, utqg_temperature, utqg_treadwear, performance_verification_state')
    .eq('business_id', businessId);
  if (error) throw new Error(catalogErrorMessage(error));
  return data ?? [];
};
