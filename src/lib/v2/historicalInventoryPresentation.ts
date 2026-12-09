// Display fields taken from an already built report. This file does not reconstruct.

import type { ReconstructionReport } from './historicalInventoryReconstruction.ts';

export function historicalReportSummary(report: ReconstructionReport) {
  const positiveWithoutCost = report.rows.filter((row) => row.valuationOutcome === 'quantity_known_cost_unresolved' && row.quantityOutcome === 'supported_positive');
  return {
    historicalProducts: report.summary.distinctHistoricalProductIdentities,
    supportedQuantities: report.summary.supportedQuantities,
    positiveProducts: report.summary.quantityClassification.supported_positive,
    positiveUnits: report.summary.supportedPositiveUnits,
    zeroProducts: report.summary.quantityClassification.supported_zero,
    negativeProducts: report.summary.quantityClassification.supported_negative,
    unresolvedQuantities: report.summary.quantityClassification.unknown,
    conflictingQuantities: report.summary.quantityClassification.conflicting,
    supportedCosts: report.summary.supportedCosts,
    valuedProducts: report.summary.valuationClassification.supported_nonzero + report.summary.valuationClassification.supported_zero,
    nonzeroValuedProducts: report.summary.valuationClassification.supported_nonzero,
    zeroValuedProducts: report.summary.valuationClassification.supported_zero,
    positiveProductsWithoutCost: positiveWithoutCost.length,
    positiveUnitsWithoutCost: report.summary.knownPositiveQuantityWithoutSupportedCost,
    unresolvedIdentities: report.summary.unresolvedIdentities,
    knownSubtotalExVat: report.summary.knownSubtotalExVat,
    quantityCoverage: report.summary.quantityCoverage,
    valuationCoverage: report.summary.valuationCoverage,
    valuation: report.summary.valuation,
    partial: report.summary.valuation !== 'complete',
    limitations: report.limitations,
  };
}
