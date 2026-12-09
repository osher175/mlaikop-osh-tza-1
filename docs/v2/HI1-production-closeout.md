# HI.1 production closeout

Status: manually applied and structurally verified in production on 9 December 2026.

HI.1 Historical Inventory Preservation is closed. HI.2 Historical Inventory Reconstruction now has a local engine and a measured book result, recorded in `docs/v2/hi2-historical-inventory-handoff.md`. HI.3 has a report screen and Excel export. Its three report functions were manually installed and structurally verified in production on 9 December 2026. Functional production acceptance is not claimed. The remaining gate is an authorized Lovable Preview that generates the historical inventory report for 2025-12-31 and exports that same report to Excel before Publish.

## Do not replay

The forward file remains at `docs/v2/historical-inventory-preservation.UNAPPLIED.sql`. The `.UNAPPLIED.sql` name is historical. The bytes are frozen so the fingerprint guard and the isolated harnesses keep reading the same file.

- Do not run that file again in production.
- Do not copy it into `supabase/migrations`. The Supabase migration runner does not apply `docs/v2`, and adding a copy would make a later deploy attempt a second install.
- Do not run `docs/v2/historical-inventory-preservation-rollback.UNAPPLIED.sql`. It is not the next step.
- A second execution of the forward file compares the live function bodies with the 13 pre-HI.1 fingerprints and aborts before it changes objects. That guard stays as written. It is the reason a replay fails closed, and it is not a reason to run the file again.

The same forward bytes were executed from `C:\Users\oshri\Desktop\Mlaiko-HI1-Review\04-migration.UNAPPLIED.sql`. SHA-256 of that execution copy and of the repository file:

`690327C10272DA6AF57ACAAE85ACAE9A93D13966832F5A52888035EAFCAD283F`

Rollback SHA-256, unchanged and not executed in production:

`AC78BF1C8904F2A58F3083CCD5217D58DEC84AA2B61DD5ECE0F71825911ED625`

## Production execution

The owner ran `04-migration.UNAPPLIED.sql` manually in the Supabase SQL Editor on 9 December 2026. The editor reported success and returned no rows. Production PostgreSQL is 17.4.

The migration role was `postgres`, matching the privilege rehearsal: all 13 replaced functions were owned by `postgres`, and every captured ACL grantor was `postgres`.

## Structural verification

Preflight `03B-preflight-consolidated.READONLY.sql` returned PASS, 37/37, before the migration. SHA-256 `6E7174CB23CFF429AB8F0DB1E87346F938D52EF3EB737E545C4CE3A2488F62A9`.

Post-migration `05B-verify-consolidated.READONLY.sql` (SHA-256 `CF5F1989516AB7FEFC01C12E5137B13F6853DF4C3C3BAD1316364FD9648A20AE`) returned one failure. Every other check passed, including permissions and the restriction that `anon` and `authenticated` cannot read the capture tables. All 13 captured original function fingerprints passed.

The single failure was the installed fingerprint of `public.reverse_inventory_action(uuid,boolean)`:

| Comparison | MD5 |
| --- | --- |
| Production `md5(pg_get_functiondef)` | `42b0a5417983e63e997c25f86f68f839` |
| Expected by 05B, measured from this migration body on PostgreSQL 15 | `258ed07594d048298941c2b4b6ec31e7` |
| Production definition after CRLF was normalized to LF | `258ed07594d048298941c2b4b6ec31e7` |

The owner ran a separate read-only query that replaced CRLF with LF and then computed MD5. That normalized digest matched the expected PostgreSQL 15 digest. The result of that query is PASS. The installed function was not replaced or edited. The original 05B result remains the raw failure above; the normalized query is the resolution.

## Baseline reconciliation

Counts are the production totals reported before and after the migration.

| Metric | Before | After |
| --- | ---: | ---: |
| Products | 877 | 877 |
| Positive quantity products | 359 | 359 |
| Zero quantity products | 518 | 518 |
| Negative quantity products | 0 | 0 |
| Inventory actions | 5210 | 5210 |
| Product audit rows | 5131 | 5131 |
| Missing cost products | 303 | 303 |
| Zero cost products | 31 | 31 |
| Baseline cost observations | 0 | 877 |
| Observed cost changes | 0 | 0 |
| Archived products | 0 | 0 |
| Spanned movements | 0 | 0 |

The 877 baseline rows are the cost stored on each product at the migration, including a missing cost and a real zero. They are not acquisition costs and they are not evidence of any cost before that timestamp.

## What was proven where

Production verification was structural: fingerprints, owners, grantors, grant options, permissions, capture tables, trigger metadata, body markers, and the baseline counts above.

Production business transactions were not functionally rehearsed. Sales, receipts, adjustments, archives, reactivations, and reversals were not executed against production as a test. Those behaviors were proven in an isolated PostgreSQL fixture. That fixture used generated fixture fingerprints so the migration body could be applied. It did not rehearse the production function text.

## Rollback limitations

At the verification above, archived products, observed cost changes, and spanned movements were all zero. Baseline-only `product_cost_events` rows do not block the rollback file. The file would still remove HI.1 if someone ran it in that state. It stays unapproved.

The rollback file refuses, and leaves HI.1 in place, when any of these exist:

- a product with `archived_at` set
- an audit row whose `action_type` is `product_archived` or `product_reactivated`
- a `product_cost_events` row whose `evidence_kind` is distinct from `migration_baseline`
- an `inventory_actions` row with `quantity_before` set

The first archive, reactivation, non-baseline cost change, or new movement that stores a quantity span closes that window. After that, recovery is a database backup restore. Restoring a backup taken before this migration discards every sale, receipt, and edit made after that backup. Restoring a backup taken after this migration brings HI.1 and the later activity back. A rollback that fails its evidence check does not remove HI.1.

## Out of scope

HI.1 does not reconstruct the 31 December 2025 count. That work is HI.2. The weighted-average addition inside `execute_inventory_transaction`, and the existing import capitalization, were not changed by this closeout.
