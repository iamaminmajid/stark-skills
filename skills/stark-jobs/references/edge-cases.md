# Edge cases

Go through this after the main design and in every review. Handle what applies and tell the user what was left out. It can't be complete, so for each job also ask: what if this takes 100 times longer, runs a week late, or runs against last month's data?

Items marked **[tested]** were reproduced while writing this skill.

## Races that need unlucky timing
- **An update is lost to deduplication [tested].** A producer sees a queued job and adds nothing, but a worker takes that job before the producer commits. The new data is never processed. See `postgres-queue.md`, section 2.
- **An update arrives while the job runs.** If deduplication counts running jobs, the change is dropped. Compare only with queued jobs, or rerun at the end.
- **Nobody finishes the group [tested].** Two last children complete at the same moment. Each counts the remaining ones, sees the other as unfinished, and neither starts the final step. Decrement a counter on the parent row with `UPDATE ... RETURNING`, or lock the parent first. A retried child must not decrement twice.
- **A row is skipped forever [tested].** A sync uses `id > last_id` or `updated_at > last_run`, and a slow transaction commits an older value later. Re-read an overlapping window and deduplicate, or use change data capture.
- **The zombie worker.** A pause (garbage collection, a suspended VM, a network split) outlasts the lease. The worker wakes and writes old results. Check the lease token in the same transaction as the write. For external systems that accept one, send a version they can reject.
- **Old overwrites new.** Two jobs for one record finish out of order, or an old dead letter is replayed after newer ones. Compare a version before writing.
- **Cancelled too late.** The user cancels after the claim. Check again just before the irreversible step, and tell the user if it was too late.

## Failures while handling failure
- **The error can't be saved [tested].** Postgres rejects NUL characters in text and jsonb, and cutting a string through an emoji makes invalid jsonb. The failure update throws and the job is stuck. Clean and shorten error text.
- **The backoff overflows [tested].** After enough attempts, `2 ^ attempts` is out of range or `Infinity`. Cap the exponent.
- **The thrown value isn't an Error.** `throw null` breaks `err.message` inside the catch block.
- **The job kills the process.** Running out of memory never reaches the catch block. Count attempts at claim time.
- **Everything fails at once.** During a provider outage, thousands of jobs use up their retries and are dead-lettered in minutes. Pause the queue or use a circuit breaker instead of spending attempts.
- **Dead letters expire** before anyone looks, or the replay itself fails and they are gone.
- **Alerts use the same queue** that is broken.

## Duplicates that get past the usual protection
- **The provider's idempotency key has expired,** commonly after about a day. Replays after that need your own record.
- **A batch partly succeeded.** 60 of 100 emails went out, then it failed. Track each item, not the batch.
- **A person clicks "retry"** while the automatic retry is running. Send both through the same claim.
- **Two environments share a queue.** Staging workers take production jobs, or both versions of a blue-green deploy run the schedule. Prefix queue names by environment.

## Restores and copies
- **Production data copied to staging** includes queued jobs and real addresses. Staging workers then email real customers. Clear the queue and block outgoing calls before starting workers.
- **Restoring a backup** brings back jobs that already ran. Start with workers off and compare with the provider before resuming.
- **Restoring only the database** leaves Redis jobs that point at rows which no longer exist, or at new rows that reuse the same IDs.

## Deadlocks without an error
- **The pool is empty [tested].** Each job holds a connection in a transaction and asks for a second one. With as many jobs as connections, all wait forever. Use one connection per job, or a pool larger than concurrency times connections per job.
- **Parents wait for children** in the same queue. When parents fill every slot, no child can start. Don't wait inside a job. Let the last child start the next step.
- **A priority queue starves the rest.** A constant flow of urgent jobs means normal ones never run. Reserve capacity, or raise priority with age.

## Payloads
- **Large integers change [tested].** `9007199254740993` becomes `...992` after `JSON.parse`. Send IDs as strings. `BigInt` throws when serialized.
- **Types change [tested].** `Date` becomes a string, `NaN` becomes `null`, `undefined` disappears, `Map` becomes `{}`. Validate and convert on arrival.
- **Too large.** Brokers have size limits, and big payloads slow everything down. Store the file and send its ID. Don't delete the file before the last retry.
- **The record is gone** when the job runs. Usually that is success, not something to retry. But "not found" right after enqueuing may mean the data hasn't committed, or a read replica is behind.
- **Access has changed.** The person who started the export may have been removed since. Check again before delivering.

## Runaway work
- **A job that enqueues itself** or triggers the event that created it loops forever. Carry a depth counter and stop at a limit.
- **Fan-out multiplies.** One retried parent enqueues all its children again. Give children stable keys.
- **A bug fix replays everything.** Reprocessing a million jobs sends a million emails. Add a dry run and a rate limit, and suppress notifications in backfills.
- **A cleanup job with an empty filter** deletes everything. Require the filter, cap the number of rows, and stop if the count looks wrong.

## Time
- **Worker clocks disagree.** Use the database's or broker's time for leases and due times.
- **The wall clock jumps.** Measure durations with a monotonic clock.
- **`now()` is frozen [tested]** for the whole Postgres transaction. A lease set late in a long one may already have expired.
- **The host sleeps.** Serverless platforms may freeze a process once the response is sent, so work left running after it may never finish.

## Quiet failures
- **"Success" with nothing done.** An API returned an empty page with status 200, and the sync then deleted "missing" records. Check that counts are plausible before deleting.
- **A forgotten `await`.** The job is marked done while the work continues, and its error goes nowhere.
- **The worker runs but isn't subscribed** to the new queue name.
- **The schedule was turned off** during an incident and never turned back on.
- **Rate limits count as failures.** A 429 should wait for `Retry-After` without using an attempt.
