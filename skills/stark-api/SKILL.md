---
name: stark-api
description: Design, build or review production-grade API endpoints that survive retries, concurrency, partial failures and bad input. Use this whenever the user is creating or changing a REST/HTTP or RPC endpoint, webhook handler, payment or order flow, or any write path, and whenever they mention idempotency, retries, duplicate requests, race conditions, double charges, locking, error handling, timeouts or "making the API robust", even if they don't ask for robustness explicitly.
license: MIT
metadata:
  collection: stark-skills
  author: amin (github.com/iamaminmajid, aminmajid.com)
  version: "0.1.0"
---

# Stark API

Goal: an endpoint that gives the same correct result whether a request arrives once, twice, concurrently with others, or dies halfway through. Most production API bugs are not logic bugs; they are "what happens when this runs twice at the same time and the network drops in the middle" bugs. This skill makes those cases explicit before code is written.

## Scope

This skill covers the API layer itself. These are handled by separate skills, so don't design them here; if the endpoint needs them, follow the project's existing approach or the matching skill if one is installed, and note the dependency in your summary:
- Authentication and authorization (sessions, tokens, RBAC, permission checks)
- LLM / RAG integrations
- Database schema migrations (the constraints and indexes this skill asks for should be added via the project's normal migration process)

## Workflow

1. **Understand the operation.** Identify: is it a read or a write? What state does it change (DB rows, external services, messages)? Who calls it (browser, mobile app with flaky network, another service, a webhook provider that retries)? What is the worst outcome if it runs twice (double charge, duplicate email, harmless)?
2. **Detect the stack** from the repo (framework, ORM, DB, queue). Follow the project's existing patterns for errors, logging and validation instead of inventing new ones. If there is no convention yet, propose one and say so.
3. **Walk the checklist below**, deciding for each item whether it applies. Skip what doesn't, but say briefly why (e.g. "pure read, no idempotency needed").
4. **Implement**, reading the matching reference file for any item that applies non-trivially.
5. **Prove it with tests** for the failure cases, not just the happy path (see Testing).
6. **Summarize** for the user: which failure modes are handled, how, and any that were consciously left out.

When reviewing existing code instead of writing it, use the same checklist and report findings ordered by severity, each with a concrete failure scenario ("two concurrent POSTs with the same cart both pass the stock check and oversell").

## Checklist

### 1. Input boundary
- Validate every input at the edge with a schema (types, ranges, lengths, enums, formats). Reject unknown fields on writes unless the API deliberately allows them.
- Put size limits on bodies, arrays and strings. Unbounded input is a DoS vector.
- Normalize before comparing (trim, case, unicode) where identity matters (emails, usernames).

### 2. Idempotency and safe retries
Any non-idempotent write that a client might retry (payments, orders, signups, sends) needs an idempotency mechanism. Read `references/idempotency-and-retries.md`.

### 3. Concurrency and race conditions
Any read-then-write ("check balance then debit", "check stock then reserve", "check exists then insert") is a race unless the DB enforces it. Read `references/concurrency.md`.

### 4. Transactions and side effects
- Keep the DB transaction short and free of network calls.
- Never send emails, publish events or call payment APIs inside a transaction that might roll back, and never commit and then hope the side effect succeeds. Use the transactional outbox pattern (see `references/concurrency.md`, Outbox section).

### 5. Outbound calls
Every call to another service needs a timeout, a bounded retry policy only for safe/idempotent calls, and a plan for when the dependency is down. Read `references/outbound-calls.md`.

### 6. Error handling
Consistent error shape, correct status codes, no leaked internals, retryable vs non-retryable clearly signalled. Read `references/errors.md`.

### 7. Reads at scale
- Paginate every list endpoint; prefer cursor pagination for large or changing data sets.
- Cap page size server-side.
- Use ETags / `If-None-Match` for cacheable reads and `If-Match` for optimistic updates where clients edit resources.

### 8. Abuse protection
- Rate limit per user/key and per IP on expensive or abuse-prone endpoints (search, exports, bulk writes, anything that sends email or SMS). Return 429 with `Retry-After`.

### 9. Observability
- Accept or generate a request/correlation ID, log it on every line, and propagate it to downstream calls and queued jobs.
- Log structured events at decision points (rejected, retried, conflict, idempotent replay), never secrets or full payment/PII payloads.
- Emit metrics for latency, error rate by type, and retries.

## Testing

Write tests that reproduce the failure, not just the success:
- **Duplicate request:** same idempotency key twice returns the same response and creates one record.
- **Concurrent requests:** fire N parallel requests against a contested resource (e.g. `Promise.all` / goroutines / threads against a real DB, not mocks) and assert the invariant holds (stock never negative, one winner).
- **Crash mid-flight:** simulate failure after the DB write but before the response; retry must not duplicate.
- **Dependency failure:** downstream timeout or 5xx yields the documented error and no partial state.
- **Validation:** boundary values, oversized input, wrong types.

Race-condition tests against mocks prove nothing; use the real database (testcontainers or the project's test DB).

## Reference files

| File | Read when |
|---|---|
| `references/idempotency-and-retries.md` | The endpoint changes state and may be retried by clients or providers |
| `references/concurrency.md` | Read-then-write logic, counters, balances, inventory, unique constraints, outbox |
| `references/outbound-calls.md` | The endpoint calls other services, APIs, or queues |
| `references/errors.md` | Designing error responses or reviewing error handling |
