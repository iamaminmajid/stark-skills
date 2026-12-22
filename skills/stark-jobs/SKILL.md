---
name: stark-jobs
description: Design, build, review or debug background work - queues, workers, cron and scheduled tasks, imports, exports, syncs, email sending, retries and batch processing - so it survives crashes, duplicates, deploys and time zone changes. Use this whenever the user moves work out of a request, adds a cron or worker, uses BullMQ, pg-boss, Celery, Sidekiq, SQS or a jobs table, or says a job ran twice, got stuck, never ran, overlaps, is slow or sent duplicate emails, even if they only say "run this every night".
license: MIT
metadata:
  collection: stark-skills
  author: amin (github.com/iamaminmajid, aminmajid.com)
  version: "0.1.0"
---

# Stark Jobs

A failed request has a user in front of it who notices. A failed job has nobody. The goal is work that is correct when it runs twice, stops halfway, runs late or runs beside itself, and that makes noise when it doesn't run at all.

## Scope

Covers work outside the request: queues, workers, schedules, and the code that enqueues. Not covered: API design (including idempotency keys on requests), event streaming architecture such as Kafka topic design, and provisioning brokers. Follow the project's existing approach for those.

## Workflow

1. **Read the code first.** Find the queue library and its version, worker setup, schedules, shutdown handling, deploy method, and how existing jobs handle failure.
2. **Answer the design questions** below for each job. Ask the user only what the code can't tell you, at most five questions in one message, each with its default.
3. **Pick the simplest thing that works.** Already on Postgres with moderate volume: a Postgres queue, because the job can commit with the data. Don't add Redis or a broker for one nightly job. Prefer an established library over a hand-written queue.
4. **Implement** using the rules below. Read the library's section in `references/libraries.md`, since defaults are often unsafe. For a jobs table, start from `references/postgres-queue.md`. For anything scheduled, read `references/scheduling.md`.
5. **Go through** `references/edge-cases.md` and handle what applies.
6. **Test the failures**, not only the happy path.
7. **Summarize:** what happens when each job runs twice, crashes, is late or never runs, plus anything left open.

## Design questions

| Question | Default |
|---|---|
| What is the worst result if it runs twice? If it never runs? | None, this needs an answer |
| How late can it be before someone is harmed? | Alert at twice the normal delay |
| How long does it take, typically and at worst? | Hard limit at several times the typical time |
| May two run at once, for the same record or at all? | Not for the same record |
| When it finally fails, who finds out and what do they do? | Dead-letter it and alert the team |

## Rules

### Every job can run twice
- Queues deliver at least once. "Exactly once" covers the queue's own bookkeeping, not your side effects.
- Make the effect idempotent: a unique key, an upsert, or a state check inside the same transaction as the write. Checking first and acting afterwards is a race.
- For external calls, send an idempotency key derived from the job's purpose (`invoice-42-reminder-1`), not from the attempt or the job ID. Keys expire at the provider, so a replay weeks later needs your own record.
- **A timeout means unknown, not failed.** The email may have been sent. Where the provider can't deduplicate, record the intent first and check with the provider before trying again. If that isn't possible, let the user choose between maybe twice and maybe never.

### Enqueue with the data
- A job sent before commit can run before its row exists, or for a row that was rolled back. A job sent after commit can be lost in a crash. Enqueue in the same transaction, or use an outbox.
- Put IDs in the payload and read current state when the job runs. Include a value only when the job must use it as it was, such as an agreed price or the date being reported on.
- Validate the payload when the job starts. Add a version if its shape may change.
- No secrets or unnecessary personal data in payloads. They are stored in plain text, logged and shown in dashboards.

### Claims expire, so guard the finish
- A crashed worker's job must come back: use a lease with a heartbeat, not a permanent `running` flag.
- A slow worker can lose its lease and keep going. Completing the job, and the write that matters, must check that this worker **still** holds it.
- A heartbeat proves the process is alive, not that the job is progressing. Always add a hard time limit too.
- Rejecting a promise on timeout doesn't stop the work. Pass an abort signal and check it between steps.

### Retries
- Retry only what may succeed later. Send invalid input and permanent errors straight to the dead-letter state.
- Use exponential backoff with jitter, a maximum delay and a maximum number of attempts.
- Count the attempt when the job is **claimed**. If it is counted in the error handler, a job that kills its process is retried forever.
- Retry in one layer. Three tries in the HTTP client inside five job attempts is fifteen calls.
- Dead-lettered jobs need an alert, an owner and a safe way to replay.

### Long and large work
- Split big work into small jobs, or save a checkpoint after each batch and resume from it.
- Page by a stable unique key, never by offset over data that changes while the job runs.
- Don't hold a database transaction open for the length of the job.
- Limit concurrency by the tightest resource: provider rate limit, database connections or memory. The limit is per process, so multiply by the number of processes.
- One customer's 100,000 jobs shouldn't block everyone. Limit per tenant, or separate queues by urgency.

### Deploys and shutdown
- On SIGTERM: stop claiming, finish or hand back current work, then exit within the platform's grace period. Handing back a job shouldn't use up an attempt.
- Check that the worker process receives the signal. `npm run` and shell wrappers may not pass it on.
- Old and new code run together, and old jobs wait in the queue. New workers must accept old payloads. Ship the consumer before the producer.
- Don't delete a job type until its queue, delayed jobs, schedules and dead letters are empty.

### Know when it didn't run
- Alert on the **age of the oldest ready job**, not only on queue length or error rate.
- For each schedule, alert when there has been no success within the expected window, from something outside the worker system.
- Record counts and compare them with what was expected. "Succeeded, 0 rows" is often a failure.
- Log job ID, type, attempt, tenant, duration, wait time and the trace ID of whatever enqueued it.

## Tests

Use the real queue and database. Mocks hide all of this.

- **Twice:** run the same job twice, one after the other and at the same time. One effect.
- **Crash:** kill the process after the side effect and before completion, then let it retry.
- **Zombie:** let the lease expire mid-job, let a second worker finish, then let the first one continue. Its writes must be rejected.
- **Poison:** a job that kills its process ends up dead-lettered.
- **Rollback:** if the enqueuing transaction rolls back, no job exists.
- **Update during run:** a change made while the job runs is still processed.
- **Shutdown:** SIGTERM mid-job loses nothing and burns no attempt.
- **Clock:** run schedules across both daylight saving changes with a fixed clock.

## Review and debug mode

When reviewing, list every job, schedule and enqueue call. For each, state what happens if it runs twice, crashes halfway, overlaps or never runs. Report gaps by severity with a concrete story: "the worker dies after charging the card and before saving, so the retry charges again".

When debugging, find out which case it is before changing code:

| Symptom | Look at |
|---|---|
| Ran twice | Lease shorter than the job, blocked event loop, two schedulers, retry after an unknown result, no dedupe |
| Never ran | Enqueued before commit or lost after it, deduplicated against an old job, wrong queue name, time zone, schedule never registered |
| Stuck in running | No lease, a hang without a time limit, a failure handler that itself fails |
| Update missing | Deduplicated while the job was already running, or read before commit |
| Gets slower over time | Finished jobs never deleted, long transactions blocking cleanup, no index on ready jobs |
| Fails only on some data | Invalid characters, large numbers, dates, payload size |

## Reference files

| File | Read when |
|---|---|
| `references/libraries.md` | Using BullMQ, pg-boss, Celery, Sidekiq, SQS or another queue |
| `references/postgres-queue.md` | Building or reviewing a jobs table |
| `references/scheduling.md` | Anything runs on a schedule or on a date |
| `references/edge-cases.md` | After the main design, and in every review |
