# A Postgres jobs table

Prefer a maintained library (see `libraries.md`). Use this when the project already has a jobs table, can't add a dependency, or needs a small queue it fully controls. Examples are TypeScript with `pg` and need Node 20+.

## Contents
1. Schema
2. Enqueue
3. Claim, heartbeat, finish
4. Worker
5. Why each part is there
6. Keeping it healthy

## 1. Schema

```sql
CREATE TABLE jobs (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  type         text        NOT NULL,
  payload      jsonb       NOT NULL DEFAULT '{}',
  status       text        NOT NULL DEFAULT 'queued'
               CHECK (status IN ('queued', 'running', 'done', 'dead')),
  dedupe_key   text,
  run_at       timestamptz NOT NULL DEFAULT now(),
  attempts     int         NOT NULL DEFAULT 0,
  max_attempts int         NOT NULL DEFAULT 5,
  lease_token  uuid,
  lease_until  timestamptz,
  last_error   text,
  created_at   timestamptz NOT NULL DEFAULT now(),
  finished_at  timestamptz
);
CREATE INDEX jobs_ready   ON jobs (run_at, id)   WHERE status = 'queued';
CREATE INDEX jobs_running ON jobs (lease_until)  WHERE status = 'running';
CREATE UNIQUE INDEX jobs_dedupe ON jobs (type, dedupe_key) WHERE status = 'queued';
```

## 2. Enqueue

Pass the caller's transaction so the job commits with the data.

```ts
type Db = Pick<pg.ClientBase, "query">;

async function enqueue(
  tx: Db, type: string, payload: object,
  opts: { dedupeKey?: string; delaySec?: number } = {},
): Promise<void> {
  await tx.query(
    `INSERT INTO jobs (type, payload, dedupe_key, run_at)
     VALUES ($1, $2, $3, now() + make_interval(secs => $4))
     ON CONFLICT (type, dedupe_key) WHERE status = 'queued'
     DO UPDATE SET payload = excluded.payload, run_at = least(jobs.run_at, excluded.run_at)`,
    [type, JSON.stringify(payload), opts.dedupeKey ?? null, opts.delaySec ?? 0],
  );
}
```

**Use `DO UPDATE`, not `DO NOTHING`.** With `DO NOTHING` this loses an update:

1. A job for document 1 is queued. A request changes document 1 and enqueues again. Nothing is inserted, because one is already queued.
2. Before the request commits, a worker takes the queued job, reads the **old** document and finishes.
3. The request commits. No job is left, and the new version is never processed.

`DO UPDATE` locks the queued row until the request commits, so workers skip it until the new data is visible.

## 3. Claim, heartbeat, finish

```ts
type Job = {
  id: string; type: string; payload: any;
  attempts: number; max_attempts: number; lease_token: string;
};

async function claim(db: Db, leaseSec: number): Promise<Job | null> {
  // Give back jobs whose worker disappeared
  await db.query(
    `UPDATE jobs SET
       status = CASE WHEN attempts >= max_attempts THEN 'dead' ELSE 'queued' END,
       finished_at = CASE WHEN attempts >= max_attempts THEN now() END,
       last_error = 'lease expired', lease_token = NULL, lease_until = NULL
     WHERE id IN (SELECT id FROM jobs WHERE status = 'running' AND lease_until < now()
                  FOR UPDATE SKIP LOCKED)`);
  const res = await db.query(
    `WITH next AS MATERIALIZED (
       SELECT id FROM jobs WHERE status = 'queued' AND run_at <= now()
       ORDER BY run_at, id LIMIT 1 FOR UPDATE SKIP LOCKED
     )
     UPDATE jobs SET status = 'running', attempts = attempts + 1, dedupe_key = NULL,
       lease_token = gen_random_uuid(), lease_until = now() + make_interval(secs => $1)
     FROM next WHERE jobs.id = next.id
     RETURNING jobs.*`, [leaseSec]);
  return res.rows[0] ?? null;
}

// Each returns false when this worker no longer holds the job
async function heartbeat(db: Db, job: Job, leaseSec: number): Promise<boolean> {
  const r = await db.query(
    `UPDATE jobs SET lease_until = clock_timestamp() + make_interval(secs => $3)
     WHERE id = $1 AND lease_token = $2`, [job.id, job.lease_token, leaseSec]);
  return r.rowCount === 1;
}

// Call inside the transaction that writes the result. If it returns false, roll back.
async function complete(tx: Db, job: Job): Promise<boolean> {
  const r = await tx.query(
    `UPDATE jobs SET status = 'done', finished_at = now(), lease_token = NULL, lease_until = NULL
     WHERE id = $1 AND lease_token = $2`, [job.id, job.lease_token]);
  return r.rowCount === 1;
}

class PermanentError extends Error {}

function errorText(err: unknown): string {
  let text: string;
  try { text = err instanceof Error ? `${err.name}: ${err.message}` : String(err); }
  catch { text = "unprintable error"; }
  return text.replaceAll("\u0000", "").slice(0, 2000).toWellFormed();
}

async function fail(db: Db, job: Job, err: unknown): Promise<boolean> {
  const dead = err instanceof PermanentError || job.attempts >= job.max_attempts;
  const delaySec = Math.random() * Math.min(3600, 10 * 2 ** Math.min(job.attempts, 20));
  const r = await db.query(
    `UPDATE jobs SET status = $3, last_error = $4, lease_token = NULL, lease_until = NULL,
       run_at = now() + make_interval(secs => $5),
       finished_at = CASE WHEN $3 = 'dead' THEN now() END
     WHERE id = $1 AND lease_token = $2`,
    [job.id, job.lease_token, dead ? "dead" : "queued", errorText(err), delaySec]);
  return r.rowCount === 1;
}

// Shutdown, or a job type this version doesn't know: hand it back without using an attempt
async function release(db: Db, job: Job, delaySec = 0): Promise<boolean> {
  const r = await db.query(
    `UPDATE jobs SET status = 'queued', attempts = attempts - 1, lease_token = NULL,
       lease_until = NULL, run_at = now() + make_interval(secs => $3)
     WHERE id = $1 AND lease_token = $2`, [job.id, job.lease_token, delaySec]);
  return r.rowCount === 1;
}
```

