# Reports revenue integrity production closeout

Status: manually applied and accepted in production on 10 December 2026.

The installed SQL stays in `docs/v2`. It is not copied into `supabase/migrations`. The Supabase migration runner does not apply `docs/v2`, so this install is recorded here and is not replayed by a later deploy.

## Do not replay

- Do not run `docs/v2/reports-revenue-integrity.UNAPPLIED.sql` again.
- Do not run `docs/v2/reports-revenue-integrity-rollback.UNAPPLIED.sql`.
- Do not copy either file into `supabase/migrations`.
- The forward file aborts when the installed fingerprints are no longer the pre-install baseline. That guard is not a reason to run it again.

The production execution copy was `C:\Users\oshri\Desktop\Mlaiko-Reports-Hotfix\03-migration.UNAPPLIED.sql`. Its bytes match the repository file.

| File | SHA-256 |
| --- | --- |
| 01-reconcile.READONLY.sql | `AA9DB6BAFE72FA963234194778D34B34B94FC7AB4010315C114391918A957429` |
| 01b-observe.READONLY.sql | `14A4E3F9165408B60C3FC37C071D7C8755CA7CC0A319ABC22CA8645C44B186E7` |
| 02-preflight.READONLY.sql | `2D17CC7E8914501F4EE87094C3B37FEAE7A522FD2572F50C5013AD949914118D` |
| 03-migration.UNAPPLIED.sql | `186A2D261C63DE51F1BC5205068B2D4E5AFEE209073EA550229C0979357D6DC9` |
| 04-verify.READONLY.sql | `58417466610D1C162A21DF5D119040CD479E5ABD2AE3CAE11EE3B42D8E558A63` |
| 05-rollback.UNAPPLIED.sql | `6C88E65B0672E23E1EBE8E2EB57CE55F18D1E223E9445E4EE94B6650842EEB34` |

Rollback was not executed.

## Production execution

Preflight returned PASS. The migration returned SUCCESS. Verify returned PASS. Both function owners remained `postgres`. The authorization fingerprint of `can_access_business_analytics` stayed `5ba1130c8313cc676d9c2dd061d4e851`.

Normalized replacement fingerprints:

| Function | MD5 |
| --- | --- |
| `reports_aggregate` before, LF-normalized | `563bbcc31a57cc74902e8c46c69afbc2` |
| `reports_aggregate` before, raw CRLF body | `92544d9decb5e3c097e4f0ed46ae939f` |
| `get_top_sales_by_dimension` before | `71a45104f7ce4599b418f00cad042749` |
| `reports_aggregate` after | `7d964a213ef5773d21a31e8540ba8dcb` |
| `get_top_sales_by_dimension` after | `64e743dc997f1f4b1ad73719a239e77d` |

## Acceptance

The independent reconciliation totals were identical before and after installation:

| Amount | ILS |
| --- | ---: |
| Legacy revenue | 1,864,793.12 |
| Quick Sale revenue | 135,537.47 |
| Expected combined revenue | 2,000,330.59 |
| Potential double-counted revenue | 0 |

The authenticated Reports screen displayed 2,000,331 ILS, the expected amount rounded to the nearest shekel.

The SQL Editor observation stayed `NOT_VERIFIED` because that session does not pass `can_access_business_analytics`. An exact authorized RPC reconciliation was not performed.
