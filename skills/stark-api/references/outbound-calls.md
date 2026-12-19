# Outbound calls: timeouts, retries, circuit breakers

Every dependency will eventually be slow or down. The default behaviour of most HTTP clients (no timeout, or a very long one) turns a slow dependency into exhausted connection pools and a full outage of your service.

## Timeouts

- Set a connect timeout (short, ~1-2s) and a total request timeout on every call. No call without a timeout.
- Respect a total budget for the incoming request: if the API must answer in 3s, downstream calls must fit inside that, including retries. Pass a deadline down (e.g. `AbortSignal`, `context.WithTimeout`) rather than stacking independent timeouts.

## Retries

Only retry when **both** are true:
1. The failure is transient: connection errors, timeouts, 429, 502, 503, 504. Not 400, 401, 403, 404, 409, 422.
2. The request is safe to repeat: GET, or a write carrying an idempotency key the downstream honours.

Policy:
- Exponential backoff with full jitter: `sleep = random(0, min(cap, base * 2^attempt))`. Jitter prevents synchronized retry storms.
- Small cap on attempts (2-3 for user-facing paths).
- Honour `Retry-After` when present.
- Retry at one layer only. If the SDK, your code and the load balancer all retry 3x, one failure becomes 27 calls.

## Circuit breaker

When a dependency fails repeatedly, stop calling it for a cool-down period and fail fast (or serve a fallback). This protects both your service's resources and the struggling dependency. Use the ecosystem's standard library (e.g. opossum for Node, resilience4j for JVM, Polly for .NET, gobreaker for Go) rather than hand-rolling.

## Fallbacks and degradation

Decide per dependency what happens when it's unavailable:
- Fail the request with a clear 503 and `Retry-After`.
- Serve stale cached data, clearly marked.
- Accept the request and process later (202 Accepted + queue), if the business allows.

Document the choice; "it throws an unhandled exception" is not a choice.

## Bulkheads

Use separate connection pools or concurrency limits per dependency so one slow service can't consume all workers.

## Long work

If an operation can take longer than a normal request (reports, exports, bulk imports), don't hold the HTTP request open. Return 202 with a job ID and a status endpoint, or use webhooks/SSE for completion.
