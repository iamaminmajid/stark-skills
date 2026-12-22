# Schedules, dates and time zones

## Separate "it is due" from "do the work"

The scheduler should only record that a run is due and enqueue it. The queue then handles retries, timeouts and crashes.

```sql
CREATE TABLE schedule_runs (
  schedule      text        NOT NULL,
  scheduled_for timestamptz NOT NULL,
  PRIMARY KEY (schedule, scheduled_for)
);
```

In one transaction, insert the row with `ON CONFLICT DO NOTHING`, and enqueue only if a row was inserted. Any number of schedulers can then run at once, and each slot fires once. The time in the key is the **planned** time, not the current time.

Put the planned time in the payload. A daily report delayed past midnight must still report on the day it was meant for.

## Choose what happens to missed runs

After downtime, decide per schedule and write it down:

- **Skip:** fine for cache refreshes.
- **Run once:** most syncs and cleanups. One run covers the gap.
- **Run each missed slot:** daily reports or billing, where every period counts. Limit how many start at once.

Default to running once. Many schedulers silently skip.

## Overlap

If a run can outlast its interval, choose: skip the new one, queue one, or allow both. Enforce it with the queue's concurrency setting or a lease, not an in-memory flag, which fails with two servers.

Postgres advisory locks have two traps. The same connection can take the same lock twice, so pooled code may not exclude itself. And session locks don't work through a transaction-mode pooler. Use `pg_try_advisory_xact_lock` for short work, and a lease row for long work.

## Daylight saving

In most of Europe and North America, one night a year has no 02:30 and another has it twice.

- Libraries differ: a 02:30 job may be skipped, moved to 03:30, or run twice. Test the installed one on both dates.
- Schedule in UTC unless people care about the local time. For "9:00 for the customer", store the time zone name (`Europe/Berlin`), never an offset, and compute the next run each time.
- Keep important local jobs away from midnight to 03:00.
- A local day can have 23 or 25 hours. Compute day boundaries in the time zone. Don't add 24 hours.
- Time zone rules change, sometimes at short notice. Keep zone data updated, and recompute future runs rather than storing UTC times years ahead.

## Calendar traps

- **The 31st** skips shorter months. For "monthly", decide on the last day and compute it.
- **Adding months one at a time drifts:** 31 January becomes 28 February, then 28 March. Always count from the original date.
- **29 February** birthdays and renewals need a rule for other years.
- **Cron with both day fields set means OR.** `0 9 13 * 5` runs on every 13th **and** every Friday, not only on Friday the 13th.
- `*/N` restarts every hour or month. `*/45 * * * *` runs at :00 and :45, so the gaps are 45 and 15 minutes.
- **Everything at midnight** creates a spike for you and your providers. Spread runs with a stable offset per tenant.

## Long delays

- `setTimeout` can't hold more than about 24.8 days. In Node, a longer delay **fires almost immediately**. It also dies with the process, so use stored delays.
- When a delayed job runs, check that it still applies. The trial may have been extended or the account deleted.
- Changing a schedule doesn't change jobs that were already delayed under the old one.
