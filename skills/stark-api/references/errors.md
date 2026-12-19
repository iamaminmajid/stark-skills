# Error handling

Clients (and on-call engineers) need to know three things from an error: what went wrong, whether retrying could help, and how to find it in the logs.

## Error shape

Use one shape for every error. RFC 9457 Problem Details is a good default unless the project already has a convention:

```json
{
  "type": "https://api.example.com/errors/insufficient-stock",
  "title": "Insufficient stock",
  "status": 409,
  "detail": "Only 2 units of SKU-123 are available.",
  "code": "insufficient_stock",
  "request_id": "req_8f2c...",
  "errors": [ { "field": "quantity", "message": "must be <= 2" } ]
}
```

- `code` is a stable machine-readable string clients can switch on. Never make clients parse `detail`.
- `request_id` matches the logs.
- `errors[]` lists field-level validation problems.

## Status codes

| Code | Meaning | Client should retry? |
|---|---|---|
| 400 | Malformed request | No |
| 401 | Not authenticated | After re-auth |
| 403 | Authenticated but not allowed | No |
| 404 | Not found (also use instead of 403 when existence itself is secret) | No |
| 409 | Conflict: version mismatch, duplicate, invalid state transition, idempotent request in progress | After refetch / later |
| 412 | `If-Match` precondition failed | After refetch |
| 422 | Valid syntax, invalid semantics (business rule, validation) | No |
| 429 | Rate limited, include `Retry-After` | Yes, after delay |
| 500 | Bug | Maybe; should be rare and alerted |
| 502/503/504 | Dependency or capacity problem, include `Retry-After` where known | Yes, with backoff |

## Rules

- **Classify errors in code.** Distinguish expected domain errors (typed, mapped to 4xx) from unexpected ones (500). A central error handler/middleware maps types to responses; handlers throw or return typed errors, not raw status codes scattered everywhere.
- **Never leak internals.** No stack traces, SQL, file paths or dependency error messages in responses. Log them server-side with the request ID.
- **Don't swallow errors.** Every catch either handles the error meaningfully, rethrows, or logs and converts. An empty catch is a bug.
- **Fail closed:** if validation or a precondition check errors out, reject the request rather than continuing.
- **Preserve the cause** when wrapping (`new AppError(..., { cause: err })`, `fmt.Errorf("...: %w", err)`) so logs keep the chain.
- **Map DB errors deliberately:** unique violation to 409, foreign-key violation to 422 or 404, serialization/deadlock to an internal retry then 503.
- **Partial failure in batch endpoints:** either all-or-nothing in a transaction, or return per-item results (207-style body) and document which.
- **Log levels:** 4xx at info/warn (client's problem), 5xx at error with alerting. Logging every 404 as an error drowns real incidents.
