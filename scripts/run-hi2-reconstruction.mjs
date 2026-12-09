// Local HI.2 runner. It reads an export file and does not connect to a database.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { reconstructHistoricalInventory } from '../src/lib/v2/historicalInventoryReconstruction.ts';
import { loadSnapshotExport, parseSnapshotExportText } from '../src/lib/v2/historicalInventorySnapshot.ts';

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = readArgs(process.argv.slice(2));
const snapshotPath = requiredArg(args, 'snapshot');
const outDir = path.resolve(requiredArg(args, 'out'));
if (outDir.toLowerCase().startsWith(repoRoot.toLowerCase())) {
  throw new Error('refusing to write the reconstruction inside the repository');
}

const expect = {
  businessId: requiredArg(args, 'expect-business'),
  businessName: args.get('expect-name'),
  businessDate: args.get('business-date') ?? '2025-12-31',
};
const parsed = parseSnapshotExportText(readFileSync(snapshotPath, 'utf8'));
const loaded = loadSnapshotExport(parsed, expect);
const report = reconstructHistoricalInventory({
  userId: 'owner-export',
  businessId: loaded.meta.business.id,
  owner: true,
  approvedMember: false,
  revokedMember: false,
  analyticsAccess: true,
}, {
  businessId: loaded.meta.business.id,
  businessDate: expect.businessDate,
  reconstructedAt: loaded.meta.snapshotTimestamp,
}, loaded.snapshot);

mkdirSync(outDir, { recursive: true });
const reportPath = path.join(outDir, 'hi2-reconstruction-report.json');
const summaryPath = path.join(outDir, 'hi2-reconstruction-summary.txt');
writeFileSync(reportPath, `${JSON.stringify(report, null, 2)}\n`, 'utf8');
writeFileSync(summaryPath, summaryText(report, loaded.meta), 'utf8');
process.stdout.write(`valuation ${report.summary.valuation}\nreport ${reportPath}\nsummary ${summaryPath}\n`);

function summaryText(report, meta) {
  const summary = report.summary;
  return [
    `HI.2 book reconstruction ${report.version}`,
    `Business ${meta.business.id}`,
    `Business date ${report.businessDate}`,
    `Exclusive cutoff ${report.exclusiveCutoffUtc}`,
    `Snapshot ${meta.snapshotTimestamp}`,
    `Distinct historical products ${summary.distinctHistoricalProductIdentities}`,
    `Supported quantities ${summary.supportedQuantities}`,
    `Supported positive quantities ${summary.quantityClassification.supported_positive}`,
    `Supported zero quantities ${summary.quantityClassification.supported_zero}`,
    `Supported negative quantities ${summary.quantityClassification.supported_negative}`,
    `Estimated quantities ${summary.quantityClassification.estimated}`,
    `Conflicting quantities ${summary.quantityClassification.conflicting}`,
    `Unknown quantities ${summary.quantityClassification.unknown}`,
    `Supported positive units ${summary.supportedPositiveUnits}`,
    `Movement reconstruction ${summary.reconstructionMethods.movement_reconstruction}`,
    `Audit anchor ${summary.reconstructionMethods.audit_anchor}`,
    `Direct edit ${summary.reconstructionMethods.direct_edit}`,
    `Unresolved method ${summary.reconstructionMethods.unresolved}`,
    `Supported costs ${summary.supportedCosts}`,
    `Unknown costs ${summary.unknownCosts}`,
    `Supported nonzero value ${summary.valuationClassification.supported_nonzero}`,
    `Supported zero value ${summary.valuationClassification.supported_zero}`,
    `Supported quantity with unresolved cost ${summary.valuationClassification.quantity_known_cost_unresolved}`,
    `Supported cost with unresolved quantity ${summary.valuationClassification.cost_known_quantity_unresolved}`,
    `Both unresolved ${summary.valuationClassification.both_unresolved}`,
    `Estimated value ${summary.valuationClassification.estimated}`,
    `Known subtotal ex VAT ${summary.knownSubtotalExVat}`,
    `Estimated subtotal ex VAT ${summary.estimatedSubtotalExVat ?? 'none'}`,
    `Positive quantity products without supported cost ${summary.valuationClassification.quantity_known_cost_unresolved}`,
    `Positive units without supported cost ${summary.knownPositiveQuantityWithoutSupportedCost}`,
    `Unvalued products ${summary.unvaluedProducts}`,
    `Unresolved identities ${summary.unresolvedIdentities}`,
    `Quantity coverage ${summary.quantityCoverage.numerator}/${summary.quantityCoverage.denominator}`,
    `Valuation coverage ${summary.valuationCoverage.numerator}/${summary.valuationCoverage.denominator}`,
    `Valuation ${summary.valuation}`,
    `Limitations ${report.limitations.join(' | ')}`,
    'This is a book reconstruction, not a physical inventory count.',
    'A partial known subtotal is not the complete historical inventory value.',
    '',
  ].join('\n');
}

function readArgs(argv) {
  const result = new Map();
  for (let index = 0; index < argv.length; index += 1) {
    const token = argv[index];
    if (!token.startsWith('--')) continue;
    const key = token.slice(2);
    const next = argv[index + 1];
    if (next === undefined || next.startsWith('--')) result.set(key, 'true');
    else {
      result.set(key, next);
      index += 1;
    }
  }
  return result;
}

function requiredArg(args, name) {
  const value = args.get(name);
  if (!value || value === 'true') throw new Error(`missing --${name}`);
  return value;
}
