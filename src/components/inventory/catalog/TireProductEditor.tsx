import React from 'react';
import { Button } from '@/components/ui/button';
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover';
import { Command, CommandEmpty, CommandGroup, CommandInput, CommandItem, CommandList } from '@/components/ui/command';
import { BillingLockedButton } from '@/components/billing/BillingLockedButton';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Switch } from '@/components/ui/switch';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { ImageUpload } from '@/components/ui/image-upload';
import { ProductAgingNote } from '@/components/v2/reports/ProductAgingNote';
import {
  CONSTRUCTIONS,
  EU_CLASSES,
  NOISE_CLASSES,
  SPEED_KMH,
  SPEED_RATINGS,
  UTQG_TEMPERATURE,
  UTQG_TRACTION,
  applicabilityLabel,
  formatSize,
  formatVerifiedAt,
  missingPerformanceFields,
  incompatibleModelPatch,
  manufacturerListState,
  missingTechnicalFields,
  performanceCanBeVerified,
  performanceCompleteness,
  specConflicts,
  technicalCanBePartial,
  technicalCompleteness,
  verificationLabel,
  type Applicability,
  type SpecDraft,
  type TriState,
  type VerificationState,
} from '@/lib/catalog/tireCatalog';
import { CatalogRegistrationDialog } from '@/components/inventory/catalog/CatalogRegistrationDialog';
import { ChevronDown, ChevronLeft, ChevronRight, CloudRain, Fuel, Gauge, Info, Layers, Scan, ShieldCheck, Volume2 } from 'lucide-react';

export type EditorTab = 'general' | 'technical' | 'performance';

export interface GeneralDraft {
  name: string;
  barcode: string;
  product_category_id: string;
  quantity: number;
  low_stock_threshold: number;
  cost: number | null;
  price: number;
  location: string;
  expiration_date: string;
  image: string;
  enable_whatsapp_supplier_notification: boolean;
  brandId: string;
  correctionReason: string;
  quantityChanged: boolean;
}

interface Choice { id: string; name: string }
interface ModelChoice { id: string; brandId: string; name: string }

interface TireProductEditorProps {
  productName: string;
  barcode: string;
  tab: EditorTab;
  onTab: (tab: EditorTab) => void;
  general: GeneralDraft;
  onGeneral: (patch: Partial<GeneralDraft>) => void;
  categories: Choice[];
  onAddCategory?: () => void;
  onScan?: () => void;
  brands: Choice[];
  aliases?: Array<{ brandId: string; alias: string }>;
  modelAliases?: Array<{ modelId: string; alias: string }>;
  manufacturerStatus?: 'loading' | 'error' | 'ready';
  modelStatus?: 'loading' | 'error' | 'ready';
  brandQuery: string;
  onBrandQuery: (value: string) => void;
  models: ModelChoice[];
  modelQuery: string;
  onModelQuery: (value: string) => void;
  onRegisterManufacturer?: (name: string, aliases: string[]) => Promise<void>;
  onRegisterModel?: (name: string, aliases: string[]) => Promise<void>;
  initialRegistration?: 'manufacturer' | 'model' | null;
  spec: SpecDraft | null;
  drafting: boolean;
  onStartTire: () => void;
  onSpec: (patch: Partial<SpecDraft>) => void;
  actorName: string | null;
  performanceActorName: string | null;
  canVerify: boolean;
  canRegisterModel: boolean;
  checkedTechnical: boolean;
  checkedPerformance: boolean;
  onCheckedTechnical: (value: boolean) => void;
  onCheckedPerformance: (value: boolean) => void;
  onConfirmTechnical: (state: 'partial' | 'verified') => void;
  onConfirmPerformance: (state: 'partial' | 'verified') => void;
  loading: boolean;
  catalogError: string | null;
  positionLabel: string;
  onPrevious?: () => void;
  onNext?: () => void;
  onCancel: () => void;
  onSave: () => void;
  onSaveNext: () => void;
  showAging: boolean;
}

const tabClass = (active: boolean) =>
  `flex h-12 flex-1 items-center justify-center gap-2 rounded-xl border text-sm font-semibold ${active ? 'border-primary/30 bg-primary/15 text-primary' : 'border-transparent bg-muted/70 text-muted-foreground'}`;

const card = 'rounded-2xl border bg-card p-4 shadow-sm';

const TriSelect: React.FC<{ label: string; value: TriState; onChange: (value: TriState) => void }> = ({ label, value, onChange }) => (
  <div>
    <Label className="mb-1 block text-xs text-muted-foreground">{label}</Label>
    <Select value={value} onValueChange={(next) => onChange(next as TriState)}>
      <SelectTrigger className="h-9 bg-background"><SelectValue /></SelectTrigger>
      <SelectContent>
        <SelectItem value="yes">כן</SelectItem>
        <SelectItem value="no">לא</SelectItem>
        <SelectItem value="unknown">לא ידוע</SelectItem>
      </SelectContent>
    </Select>
  </div>
);

