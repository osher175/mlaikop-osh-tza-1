# Task 1A — preparation only

- [x] Inspect repository schema, migration ordering, membership helpers, legacy writes and import dependencies.
- [x] Prepare additive SQL proposal outside the managed migration directory.
- [x] Prepare read-only preflight and verification SQL; do not execute either.
- [x] Document impact, authorization, compatibility, rollback and remaining blockers.
- [x] Statically review prepared deliverables; no tests, database execution or publishing.
- [ ] Apply migration — blocked pending explicit approval, refreshed preflight and compatibility/security validation.

# Security remediation — local bounded implementation

- [x] Implement explicit owner/current-approved membership helpers and restrictive membership/category gates in one existing local SQL candidate.
- [x] Consolidate independent ACL hardening and unexecuted preflight/verification expectations in the existing package.
- [x] Preserve verified active import call paths; no app/financial/reservation changes.
- [ ] Complete inventory/reversal actor and onboarding replacement — blocked on exact current source and proven caller/frozen-path compatibility.
- [ ] Close analytics/context/service-reader stale-link consumers — blocked on current contracts, protected authority evidence and freeze approval where applicable.
- [ ] Validate/apply — blocked on separately approved isolated checks, recovery and production execution; NOT READY, NOT APPLIED.

- [ ] V2 Employees screen — reference design received (Mlaiko_V2_Employee_Performance_Dashboard.png); later phase, not Phase 0
- [x] V2 Phase 0 — shared design + app shell behind flag (awaiting review)

# HI.1 — Historical Inventory Preservation

- [x] Manually applied in production on 2026-12-09. Source file `docs/v2/historical-inventory-preservation.UNAPPLIED.sql` stays outside `supabase/migrations`. The filename is historical. Do not run it again.
- [x] Structurally verified. Record, including the 05B fingerprint failure and the later CRLF-normalized PASS: `docs/v2/HI1-production-closeout.md`.
- [x] Rollback file retained and not executed. Do not run `docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql`.
- [ ] Production business transactions were not functionally rehearsed. Functional evidence is the isolated fixture only.

# HI.2 — Historical Inventory Reconstruction

- [x] Local book-reconstruction engine hi2.4 and isolated tests. Not deployed. Planning notes: `docs/v2/hi2-historical-inventory-handoff.md`.
- [x] Read-only production assessment prepared and run by the owner. Valuation was not computed there.
- [x] The owner's unchanged evidence export was reconstructed locally. The measured partial book subtotal is ILS 80,760 ex VAT across 503 supported quantities, with 11 quantities unresolved. This is not a physical count and not a complete valuation.
- [x] HI.3 report screen and Excel use the hi2.4 `ReconstructionReport`. The three report functions were installed and structurally verified in production on 2026-12-09: preflight 52/52, verification 22/22. Functional production acceptance is not claimed. The remaining gate is a Lovable Preview report for 2025-12-31 and the Excel export of that same report.
