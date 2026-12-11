import { useMemo, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { TireProductEditor, type EditorTab, type GeneralDraft } from '@/components/inventory/catalog/TireProductEditor';
import { emptySpec, type SpecDraft } from '@/lib/catalog/tireCatalog';
import generalMockup from './mockups/general.jpg';
import technicalMockup from './mockups/technical.jpg';
import performanceMockup from './mockups/performance.jpg';

const general: GeneralDraft = {
  name: 'Continental PremiumContact 7',
  barcode: '2953021',
  product_category_id: 'passenger',
  quantity: 1,
  low_stock_threshold: 5,
  cost: 1270,
  price: 1800,
  location: 'A-3-12',
  expiration_date: '',
  image: '',
  enable_whatsapp_supplier_notification: false,
  brandId: 'continental',
  correctionReason: '',
  quantityChanged: false,
};

const completeSpec = (): SpecDraft => ({
  ...emptySpec(),
  tireModelId: 'pc7',
  modelName: 'PremiumContact 7',
  widthMm: 295,
  aspectRatio: 30,
  rimInch: 21,
  construction: 'R',
  loadIndex: 102,
  speedRating: 'Y',
  extraLoad: 'yes',
  runFlat: 'no',
  acousticFoam: 'no',
  oemHomologation: null,
  extraMarks: ['xl'],
  verificationState: 'partial',
  verifiedBy: 'fixture-user',
  verifiedAt: '2026-01-12T14:37:00.000Z',
  wetGrip: 'A',
  fuel: 'B',
  noiseDb: 71,
  noiseClass: 'B',
  euApplicability: 'applicable',
  euEvidence: 'label',
  utqgTraction: 'A',
  utqgTemperature: 'A',
  utqgTreadwear: 320,
  utqgApplicability: 'applicable',
  utqgEvidence: 'sidewall',
  performanceState: 'partial',
  performanceVerifiedBy: 'fixture-user',
  performanceVerifiedAt: '2026-01-12T14:40:00.000Z',
  updatedAt: '2026-01-12T14:40:00.000Z',
});

const incompleteSpec = (): SpecDraft => ({
  ...emptySpec(),
  modelName: 'שם דגם ישן ללא רישום',
  widthMm: 205,
  extraLoad: 'unknown',
  runFlat: 'unknown',
  acousticFoam: 'unknown',
});

const screens = ['general', 'technical', 'performance', 'list', 'incomplete', 'nontire', 'start', 'denied'] as const;

const FixtureList = () => {
  const [filter, setFilter] = useState('missing_technical');
  const rows = filter === 'none'
    ? [
        ['Continental PremiumContact 7', '295/30R21', 'אימות חלקי', 'אימות חלקי'],
        ['שמן מנוע 5W30', 'ללא מפרט צמיג', '—', '—'],
      ]
    : [['Continental PremiumContact 7', '295/30R21 — חסר קוד עומס', 'לא אומת', 'לא ידוע']];
  return (
    <div className="rounded-xl border bg-background p-4" dir="rtl">
      <h1 className="mb-3 text-lg font-semibold">מלאי — השלמת מפרט צמיג</h1>
      <label className="mb-4 flex items-center gap-2 text-sm">
        השלמת מפרט צמיג
        <select className="h-10 rounded-md border bg-background px-2" value={filter} onChange={(event) => setFilter(event.target.value)}>
          <option value="none">כל המוצרים</option>
          <option value="missing_technical">מפרט טכני חסר</option>
          <option value="technical_unverified">מפרט טכני לא מאומת</option>
          <option value="technical_partial">מפרט טכני מאומת חלקית</option>
          <option value="missing_performance">דירוג ביצועים חסר</option>
          <option value="performance_unresolved">רלוונטיות ביצועים לא ידועה</option>
          <option value="performance_unverified">ביצועים לא מאומתים</option>
          <option value="performance_partial">ביצועים מאומתים חלקית</option>
        </select>
      </label>
      <table className="w-full text-sm">
        <thead>
          <tr className="border-b text-right text-muted-foreground">
            <th className="py-2">מוצר</th>
            <th>מפרט</th>
            <th>אימות טכני</th>
            <th>ביצועים</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((row) => (
            <tr key={row[0]} className="border-b">
              {row.map((cell) => <td key={cell} className="py-3">{cell}</td>)}
            </tr>
          ))}
        </tbody>
      </table>
      <p className="mt-3 text-xs text-muted-foreground">שמן מנוע 5W30 אינו מופיע במסנן מפרט חסר כי אין לו שורת מפרט. זהו נתון בדיקה מבודד, לא רשימת המלאי המחוברת.</p>
    </div>
  );
};