## 4. Worker

```ts
type Handler = (job: Job, signal: AbortSignal) => Promise<void>; // calls complete() itself

async function runOne(
  pool: pg.Pool, handlers: Map<string, Handler>, shutdown: AbortSignal,
  { leaseSec = 30, maxMs = 600_000 } = {},
): Promise<boolean> {
  if (shutdown.aborted) return false;
  const job = await claim(pool, leaseSec);
  if (!job) return false;
  const handler = handlers.get(job.type);
  if (!handler) { await release(pool, job, 60); return true; }

  const lost = new AbortController();
  const signal = AbortSignal.any([lost.signal, shutdown, AbortSignal.timeout(maxMs)]);
  const started = performance.now();
  const beat = setInterval(() => {
    // Past the limit, stop renewing so that a hung job is taken away from this worker
    if (performance.now() - started > maxMs) return;
    heartbeat(pool, job, leaseSec).then((ok) => { if (!ok) lost.abort(); }, () => {});
  }, (leaseSec * 1000) / 3);
  try {
    await handler(job, signal);
    // No effect if the handler completed the job, because the token is gone
    await fail(pool, job, new Error("Handler returned without completing the job"));
  } catch (err) {
    if (shutdown.aborted) await release(pool, job);
    else await fail(pool, job, err);
  } finally {
    clearInterval(beat);
  }
  return true;
}
```

A handler does slow work outside the transaction, then writes the result and completes together:

```ts
async function withTx<T>(pool: pg.Pool, fn: (tx: pg.PoolClient) => Promise<T>): Promise<T> {
  const tx = await pool.connect();
  try {
    await tx.query("BEGIN");
    const out = await fn(tx);
    await tx.query("COMMIT");
    return out;
  } catch (err) {
    await tx.query("ROLLBACK").catch(() => {});
    throw err;
  } finally {
    tx.release();
  }
}

// Inside a handler:
//   const result = await slowWork(job.payload, signal);
//   await withTx(pool, async (tx) => {
//     await saveResult(tx, result);
//     if (!(await complete(tx, job))) throw new Error("Lost the job");
//   });
```

The loop calls `runOne` until it returns false, then waits about a second with some jitter. A handler that ignores its signal can't be stopped from inside Node. If it hangs past the limit, let the process exit and be restarted.

## 5. Why each part is there

- **`attempts + 1` in the claim:** a job that crashes the process still reaches its limit.
- **`lease_token`, not just the job ID:** the same job can be claimed again, even by the same worker. Only the token tells the claims apart.
- **`dedupe_key = NULL` on claim:** a change that arrives while the job runs queues a new one. It also prevents a unique violation when the first job goes back to the queue. The two can overlap, so the handler must tolerate that or take a lock per record.
- **`MATERIALIZED`:** without it, Postgres may run the subquery more than once and claim more rows than the `LIMIT`.
- **Database time only:** worker clocks drift. In a transaction, `now()` stays at the time it started, so use `clock_timestamp()` if the transaction may be long.
- **Capped exponent:** an uncapped `2 ^ attempts` eventually overflows. The failure update then throws, and the job stays in `running`.
- **`errorText`:** Postgres rejects a NUL character in text. An error message that quotes a binary file would make the failure handler fail. JavaScript can also throw values with no `message`.
- **Unknown job type is released:** during a deploy, old workers see jobs that only new ones understand. Alert on job age, or a misspelled type will circulate forever.

## 6. Keeping it healthy

- Delete finished jobs in small batches on a schedule. Keep dead ones longer. Store history elsewhere.
- One long transaction anywhere in the database, including a report or a forgotten `idle in transaction` session, stops vacuum from removing dead rows, and claims slow down. Set `idle_in_transaction_session_timeout` and watch the oldest transaction.
- `LISTEN/NOTIFY` only makes pickup faster. Notifications are lost while disconnected, and identical ones in a transaction are merged. Always poll as well. It also doesn't work through a transaction-mode pooler.
- Keep worker connections separate from the web app's pool, or a burst of jobs takes the site down.
- Page through data by a committed marker, not `id > last_seen`. IDs are assigned before commit, so a slow transaction can add a lower ID after you have passed it.
