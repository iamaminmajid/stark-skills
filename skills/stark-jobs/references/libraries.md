# Queue libraries: defaults and traps

Check the installed version and its docs before relying on any of this. BullMQ 6.9 and pg-boss 12.43 behavior was tested. The rest comes from general knowledge of those tools, so verify it.

## BullMQ

| Trap | Do this |
|---|---|
| `attempts` defaults to 1, so nothing is retried | Set `attempts` and `backoff` in `defaultJobOptions` |
| Finished jobs are kept forever | Set `removeOnComplete` and `removeOnFail` with an age and count |
| A reused `jobId` is ignored while the old job is still stored, **even if it failed or finished** | Use the `deduplication` option for dedupe, and IDs that are unique per piece of work |
| A `jobId` can't contain `:` or be only digits | Use a form like `order-123` |
| A blocked event loop loses the lock and the job runs again, **even with `attempts: 1`** | Move CPU-heavy work to a sandboxed processor or worker thread |
| Simple deduplication drops updates that arrive while the job is running | Use `keepLastIfActive: true` |
| Redis may evict queue data | Set `maxmemory-policy noeviction` and turn on persistence |
| Adding a job isn't part of the database transaction | Use an outbox |
| Schedulers live in Redis, not in code | On deploy, remove the ones no longer defined. Set `tz` explicitly |

Attach an `error` handler to every queue and worker. Call `worker.close()` on SIGTERM. It waits for running jobs, so keep them shorter than the grace period. Throw `UnrecoverableError` to skip remaining retries. For producers inside web requests, set `enableOfflineQueue: false`, or a request can hang while Redis is down.

## pg-boss

| Trap | Do this |
|---|---|
| A batch is all or nothing. If one job throws, **every job in it fails**, including ones that never started, until all are out of retries | Use `batchSize: 1`, or `perJobResults: true` |
| Jobs within a batch may not arrive in the order they were sent | Don't rely on order. Use a FIFO policy if you need it |
| `singletonKey` alone does nothing on a standard queue | Create the queue with a policy such as `short`, `singleton` or `stately`, after checking what each allows |
| Retries: 2 by default, with no delay or backoff | Set `retryLimit`, `retryDelay`, `retryBackoff` and `retryDelayMax` |
| A job expires after 15 minutes, while the handler keeps running | Set `expireInSeconds` to fit, honor `job.signal`, add `heartbeatSeconds` for long jobs |
| No dead letter queue by default | Set `deadLetter` |
| Schedules use UTC, and runs missed during downtime are skipped | Set `tz`, and `missed: 'once'` where a late run is better than none |

Pass your transaction with the `db` option on `send`, so the job commits or rolls back with your data.

## Others

- **SQS:** the visibility timeout must be longer than the job, or be extended while it runs (12 hours at most). Return partial batch failures, or one bad message replays the whole batch. FIFO deduplication lasts only 5 minutes. A dead letter queue keeps the original send time, so give it longer retention than the source. For Lambda, set visibility well above the function timeout.
- **Celery:** by default a task is acknowledged before it runs, so a crash loses it. `acks_late` fixes that but requires idempotency. With Redis, a task or a long `countdown` that exceeds `visibility_timeout` is delivered again, repeatedly. Never run more than one `beat`.
- **Sidekiq:** the open source version can lose jobs that are in progress during a hard crash. Enqueue after commit. Arguments must be simple JSON types, and symbols become strings.
- **Platform cron (Vercel, GitHub Actions, Kubernetes):** may start late, twice or not at all. On Kubernetes, set `concurrencyPolicy` and `startingDeadlineSeconds`. Protect HTTP cron endpoints with a secret.
- **Workflow engines (Temporal, Inngest, Trigger.dev and similar):** worth it for multi-step processes that last days. Steps still run at least once, and changing the code of a running workflow needs versioning.

For any other queue, find out: Is a job acknowledged before or after it runs? How long until a crashed worker's job returns? What does deduplication compare against, and for how long? What happens when a batch partly fails? What are the default retries? When are finished jobs deleted?