const S42b3Review = () => {
  const [params] = useSearchParams();
  const screen = screens.includes(params.get('screen') as typeof screens[number]) ? params.get('screen') as typeof screens[number] : 'general';
  const compare = params.get('compare') === '1';
  const full = params.get('full') === '1';
  const registration = params.get('dialog') === 'model' ? 'model' : params.get('dialog') === 'manufacturer' ? 'manufacturer' : null;
  const [tab, setTab] = useState<EditorTab>(screen === 'technical' || screen === 'denied' || screen === 'incomplete' || screen === 'start' ? 'technical' : screen === 'performance' ? 'performance' : 'general');
  const spec = useMemo(() => {
    if (screen === 'nontire' || screen === 'start') return null;
    if (screen === 'incomplete') return incompleteSpec();
    return completeSpec();
  }, [screen]);
  const mockup = screen === 'technical' || screen === 'denied' ? technicalMockup : screen === 'performance' ? performanceMockup : generalMockup;

  return (
    <main className="min-h-screen bg-muted/40 p-4" dir="rtl">
      <p className="mb-3 text-xs text-muted-foreground">S4.2B.3 isolated fixture review. No database writes.</p>
      {screen === 'list' ? <FixtureList /> : (
        <div className={compare ? 'grid items-start gap-4 xl:grid-cols-2' : ''}>
          <div className={full ? 'rounded-xl border bg-background p-4 shadow-lg' : 'flex h-[calc(100dvh-3.5rem)] min-h-0 flex-col overflow-hidden rounded-xl border bg-background p-4 shadow-lg'}>
            <h2 className="mb-2 shrink-0 text-lg font-semibold">עריכת מוצר</h2>
          <TireProductEditor
            productName={screen === 'nontire' || screen === 'start' ? 'שמן מנוע 5W30' : general.name}
            barcode={screen === 'nontire' || screen === 'start' ? '7290001234567' : general.barcode}
            tab={tab}
            onTab={setTab}
            general={screen === 'nontire' || screen === 'start' ? { ...general, name: 'שמן מנוע 5W30', barcode: '7290001234567', product_category_id: 'oil', brandId: '' } : general}
            onGeneral={() => undefined}
            categories={screen === 'nontire' || screen === 'start' ? [{ id: 'oil', name: 'שמנים' }] : [{ id: 'passenger', name: 'צמיגים פרטיים' }]}
            brands={[{ id: 'continental', name: 'Continental' }]}
            aliases={[{ brandId: 'continental', alias: 'קונטיננטל' }]}
            brandQuery=""
            onBrandQuery={() => undefined}
            models={[{ id: 'pc7', brandId: 'continental', name: 'PremiumContact 7' }]}
            modelQuery=""
            onModelQuery={() => undefined}
            spec={spec}
            drafting={screen !== 'nontire' && screen !== 'start'}
            onStartTire={() => undefined}
            onSpec={() => undefined}
            actorName={screen === 'incomplete' ? null : 'משתמש בדיקה'}
            performanceActorName={screen === 'incomplete' ? null : 'משתמש בדיקה'}
            canVerify={screen !== 'denied'}
            canRegisterModel={registration != null}
            manufacturerStatus="ready"
            modelStatus="ready"
            initialRegistration={registration}
            onRegisterManufacturer={async () => undefined}
            onRegisterModel={async () => undefined}
            checkedTechnical={screen !== 'denied'}
            checkedPerformance={screen !== 'denied'}
            onCheckedTechnical={() => undefined}
            onCheckedPerformance={() => undefined}
            onConfirmTechnical={() => undefined}
            onConfirmPerformance={() => undefined}
            loading={false}
            catalogError={null}
            positionLabel="מוצר 12 מתוך 359"
            onCancel={() => undefined}
            onSave={() => undefined}
            onSaveNext={() => undefined}
            showAging
          />
          </div>
          {compare ? <img src={mockup} alt="approved mockup" className="max-h-[92vh] w-full rounded-xl border object-contain" /> : null}
        </div>
      )}
    </main>
  );
};

export default S42b3Review;