const ClassRow: React.FC<{ label: string; values: readonly string[]; value: string | null; disabled: boolean; onChange: (value: string | null) => void }> = ({ label, values, value, disabled, onChange }) => (
  <div>
    <div className="mb-2 flex items-center justify-between gap-2 text-xs">
      <span className="font-medium">{label}</span>
      <button type="button" className="text-muted-foreground underline-offset-2 hover:underline disabled:opacity-40" disabled={disabled} onClick={() => onChange(null)}>לא ידוע</button>
    </div>
    <div className="flex flex-wrap gap-1.5">
      {values.map((item) => (
        <button key={item} type="button" disabled={disabled} className={`h-9 min-w-9 rounded-full border px-2 text-sm font-semibold ${value === item ? 'border-primary bg-primary text-primary-foreground' : 'bg-background'} disabled:opacity-40`} onClick={() => onChange(item)}>{item}</button>
      ))}
    </div>
  </div>
);

const ApplicabilityControl: React.FC<{ value: Applicability; onChange: (value: Applicability) => void }> = ({ value, onChange }) => (
  <div className="flex flex-wrap gap-1">
    {(['unknown', 'applicable', 'not_applicable'] as const).map((item) => (
      <button key={item} type="button" className={`rounded-full border px-3 py-1 text-xs ${value === item ? 'border-primary bg-primary/10 font-semibold text-primary' : 'bg-background'}`} onClick={() => onChange(item)}>{applicabilityLabel(item)}</button>
    ))}
  </div>
);

const StatusLine: React.FC<{ label: string; state: VerificationState; at: string | null; name: string | null }> = ({ label, state, at, name }) => (
  <div className="text-sm">
    <div className="flex items-center justify-between gap-2">
      <span className="font-medium">{label}</span>
      <span className={state === 'verified' ? 'font-semibold text-emerald-700' : state === 'partial' ? 'font-semibold text-amber-700' : 'text-muted-foreground'}>{verificationLabel(state)}</span>
    </div>
    <p className="mt-1 text-xs text-muted-foreground">
      {state === 'unverified' ? 'אין אימות שמור' : name ? `אושר על ידי ${name}` : 'שם המאמת אינו זמין'}
      {at ? ` · ${formatVerifiedAt(at)}` : ''}
    </p>
  </div>
);

const Bar: React.FC<{ filled: number; total: number; tone: 'green' | 'amber' }> = ({ filled, total, tone }) => (
  <div className="mt-1 h-2 rounded-full bg-muted">
    <div className={`h-2 rounded-full ${tone === 'green' ? 'bg-emerald-500' : 'bg-amber-500'}`} style={{ width: `${total === 0 ? 0 : (filled / total) * 100}%` }} />
  </div>
);

const SearchableSelect: React.FC<{
  label: string;
  value: string;
  placeholder: string;
  options: Array<{ id: string; label: string; search: string }>;
  emptyText: string;
  listState?: 'loading' | 'error' | 'empty' | 'ready';
  statusText?: string | null;
  actionLabel?: string;
  actionDisabled?: boolean;
  onAction?: () => void;
  onChange: (id: string) => void;
}> = ({ label, value, placeholder, options, emptyText, listState = 'ready', statusText, actionLabel, actionDisabled, onAction, onChange }) => {
  const [open, setOpen] = React.useState(false);
  const selected = options.find((option) => option.id === value);
  return (
    <div>
      <Label className="text-xs">{label}</Label>
      <Popover open={open} onOpenChange={setOpen}>
        <PopoverTrigger asChild>
          <Button type="button" variant="outline" className="mt-1 h-9 w-full justify-between px-3 font-normal">
            <span className="truncate" dir="ltr">{selected?.label ?? placeholder}</span>
            <ChevronDown className="h-4 w-4 opacity-60" />
          </Button>
        </PopoverTrigger>
        <PopoverContent className="w-[var(--radix-popover-trigger-width)] p-0" align="start">
          <Command filter={(item, search, keywords) => {
            const haystack = `${item} ${(keywords ?? []).join(' ')}`.toLowerCase();
            const needle = search.trim().toLowerCase();
            return !needle || haystack.includes(needle) ? 1 : 0;
          }}>
            <CommandInput placeholder="חיפוש לפי שם או כינוי" />
            <CommandList>
              <CommandEmpty>{listState === 'loading' ? 'טוען…' : listState === 'error' ? (statusText || emptyText) : emptyText}</CommandEmpty>
              <CommandGroup>
                {options.map((option) => (
                  <CommandItem key={option.id} value={option.id} keywords={[option.label, option.search]} onSelect={() => { onChange(option.id); setOpen(false); }}>
                    <span dir="ltr">{option.label}</span>
                  </CommandItem>
                ))}
              </CommandGroup>
            </CommandList>
          </Command>
        </PopoverContent>
      </Popover>
      {statusText ? <p className={`mt-1 text-xs ${listState === 'error' ? 'text-destructive' : 'text-muted-foreground'}`}>{statusText}</p> : null}
      {actionLabel ? (
        <Button type="button" variant="ghost" className="mt-1 h-8 px-2 text-xs" disabled={actionDisabled} onClick={onAction}>
          {actionLabel}
        </Button>
      ) : null}
    </div>
  );
};

