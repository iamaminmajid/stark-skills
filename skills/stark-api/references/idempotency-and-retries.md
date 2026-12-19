# Idempotency and safe retries

Networks fail after the server has done the work but before the client sees the response. The client cannot tell "never happened" from "happened, reply lost", so it retries. Without idempotency, that retry creates a second order, charge, or email.

## Which operations need it

- GET, PUT (full replace), DELETE are naturally idempotent if implemented correctly. Check that they really are (e.g. DELETE of an already-deleted resource should return 204 or 404 consistently, not 500).
- POST and PATCH that create or increment usually are not. Those need an idempotency key.
- Webhook handlers always need deduplication: providers (Stripe, GitHub, etc.) deliver at-least-once.

## Idempotency key pattern

Client sends `Idempotency-Key: <uuid>` on the request. Server stores the key with the outcome.

Table (adapt to the project's DB):

```sql
CREATE TABLE idempotency_keys (
  key            TEXT        NOT NULL,
  scope          TEXT        NOT NULL,   -- user/account id, so keys can't collide across tenants
  request_hash   TEXT        NOT NULL,   -- hash of method + path + body
  status         TEXT        NOT NULL,   -- 'in_progress' | 'completed'
  response_code  INT,
  response_body  JSONB,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (scope, key)
);
```

Flow:

1. `INSERT ... (status='in_progress') ON CONFLICT DO NOTHING`. The primary key makes this atomic; no read-then-insert race.
2. If the insert succeeded: do the work, then store the response and set `status='completed'`. Ideally in the same transaction as the business write, so they commit or roll back together.
3. If the key already exists:
   - `request_hash` differs: return **422** (key reused with a different payload). This catches client bugs.
   - `status='completed'`: return the stored response unchanged (same status code and body).
   - `status='in_progress'`: return **409** with `Retry-After`, since the original is still running.
4. If the work fails with a non-retryable error, store that error response too (so retries get the same answer). If it fails with a transient error, delete the key so the client can retry cleanly.
5. Expire keys after a window (24h is typical) via a scheduled cleanup.

Stale `in_progress` rows from crashed workers: treat rows older than a timeout (e.g. 5 min) as abandoned and allow them to be reclaimed with a conditional update (`UPDATE ... WHERE status='in_progress' AND created_at < now() - interval '5 min'`).

## Natural idempotency (no key needed)

Often a business identifier already makes the operation idempotent. Prefer this when available:
- Unique constraint on `(user_id, external_order_ref)` and `INSERT ... ON CONFLICT DO NOTHING RETURNING`.
- Webhooks: unique constraint on the provider's event ID in a `processed_events` table, inserted in the same transaction as the effect.
- Upserts keyed by client-generated IDs (client creates the UUID for the new resource).

## Making the client side safe

When this service is the client:
- Generate the idempotency key once per logical operation and reuse it across retries. A new key per attempt defeats the purpose.
- Only retry idempotent requests automatically. See `outbound-calls.md`.

## Message consumers

Queue consumers are at-least-once too. Make handlers idempotent with a processed-message table or natural keys, and make the dedup record and the effect commit in one transaction.
