# Edge cases

Go through this after the main design and again in review. Handle what applies, and tell the user about anything that applies but was left out. It can't be complete: business rules bring their own cases, so also ask "who would benefit from getting around this?" for each sensitive action.

## Identity and membership state
- **Suspended, removed, expired or pending memberships** grant nothing. Filter on status in the access query, not in each handler.
- **Suspended or deleted organizations** block access for every member, API key and job.
- **Several organizations:** the active one comes from the URL or session and is verified against membership on every request. Two browser tabs can be in different organizations.
- **No role, or an unknown one** (deleted, renamed, from a newer deploy): deny, don't crash and don't fall back to a default role.
- **Removed and re-invited users** don't silently regain old roles.

## Scope
- **Empty scope** (a manager with no locations) returns nothing. Make sure an empty list isn't read as "no limit".
- **Records with no location:** decide explicitly whether location-scoped users see them. Default: no.
- **Create:** no record exists yet, so check against the target scope in the input.
- **Move or reassign:** check both source and destination.
- **Records linked to two scopes** (a transfer between locations): decide whether either side or both are needed.
- **Deleted or merged scopes:** remove or remap their assignments.

## Fields
- **Writes:** whitelist fields per permission. `role`, `orgId`, `ownerId`, `status` and `approvedBy` are the usual targets.
- **Reads:** some fields need their own permission, such as pay rates. Leave them out on the server.
- **Sorting, filtering and searching** by a hidden field reveals it. Allow only visible fields.
- **Nested objects, exports, webhooks and change history** need the same field rules.

## Leaks without direct access
- Counts, totals, autocomplete, and "3 more items" include only visible rows.
- Uniqueness errors ("email already used") can confirm another tenant's data. Make unique constraints include the tenant where the business allows it.
- Plain foreign keys accept another tenant's ID. A composite key on `(org_id, id)` lets the database reject it.
- 403 vs 404 reveals existence. Use the same response for "missing" and "in another tenant".
- Notifications and emails go to people who may have lost access since they subscribed.

## Time and concurrency
- **Access changes mid-request:** acceptable for most actions. For payouts and similar, check inside the transaction and lock the assignment row.
- **Last owner:** lock before counting. Consider suspension and account deletion too, not only role changes.
- **Queued and scheduled jobs:** re-check when they run. Decide what happens to schedules owned by someone who has left.
- **WebSockets and SSE:** check at subscribe time and again on role change or at intervals, or close the connection.
- **Signed URLs** can't usually be revoked. Limit each to one object and operation, with a short expiry.
- **Read replicas:** lag delays revocation. Load access from the primary if the agreed time is short.
- **Deploys:** old and new versions run together. Unknown permissions must deny, and a permission must exist before roles use it.

## Business rules
- **Separation of duties:** a person shouldn't approve their own timesheet, expense or refund, even with the permission.
- **State:** a locked payroll period or a sent invoice may be read-only for everyone. Put the state in the `WHERE` too.
- **Limits:** "refund up to 500" needs the amount in the check, and a running total if several small ones would get around it.

## Other actors
- **API keys** get their own permissions, never more than the creator can grant. Decide whether they stop working when the creator leaves.
- **Impersonation:** record both people, limit the time, show it in the UI, and block actions such as changing credentials or approving payments.
- **Internal services** say which user they act for. A trusted network isn't authorization.
- **AI agents and tools** run with the user's access, never a broader service account. Text they read can't extend it.
- **Invites** expire, work once, are tied to the invited address, and are re-checked on acceptance: the inviter may have lost the right to grant that role.

## Request handling
- Don't rely on proxy or framework middleware alone. Path variants, new routes and bypass bugs skip it. Check again next to the data.
- Cover every method on a path, and old API versions.
- **Bulk requests:** check every item. Default to all-or-nothing, so a partial result doesn't reveal which IDs exist.
- **Shared caches:** responses that vary by user need `Cache-Control: private` or `no-store`, and server-side cache keys need the tenant.
- **Idempotency keys** are scoped to user and tenant, so one caller can't replay another's stored response.
