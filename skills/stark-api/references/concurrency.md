# Concurrency and race conditions

Application-level checks ("if stock > 0 then decrement") are races: two requests both read stock=1, both pass, both decrement. Push invariants into the database, which is the only component that sees all requests in order.

## Pick the right tool

| Situation | Use |
|---|---|
| "Must be unique" (email, slug, one active subscription) | Unique constraint / partial unique index, handle the violation as 409 |
| Counter, balance, stock | Atomic conditional update |
| User edits a resource that others may also edit | Optimistic locking (version column / ETag) |
| Multi-row logic that must see a consistent snapshot | Pessimistic lock (`SELECT ... FOR UPDATE`) in a short transaction |
| One-at-a-time job or cross-request mutex | Advisory lock or lease row; avoid in-memory locks (they don't work across instances) |

## Patterns

### Unique constraint instead of "check then insert"

```sql
CREATE UNIQUE INDEX one_active_sub ON subscriptions (user_id) WHERE status = 'active';
```
Insert directly and map the unique-violation error to 409 Conflict. Don't pre-check with a SELECT; the pre-check is the race.

### Atomic conditional update

```sql
UPDATE products SET stock = stock - $qty
WHERE id = $id AND stock >= $qty
RETURNING stock;
```
Zero rows returned means insufficient stock. No lock, no race. Same for balances (`WHERE balance >= $amount`) and state machines (`UPDATE orders SET status='paid' WHERE id=$id AND status='pending'`), which also prevents invalid transitions.

### Optimistic locking

Add `version INT NOT NULL DEFAULT 0`.

```sql
UPDATE documents SET body = $body, version = version + 1
WHERE id = $id AND version = $expected_version;
```
Zero rows means someone else updated first: return **409** (or **412** if using `If-Match` ETags) and let the client refetch. Good default for user-facing edits.

### Pessimistic locking

```sql
BEGIN;
SELECT * FROM accounts WHERE id IN ($a, $b) ORDER BY id FOR UPDATE;
-- logic
COMMIT;
```
- Always lock rows in a consistent order (e.g. by id) to avoid deadlocks.
- Keep the transaction short; never make network calls while holding locks.
- `FOR UPDATE SKIP LOCKED` is the right tool for job-queue tables.

### Isolation levels

Default READ COMMITTED does not prevent write skew. If logic depends on reading several rows and writing others, either lock explicitly or use SERIALIZABLE and retry on serialization failure (SQLSTATE 40001). Retry the whole transaction, a small bounded number of times.

### Deadlocks and serialization failures

These are expected under load. Catch them (Postgres 40P01 / 40001, MySQL 1213), retry the full transaction with jitter, and cap attempts.

## Transactional outbox

Problem: you commit an order then publish "OrderCreated". If the process dies between the two, the event is lost. If you publish first and the commit fails, you've announced a ghost.

Solution:
1. In the same transaction as the business write, insert the event into an `outbox` table.
2. A separate relay polls the outbox (`FOR UPDATE SKIP LOCKED`), publishes, and marks rows sent.
3. Consumers dedupe by event ID, since the relay may publish twice.

Use the same idea for emails, webhooks out, and calls to payment providers: record intent in the DB transactionally, execute asynchronously and idempotently.

## In-memory state

Anything held in process memory (caches, locks, counters, rate limiters) is per-instance and lost on restart. If correctness depends on it, move it to the DB or Redis. Redis locks need TTLs and fencing tokens if correctness truly matters.

## Testing

Reproduce races with real concurrency against a real DB: launch N parallel requests (e.g. 20) at one contested resource and assert the invariant (one winner, no negative stock, no duplicate rows). Run the test several times; races are probabilistic.
