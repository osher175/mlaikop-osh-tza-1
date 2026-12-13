# P0 PT409 — production closeout

The database hotfix is installed. Do not run `02-hotfix.UNAPPLIED.sql` again.

## Installation

Production preflight passed. `02-hotfix.UNAPPLIED.sql` was installed. Production verification passed.

No backend was terminated. Supabase was not restarted.

## Measured recovery

During the measured interval after installation:

- API-context activity fell from about 1,235 operations per second to zero.
- Database transaction-id age stopped increasing.
- CPU and network throughput dropped sharply.
- The active PostgREST backend inspection for the affected RPCs returned zero rows.

A low or empty `pg_stat_statements.calls` value was not the acceptance signal. The backend list, the API-context rate, and the transaction-id age were.

## Frontend

The editor treats SQLSTATE `PT409`, including a PostgREST error object that is not an `Error`, as a final business conflict. A leftover `40001` is still treated the same way. The unsaved draft stays on screen, Save and Next does not advance, and an earlier successful write in that save is named in the conflict report. Another save of that product is not sent until the editor reopens it and a fresh read supplies the concurrency tokens. A failed read does not release the hold and does not copy the list row into those tokens. Timeouts still use the existing uncertain hold.

This closeout does not publish the frontend.

## FIFO package

`docs/v2/fifo-inventory-lots.UNAPPLIED.sql` is still unapplied. `allocate_fifo_exit` raises SQLSTATE `40001` for `lot changed during allocation`. That package needs a reserved-SQLSTATE review before any future installation. On PostgREST builds before 16.0, a business error raised as `40001` is retried without a limit. Do not install that file as part of this closeout.
