# S4 Manager Mode frontend contracts

This package is unapplied. Do not copy it into `supabase/migrations`. Do not run it on production during S4 review.

## Files

| File | Purpose |
| --- | --- |
| `01-contracts.UNAPPLIED.sql` | Allowlisted operational inventory rows and manager-only financial readers. Apply after S3 foundation. |
| `02-activate-exposure.UNAPPLIED.sql` | Restrict `audit_logs` reads and drop cost-bearing Realtime publications. Apply with S3 activation. |

## Coordinated release sequence

1. Confirm a current physical backup. PITR remains unverified.
2. Run S3 `01-preflight.READONLY.sql`.
3. Apply S3 `02-foundation.UNAPPLIED.sql`.
4. Apply S4 `01-contracts.UNAPPLIED.sql`.
5. Run isolated SQL and security acceptance tests on a non-production copy.
6. Deploy the S4 frontend.
7. Apply S3 `03-activate.UNAPPLIED.sql`.
8. Apply S4 `02-activate-exposure.UNAPPLIED.sql`.
9. Deploy Edge Functions: `manager-pin-manage`, `public-api`, `api-keys-manage`, `historical-inventory-report`.
10. Run S3 `04-verify.READONLY.sql` and the S5 acceptance suite.

Do not activate production until the isolated tests pass.