const ScaleColumn: React.FC<{ title: string; icon: React.ReactNode; selected: string | null }> = ({ title, icon, selected }) => (
  <div>
    <div className="mb-1 flex items-center justify-center gap-1 text-[11px] font-semibold">{icon}{title}</div>
    <div className="space-y-0.5">
      {EU_CLASSES.map((item, index) => (
        <div key={item} className="flex items-center gap-1">
          <div className={`flex h-5 items-center rounded-sm px-1.5 text-[11px] font-bold text-white ${item === 'A' ? 'bg-emerald-600' : item === 'B' ? 'bg-lime-500' : item === 'C' ? 'bg-yellow-400 text-slate-900' : item === 'D' ? 'bg-orange-500' : 'bg-red-600'}`} style={{ width: `${68 - index * 8}px` }}>{item}</div>
          {selected === item ? <span className="text-xs font-bold text-primary">◀</span> : <span className="w-3" />}
        </div>
      ))}
    </div>
  </div>
);

export const TireProductEditor: React.FC<TireProductEditorProps> = ({
  productName, barcode, tab, onTab, general, onGeneral, categories, onAddCategory, onScan,
  brands, aliases = [], modelAliases = [], manufacturerStatus = 'ready', modelStatus = 'ready', brandQuery, onBrandQuery, models, modelQuery, onModelQuery,
  onRegisterManufacturer, onRegisterModel, initialRegistration = null, spec, drafting, onStartTire, onSpec,
  actorName, performanceActorName, canVerify, canRegisterModel, checkedTechnical, checkedPerformance,
  onCheckedTechnical, onCheckedPerformance, onConfirmTechnical, onConfirmPerformance, loading, catalogError,
  positionLabel, onPrevious, onNext, onCancel, onSave, onSaveNext, showAging,
}) => {
  const [registration, setRegistration] = React.useState<'manufacturer' | 'model' | null>(initialRegistration);
  const [registrationPending, setRegistrationPending] = React.useState(false);
  const [registrationError, setRegistrationError] = React.useState<string | null>(null);
  const shown = spec;
  const size = shown ? formatSize(shown) : null;
  const technical = shown ? technicalCompleteness(shown) : { filled: 0, total: 6, unresolved: false };
  const performance = shown ? performanceCompleteness(shown) : { filled: 0, total: 7, unresolved: false };
  const conflicts = shown ? specConflicts(shown, models.find((model) => model.id === shown.tireModelId)?.brandId ?? null, general.brandId || null) : [];
  const blocking = conflicts.some((conflict) => conflict.code !== 'unresolved_model' && conflict.code !== 'legacy_mark');
  const visibleModels = models.filter((model) => !general.brandId || model.brandId === general.brandId);
  const brandName = brands.find((brand) => brand.id === general.brandId)?.name ?? '';
  const brandList = manufacturerListState(manufacturerStatus, brands.length);
  const modelList = !general.brandId ? 'empty' as const : manufacturerListState(modelStatus, visibleModels.length);
  const brandStatusText = brandList === 'loading' ? 'טוען יצרנים…' : brandList === 'error' ? 'טעינת היצרנים נכשלה. זו אינה רשימה ריקה.' : brandList === 'empty' ? 'אין יצרנים רשומים.' : null;
  const modelStatusText = !general.brandId
    ? 'בחרו יצרן כדי לראות את הדגמים שלו.'
    : modelList === 'loading' ? 'טוען דגמים…' : modelList === 'error' ? 'טעינת הדגמים נכשלה. זו אינה רשימה ריקה.' : modelList === 'empty' ? 'אין דגמים ליצרן שנבחר.' : null;
  const chooseBrand = (value: string) => {
    const brandId = value === 'none' ? '' : value;
    const patch = incompatibleModelPatch(brandId, general.brandId, shown, models);
    onGeneral({ brandId });
    if (patch) onSpec(patch);
  };
  const submitRegistration = async (name: string, aliasList: string[]) => {
    const register = registration === 'model' ? onRegisterModel : onRegisterManufacturer;
    if (!register) return;
    setRegistrationPending(true);
    setRegistrationError(null);
    try {
      await register(name, aliasList);
      setRegistration(null);
    } catch (error) {
      setRegistrationError(error instanceof Error ? error.message : 'הרישום נכשל. המוצר לא נשמר ולא אומת.');
    } finally {
      setRegistrationPending(false);
    }
  };
  const tireReady = shown != null || drafting;
  const technicalMissing = shown ? missingTechnicalFields(shown) : [];
  const performanceMissing = shown ? missingPerformanceFields(shown) : [];
  const brandOptions = [
    { id: 'none', label: 'ללא יצרן', search: 'ללא יצרן' },
    ...brands.map((brand) => ({
      id: brand.id,
      label: brand.name,
      search: [brand.name, ...aliases.filter((alias) => alias.brandId === brand.id).map((alias) => alias.alias)].join(' '),
    })),
  ];
  const modelOptions = [
    { id: 'unresolved', label: shown?.modelName && !shown.tireModelId ? shown.modelName : 'דגם לא מזוהה', search: `${shown?.modelName ?? ''} לא מזוהה unresolved` },
    ...visibleModels.map((model) => ({
      id: model.id,
      label: model.name,
      search: [model.name, ...modelAliases.filter((alias) => alias.modelId === model.id).map((alias) => alias.alias)].join(' '),
    })),
  ];

  return (
    <div className="flex min-h-0 flex-1 flex-col" dir="rtl">
      <div className="grid min-h-0 flex-1 items-start gap-3 overflow-y-auto xl:grid-cols-[minmax(0,1fr)_260px]">
        <section className="min-w-0 space-y-3">
          <details className="rounded-xl border bg-card p-3 xl:hidden">
            <summary className="cursor-pointer text-sm font-semibold">{productName}{size ? ` · ${size}` : ''}</summary>
            <dl className="mt-2 space-y-1 text-sm">
              <div className="flex justify-between"><dt>כמות</dt><dd>{general.quantity}</dd></div>
              <div className="flex justify-between"><dt>עלות</dt><dd>{general.cost ?? '—'} ₪</dd></div>
              <div className="flex justify-between"><dt>מחיר</dt><dd>{general.price} ₪</dd></div>
              <div className="flex justify-between"><dt>מיקום</dt><dd>{general.location || '—'}</dd></div>
              {shown ? <div className="flex justify-between"><dt>שלמות</dt><dd dir="ltr">{technical.filled}/{technical.total} · {performance.filled}/{performance.total}</dd></div> : <p className="text-xs text-muted-foreground">אין מפרט צמיג</p>}
            </dl>
          </details>
          <header className="flex flex-wrap items-start justify-between gap-3">
            <div>
              <h2 className="text-xl font-bold tracking-tight">{productName}</h2>
              <p className="text-sm text-muted-foreground" dir="ltr">{size ?? 'אין מידה שמורה'}</p>
            </div>
            {barcode ? <p className="text-sm text-muted-foreground">קוד מוצר #{barcode}</p> : null}
          </header>
          {tireReady ? (
            <div className="grid grid-cols-3 gap-2">
              <button type="button" className={tabClass(tab === 'general')} onClick={() => onTab('general')}><Info className="h-4 w-4" /> פרטי מוצר</button>
              <button type="button" className={tabClass(tab === 'technical')} onClick={() => onTab('technical')}><Layers className="h-4 w-4" /> מפרט טכני</button>
              <button type="button" className={tabClass(tab === 'performance')} onClick={() => onTab('performance')}><Gauge className="h-4 w-4" /> ביצועי הצמיג</button>
            </div>
          ) : null}
          {catalogError ? <p className="rounded-lg border border-destructive/40 bg-destructive/5 p-2 text-sm text-destructive">{catalogError}</p> : null}

          {tab === 'general' && (
            <div className="space-y-4">
              <div className="grid items-start gap-4 xl:grid-cols-[minmax(0,1fr)_220px]">
                <div className={`${card} order-2`}>
                  <ImageUpload currentImageUrl={general.image} onImageUpload={(image) => onGeneral({ image })} onImageRemove={() => onGeneral({ image: '' })} />
                </div>
                <div className="order-1 space-y-3">
                  <div><Label>שם המוצר *</Label><Input className="h-9" value={general.name} onChange={(event) => onGeneral({ name: event.target.value })} required /></div>
                  <div>
                    <Label>ברקוד</Label>
                    <div className="flex gap-2">
                      <Input className="h-9" value={general.barcode} onChange={(event) => onGeneral({ barcode: event.target.value })} placeholder="הזן ברקוד או סרוק" />
                      {onScan ? <Button type="button" variant="outline" className="h-9 px-3" onClick={onScan}><Scan className="h-4 w-4" /></Button> : null}
                    </div>
                  </div>
                  <div>
                    <Label>קטגוריה</Label>
                    <div className="flex gap-2">
                      <Select value={general.product_category_id || undefined} onValueChange={(value) => onGeneral({ product_category_id: value })}>
                        <SelectTrigger className="h-9"><SelectValue placeholder="בחר קטגוריה" /></SelectTrigger>
                        <SelectContent>{categories.map((category) => <SelectItem key={category.id} value={category.id}>{category.name}</SelectItem>)}</SelectContent>
                      </Select>
                      {onAddCategory ? <Button type="button" variant="outline" className="h-9" onClick={onAddCategory}>+</Button> : null}
                    </div>
                  </div>
                  <SearchableSelect label="יצרן" value={general.brandId || 'none'} placeholder="בחרו יצרן קנוני" options={brandOptions} emptyText="לא נמצא יצרן. טקסט חופשי לא נרשם." listState={brandList} statusText={brandStatusText} actionLabel={canRegisterModel ? '+ הוספת יצרן חדש' : undefined} onAction={() => { setRegistrationError(null); setRegistration('manufacturer'); }} onChange={chooseBrand} />
                  {!tireReady ? <Button type="button" variant="outline" className="h-9" onClick={onStartTire}>התחלת מפרט צמיג למוצר הזה</Button> : null}
                  <div className="grid grid-cols-2 gap-3">
                    <div><Label>כמות *</Label><Input className="h-9 text-center" type="number" min="0" value={general.quantity} onChange={(event) => onGeneral({ quantity: Number(event.target.value) })} /></div>
                    <div><Label>סף מלאי נמוך</Label><Input className="h-9 text-center" type="number" min="0" value={general.low_stock_threshold} onChange={(event) => onGeneral({ low_stock_threshold: Number(event.target.value) })} /></div>
                    <div><Label>עלות (₪)</Label><Input className="h-9 text-center" type="number" min="0" step="0.01" value={general.cost ?? ''} onChange={(event) => onGeneral({ cost: event.target.value === '' ? null : Number(event.target.value) })} /></div>
                    <div><Label>מחיר מכירה (₪)</Label><Input className="h-9 text-center" type="number" min="0" step="0.01" value={general.price} onChange={(event) => onGeneral({ price: Number(event.target.value) })} /></div>
                  </div>
                  <div className="grid grid-cols-2 gap-3">
                    <div><Label>מיקום במחסן</Label><Input className="h-9" value={general.location} onChange={(event) => onGeneral({ location: event.target.value })} /></div>
                    <div><Label>תאריך פג תוקף</Label><Input className="h-9" type="date" value={general.expiration_date} onChange={(event) => onGeneral({ expiration_date: event.target.value })} /></div>
                  </div>
                  {general.quantityChanged ? (
                    <div>
                      <Label>סיבת תיקון מלאי</Label>
                      <Input className="h-9" value={general.correctionReason} onChange={(event) => onGeneral({ correctionReason: event.target.value })} />
                    </div>
                  ) : null}
                </div>
              </div>
              <div className="flex items-center justify-between gap-3 rounded-2xl border bg-muted/40 p-4">
                <div>
                  <Label>בקש הצעת מחיר אוטומטית מהספק</Label>
                  <p className="text-xs text-muted-foreground">כאשר המוצר אוזל מהמלאי, תישלח הודעת WhatsApp לספק באופן אוטומטי.</p>
                </div>
                <Switch checked={general.enable_whatsapp_supplier_notification} onCheckedChange={(checked) => onGeneral({ enable_whatsapp_supplier_notification: checked })} />
              </div>
              {showAging ? <ProductAgingNote /> : null}
            </div>
          )}

          {tab === 'technical' && (
            !shown && !drafting ? (
              <div className={`${card} text-sm`}>
                <p>פתיחת העורך לא יוצרת מפרט צמיג.</p>
                <Button type="button" className="mt-3" onClick={onStartTire}>התחלת מפרט צמיג למוצר הזה</Button>
              </div>
            ) : shown ? (
              <div className="space-y-4">
                <div className="flex flex-wrap items-end justify-between gap-2">
                  <p className="text-sm font-semibold" dir="ltr">{size ?? 'המידה תופיע אחרי שיוזנו הערכים'}</p>
                  {shown.speedRating ? <p className="text-xs text-muted-foreground" dir="ltr">{shown.speedRating} · {SPEED_KMH[shown.speedRating] ?? '—'} km/h</p> : null}
                </div>
                <div className="grid gap-3 md:grid-cols-2">
                  <SearchableSelect label="יצרן" value={general.brandId || 'none'} placeholder="בחרו יצרן" options={brandOptions} emptyText="לא נמצא יצרן. טקסט חופשי לא נרשם." listState={brandList} statusText={brandStatusText} actionLabel={canRegisterModel ? '+ הוספת יצרן חדש' : undefined} onAction={() => { setRegistrationError(null); setRegistration('manufacturer'); }} onChange={chooseBrand} />
                  <div>
                    <SearchableSelect label="דגם הצמיג" value={shown.tireModelId ?? 'unresolved'} placeholder="דגם לא מזוהה" options={modelOptions} emptyText="אין דגם תואם אצל היצרן שנבחר." listState={modelList} statusText={modelStatusText} actionLabel={canRegisterModel ? '+ הוספת דגם חדש' : undefined} actionDisabled={!general.brandId || registrationPending} onAction={() => { setRegistrationError(null); setRegistration('model'); }} onChange={(value) => {
                      if (value === 'unresolved') onSpec({ tireModelId: null });
                      else onSpec({ tireModelId: value, modelName: visibleModels.find((item) => item.id === value)?.name ?? shown.modelName });
                    }} />
                    {!canRegisterModel ? <p className="mt-1 text-xs text-muted-foreground">רישום יצרן או דגם חדש שמור למנהל העסק. שם ישן יכול להישאר לא מזוהה.</p> : null}
                  </div>
                </div>
                <div>
                  <h3 className="mb-2 text-sm font-semibold">מידות הצמיג</h3>
                  <div className="grid gap-3 md:grid-cols-4">
                    <div><Label>רוחב (מ״מ)</Label><Input className="h-9 text-center" dir="ltr" type="number" value={shown.widthMm ?? ''} onChange={(event) => onSpec({ widthMm: event.target.value === '' ? null : Number(event.target.value) })} /></div>
                    <div><Label>חתך</Label><Input className="h-9 text-center" dir="ltr" type="number" value={shown.aspectRatio ?? ''} onChange={(event) => onSpec({ aspectRatio: event.target.value === '' ? null : Number(event.target.value) })} /></div>
                    <div>
                      <Label>מבנה</Label>
                      <Select value={shown.construction ?? 'unknown'} onValueChange={(value) => onSpec({ construction: value === 'unknown' ? null : value as SpecDraft['construction'] })}>
                        <SelectTrigger className="mt-1 h-9"><SelectValue /></SelectTrigger>
                        <SelectContent>
                          <SelectItem value="unknown">לא ידוע</SelectItem>
                          {CONSTRUCTIONS.map((item) => <SelectItem key={item} value={item}>{item}</SelectItem>)}
                        </SelectContent>
                      </Select>
                    </div>
                    <div><Label>קוטר (אינץ׳)</Label><Input className="h-9 text-center" dir="ltr" type="number" step="0.1" value={shown.rimInch ?? ''} onChange={(event) => onSpec({ rimInch: event.target.value === '' ? null : Number(event.target.value) })} /></div>
                  </div>
                  <div className="mt-3 grid gap-3 md:grid-cols-3">
                    <div><Label>קוד עומס</Label><Input className="h-9 text-center" dir="ltr" type="number" value={shown.loadIndex ?? ''} onChange={(event) => onSpec({ loadIndex: event.target.value === '' ? null : Number(event.target.value) })} /></div>
                    <div>
                      <Label>קוד מהירות</Label>
                      <Select value={shown.speedRating ?? 'unknown'} onValueChange={(value) => onSpec({ speedRating: value === 'unknown' ? null : value })}>
                        <SelectTrigger className="mt-1 h-9"><SelectValue /></SelectTrigger>
                        <SelectContent>
                          <SelectItem value="unknown">לא ידוע</SelectItem>
                          {SPEED_RATINGS.map((item) => <SelectItem key={item} value={item}>{item} · {SPEED_KMH[item]} km/h</SelectItem>)}
                        </SelectContent>
                      </Select>
                    </div>
                    <div><Label>קוד עומס משני</Label><Input className="h-9 text-center" dir="ltr" type="number" value={shown.loadIndexSecondary ?? ''} onChange={(event) => onSpec({ loadIndexSecondary: event.target.value === '' ? null : Number(event.target.value) })} /></div>
                  </div>
                </div>
                <div>
                  <h3 className="mb-2 text-sm font-semibold">מאפיינים נוספים</h3>
                  <div className="grid gap-3 md:grid-cols-3">
                    <TriSelect label="XL - עומס מוגבר" value={shown.extraLoad} onChange={(extraLoad) => onSpec({ extraLoad })} />
                    <TriSelect label="Run Flat - נסיעה ללא אוויר" value={shown.runFlat} onChange={(runFlat) => onSpec({ runFlat })} />
                    <TriSelect label="ספוג אקוסטי (הפחתת רעש)" value={shown.acousticFoam} onChange={(acousticFoam) => onSpec({ acousticFoam })} />
                  </div>
                  <details className="mt-3 rounded-xl border bg-muted/30 p-3">
                    <summary className="cursor-pointer text-sm font-medium">מזהים וסימונים ישנים</summary>
                  <div className="mt-3 grid gap-3 md:grid-cols-2">
                    <div>
                      <Label>סימון יצרן רכב (OEM)</Label>
                      <Input className="h-9" value={shown.oemHomologation ?? ''} onChange={(event) => onSpec({ oemHomologation: event.target.value || null })} placeholder="לדוגמה: MO, AO, NO" />
                    </div>
                    <div>
                      <Label>סימון יצרן קיים</Label>
                      <Input className="h-9" value={shown.manufacturerMarking ?? ''} onChange={(event) => onSpec({ manufacturerMarking: event.target.value || null })} />
                      <p className="mt-1 text-xs text-muted-foreground">סימונים שמורים: {shown.extraMarks.join(', ') || 'אין'}</p>
                    </div>
                    <div><Label>SKU פנימי</Label><Input className="h-9" value={shown.internalSku ?? ''} onChange={(event) => onSpec({ internalSku: event.target.value || null })} /></div>
                    <div><Label>SKU יצרן</Label><Input className="h-9" value={shown.manufacturerSku ?? ''} onChange={(event) => onSpec({ manufacturerSku: event.target.value || null })} /></div>
                  </div>
                  </details>
                </div>
                {conflicts.map((conflict) => <p key={conflict.code} className="rounded-lg bg-amber-50 p-2 text-sm text-amber-900">{conflict.message}</p>)}
                <label className="flex items-center justify-between gap-3 rounded-xl bg-primary/10 p-4 text-sm">
                  <span>בדקתי את המפרט מול הצמיג בפועל</span>
                  <input type="checkbox" className="h-5 w-5 accent-primary" checked={checkedTechnical} onChange={(event) => onCheckedTechnical(event.target.checked)} />
                </label>
                <div className="flex flex-wrap items-center gap-2">
                  <Button type="button" variant="outline" disabled={!canVerify || !checkedTechnical || loading || blocking || !technicalCanBePartial(shown)} onClick={() => onConfirmTechnical('partial')}>אימות חלקי</Button>
                  <Button type="button" disabled={!canVerify || !checkedTechnical || loading || blocking || technical.unresolved} onClick={() => onConfirmTechnical('verified')}>אימות מלא</Button>
                  {!canVerify ? <p className="rounded-lg bg-muted px-3 py-2 text-xs text-muted-foreground">אין הרשאת אימות. אפשר לערוך את המפרט לפי הרשאת המוצר, בלי לאשר אותו.</p> : null}
                </div>
              </div>
            ) : null
          )}

          {tab === 'performance' && (
            !shown ? (
              <div className={`${card} text-sm`}>דירוג ביצועים זמין רק אחרי שמפרט הצמיג נשמר במכוון.</div>
            ) : (
              <div className="space-y-4">
                <div className="grid items-start gap-4 xl:grid-cols-[minmax(0,1fr)_220px]">
                  <aside className={`${card} order-2 text-center`}>
                    <p className="text-[11px] font-semibold text-muted-foreground">המחשה בלבד — לא מדבקת יצרן ולא אישור רגולטורי</p>
                    <p className="mt-1 text-xs" dir="ltr">{brandName || '—'} {size ?? ''}</p>
                    <div className="mt-2 grid grid-cols-2 gap-2">
                      <ScaleColumn title="דלק" icon={<Fuel className="h-3.5 w-3.5" />} selected={shown.euApplicability === 'applicable' ? shown.fuel : null} />
                      <ScaleColumn title="רטוב" icon={<CloudRain className="h-3.5 w-3.5" />} selected={shown.euApplicability === 'applicable' ? shown.wetGrip : null} />
                    </div>
                    <div className="mt-2 flex items-center justify-center gap-2 text-sm">
                      <Volume2 className="h-4 w-4" />
                      <bdi dir="ltr">{shown.euApplicability === 'applicable' && shown.noiseDb != null ? `${shown.noiseDb} dB` : '—'}</bdi>
                      <bdi dir="ltr">{shown.euApplicability === 'applicable' && shown.noiseClass ? shown.noiseClass : ''}</bdi>
                    </div>
                  </aside>
                  <div className="order-1 space-y-4">
                    <section className={card}>
                      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
                        <h3 className="font-semibold">EU Label — דירוג אירופאי</h3>
                        <ApplicabilityControl value={shown.euApplicability} onChange={(euApplicability) => onSpec({ euApplicability, euEvidence: euApplicability === 'applicable' ? shown.euEvidence : null })} />
                      </div>
                      <div className="grid gap-4 md:grid-cols-2">
                        <ClassRow label="אחיזה בכביש רטוב" values={EU_CLASSES} value={shown.wetGrip} disabled={shown.euApplicability !== 'applicable'} onChange={(wetGrip) => onSpec({ wetGrip })} />
                        <ClassRow label="יעילות צריכת דלק" values={EU_CLASSES} value={shown.fuel} disabled={shown.euApplicability !== 'applicable'} onChange={(fuel) => onSpec({ fuel })} />
                        <ClassRow label="דירוג רעש חיצוני" values={NOISE_CLASSES} value={shown.noiseClass} disabled={shown.euApplicability !== 'applicable'} onChange={(noiseClass) => onSpec({ noiseClass })} />
                        <div>
                          <Label>רעש חיצוני (dB)</Label>
                          <Input className="mt-1 h-9 text-center" type="number" disabled={shown.euApplicability !== 'applicable'} value={shown.noiseDb ?? ''} onChange={(event) => onSpec({ noiseDb: event.target.value === '' ? null : Number(event.target.value) })} />
                        </div>
                      </div>
                      {shown.euApplicability === 'applicable' ? (
                        <label className="mt-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={shown.euEvidence === 'label'} onChange={(event) => onSpec({ euEvidence: event.target.checked ? 'label' : null })} /> הנתונים נקראו ממדבקת ה-EU</label>
                      ) : null}
                    </section>
                    <section className={card}>
                      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
                        <h3 className="font-semibold">UTQG — דירוג אמריקאי</h3>
                        <ApplicabilityControl value={shown.utqgApplicability} onChange={(utqgApplicability) => onSpec({ utqgApplicability, utqgEvidence: utqgApplicability === 'applicable' ? shown.utqgEvidence : null })} />
                      </div>
                      <div className="grid gap-4 md:grid-cols-3">
                        <ClassRow label="Traction — אחיזה" values={UTQG_TRACTION} value={shown.utqgTraction} disabled={shown.utqgApplicability !== 'applicable'} onChange={(utqgTraction) => onSpec({ utqgTraction })} />
                        <ClassRow label="Temperature — עמידות בחום" values={UTQG_TEMPERATURE} value={shown.utqgTemperature} disabled={shown.utqgApplicability !== 'applicable'} onChange={(utqgTemperature) => onSpec({ utqgTemperature })} />
                        <div>
                          <Label>Treadwear — שחיקה</Label>
                          <Input className="mt-1 h-9 text-center" type="number" disabled={shown.utqgApplicability !== 'applicable'} value={shown.utqgTreadwear ?? ''} onChange={(event) => onSpec({ utqgTreadwear: event.target.value === '' ? null : Number(event.target.value) })} />
                        </div>
                      </div>
                      {shown.utqgApplicability === 'applicable' ? (
                        <label className="mt-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={shown.utqgEvidence === 'sidewall'} onChange={(event) => onSpec({ utqgEvidence: event.target.checked ? 'sidewall' : null })} /> הנתונים נקראו מהדופן</label>
                      ) : null}
                    </section>
                  </div>
                </div>
                <label className="flex items-center justify-between gap-3 rounded-xl bg-primary/10 p-4 text-sm">
                  <span>אימתתי את הנתונים המוזנים מול הצמיג או המדבקה</span>
                  <input type="checkbox" className="h-5 w-5 accent-primary" checked={checkedPerformance} onChange={(event) => onCheckedPerformance(event.target.checked)} />
                </label>
                <div className="flex flex-wrap gap-2">
                  <Button type="button" variant="outline" disabled={!checkedPerformance || loading || performance.filled === 0 || performanceCanBeVerified(shown)} onClick={() => onConfirmPerformance('partial')}>אימות חלקי</Button>
                  <Button type="button" disabled={!checkedPerformance || loading || !performanceCanBeVerified(shown)} onClick={() => onConfirmPerformance('verified')}>אימות מלא</Button>
                </div>
              </div>
            )
          )}
        </section>

        <aside className="hidden space-y-3 xl:block">
          <section className={`${card} text-center`}>
            {general.image ? <img src={general.image} alt="" className="mx-auto h-36 w-36 object-contain" /> : <div className="mx-auto flex h-36 w-36 items-center justify-center rounded-xl bg-muted text-xs text-muted-foreground">אין תמונה</div>}
            <h2 className="mt-3 text-base font-bold">{productName}</h2>
            <p className="text-sm text-muted-foreground">{size ?? 'אין מידה שמורה'}</p>
            {barcode ? <p className="text-xs text-muted-foreground">מוצר #{barcode}</p> : null}
          </section>
          <section className={card}>
            <h3 className="mb-3 text-sm font-semibold">פרטי מלאי</h3>
            <dl className="space-y-2 text-sm">
              <div className="flex justify-between gap-3"><dt className="text-muted-foreground">כמות במלאי</dt><dd className="font-semibold">{general.quantity}</dd></div>
              <div className="flex justify-between gap-3"><dt className="text-muted-foreground">סף מלאי נמוך</dt><dd>{general.low_stock_threshold}</dd></div>
              <div className="flex justify-between gap-3"><dt className="text-muted-foreground">עלות</dt><dd>{general.cost ?? '—'} ₪</dd></div>
              <div className="flex justify-between gap-3"><dt className="text-muted-foreground">מחיר מכירה</dt><dd>{general.price} ₪</dd></div>
              <div className="flex justify-between gap-3"><dt className="text-muted-foreground">מיקום במחסן</dt><dd>{general.location || '—'}</dd></div>
            </dl>
          </section>
          <section className={card}>
            <h3 className="mb-2 text-sm font-semibold">שלמות מפרט המוצר</h3>
            {shown ? (
              <>
                <p className="text-sm font-semibold text-emerald-700">מפרט התאמה טכני {technical.filled}/{technical.total}</p>
                <Bar filled={technical.filled} total={technical.total} tone="green" />
                <p className="mt-3 text-sm font-semibold text-amber-700">דירוגי ביצועים {performance.filled}/{performance.total}</p>
                <Bar filled={performance.filled} total={performance.total} tone="amber" />
                <p className="mt-2 text-[11px] text-muted-foreground">
                  {performanceMissing.length ? `חסר: ${performanceMissing.join(', ')}` : technicalMissing.length ? `חסר: ${technicalMissing.join(', ')}` : 'הנתונים מלאים. מצב האימות מוצג בנפרד.'}
                </p>
              </>
            ) : <p className="text-sm text-muted-foreground">למוצר הזה אין מפרט צמיג. הוא לא נספר כצמיג חסר.</p>}
          </section>
          {shown ? (
            <section className={`${card} space-y-3`}>
              <div className="flex items-center gap-2 text-sm font-semibold"><ShieldCheck className="h-4 w-4 text-emerald-600" /> נתוני אימות</div>
              <StatusLine label="מפרט טכני" state={shown.verificationState} at={shown.verifiedAt} name={actorName} />
              <StatusLine label="דירוגי ביצועים" state={shown.performanceState} at={shown.performanceVerifiedAt} name={performanceActorName} />
            </section>
          ) : null}
        </aside>
      </div>
      <footer className="mt-3 flex shrink-0 flex-col gap-2 border-t bg-background py-3 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex flex-wrap gap-2">
          <BillingLockedButton type="button" disabled={loading} onClick={onSaveNext}>{loading ? 'שומר...' : 'שמור ועבור לבא'}</BillingLockedButton>
          <BillingLockedButton type="button" variant="outline" disabled={loading} onClick={onSave}>{loading ? 'שומר...' : 'שמור שינויים'}</BillingLockedButton>
          <Button type="button" variant="outline" onClick={onCancel}>ביטול</Button>
        </div>
        <div className="flex items-center gap-1 text-sm text-muted-foreground">
          {onNext ? <Button type="button" size="icon" variant="outline" onClick={onNext} aria-label="המוצר הבא"><ChevronLeft className="h-4 w-4" /></Button> : <span className="w-9" />}
          <span>{positionLabel}</span>
          {onPrevious ? <Button type="button" size="icon" variant="outline" onClick={onPrevious} aria-label="המוצר הקודם"><ChevronRight className="h-4 w-4" /></Button> : <span className="w-9" />}
        </div>
      </footer>
      <CatalogRegistrationDialog
        open={registration != null}
        kind={registration === 'model' ? 'model' : 'manufacturer'}
        manufacturerName={brandName}
        pending={registrationPending}
        error={registrationError}
        onOpenChange={(next) => { if (!next) { setRegistration(null); setRegistrationError(null); } }}
        onSubmit={(name, aliasList) => { void submitRegistration(name, aliasList); }}
      />
    </div>
  );
};
