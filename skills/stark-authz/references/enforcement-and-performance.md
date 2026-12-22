# Enforcement and performance

Examples are TypeScript and Postgres. Adapt names and syntax to the project. For Prisma, Drizzle and TypeORM versions, see `orms.md`.

## Contents
1. Where checks run
2. Load access once per request
3. Lists: filter in the query
4. Writes: scope the statement
5. Indexes
6. Caching across requests
7. Tokens
8. Hierarchies and large scopes
9. Row-level security
10. Measuring

## 1. Where checks run

| Layer | Job |
|---|---|
| Route | Declares the permission. Rejects callers who hold it nowhere, before any work is done |
| Service | Checks the permission against the specific resource |
| Query | Applies tenant and scope, so a forgotten service check returns nothing instead of leaking |

The route check alone is not enough: it knows the action, not the record.

## 2. Load access once per request

One query fetches the user's assignments in the current organization. Expand them into a lookup keyed by permission and keep it on the request context.

Keep each permission tied to the scope it came from. Merging all permissions into one set and all locations into another gives a manager at A and staff at B manager rights at both.

```ts
const ROLE_PERMISSIONS = {
  owner:   ["shift:read", "shift:update", "member:manage"],
  manager: ["shift:read", "shift:update"],
  staff:   ["shift:read"],
} as const;

type Role = keyof typeof ROLE_PERMISSIONS;
type Permission = (typeof ROLE_PERMISSIONS)[Role][number];
type Assignment = { role: Role; locationId: string | null }; // null = whole organization
type Grant = { all: boolean; locationIds: Set<string> };
type Access = { orgId: string; grants: Map<Permission, Grant> };

function buildAccess(orgId: string, assignments: Assignment[]): Access {
  const grants = new Map<Permission, Grant>();
  for (const a of assignments) {
    for (const p of ROLE_PERMISSIONS[a.role] ?? []) {
      const g = grants.get(p) ?? { all: false, locationIds: new Set<string>() };
      if (a.locationId === null) g.all = true;
      else g.locationIds.add(a.locationId);
      grants.set(p, g);
    }
  }
  return { orgId, grants };
}

function can(
  access: Access,
  permission: Permission,
  resource: { orgId: string; locationId: string | null },
): boolean {
  if (resource.orgId !== access.orgId) return false;
  const g = access.grants.get(permission);
  if (!g) return false;
  return g.all || (resource.locationId !== null && g.locationIds.has(resource.locationId));
}
```

`can` does no I/O, so it can be called freely. If several parts of a request load access in parallel, memoize the promise rather than the result, or they will each run the query.

Never keep this object in a module-level variable. It would leak between requests.

## 3. Lists: filter in the query

Fetching rows and calling a check per row is slow, breaks pagination (a page of 20 becomes 7), and makes totals leak hidden rows. Convert the grant into a filter:

```ts
type ScopeFilter = { orgId: string; locationIds: string[] | null }; // null = no location limit

function scopeFor(access: Access, permission: Permission): ScopeFilter | null {
  const g = access.grants.get(permission);
  if (!g) return null; // no access: return an empty page or 403, never run the query unscoped
  return { orgId: access.orgId, locationIds: g.all ? null : [...g.locationIds] };
}
```

```sql
SELECT * FROM shifts
WHERE org_id = $1
  AND ($2::uuid[] IS NULL OR location_id = ANY($2))
ORDER BY starts_at, id
LIMIT 20;
```

With a query builder, add the location condition only when it applies. The planner then sees a simpler query. Apply the same filter to counts, aggregates, exports and search.

If the UI needs per-row flags such as `canEdit`, compute them with `can` on the rows already loaded. That costs no extra queries.

## 4. Writes: scope the statement

```sql
UPDATE shifts SET starts_at = $1
WHERE id = $2 AND org_id = $3
  AND ($4::uuid[] IS NULL OR location_id = ANY($4))
RETURNING *;
```

This is one round trip instead of fetch, check, update, and the record can't move out of scope between the check and the write. Zero rows means not found or not allowed; return 404.

If an update changes the scope itself (moving a shift to another location), check the destination as well as the source.

## 5. Indexes

- Assignments: `(user_id, org_id)`. This serves the per-request lookup.
- Reverse lookup for member lists: `(org_id, role)`.
- Scoped tables: lead with the tenant, then the filter, then the sort, for example `(org_id, location_id, starts_at)`. Organization-wide lists may need `(org_id, starts_at)` as well.
- Prevent duplicate assignments with a unique constraint. Plain unique constraints treat NULLs as distinct, so with a nullable `location_id` use `UNIQUE NULLS NOT DISTINCT` (Postgres 15+) or a partial unique index for the NULL case.

Confirm with `EXPLAIN (ANALYZE, BUFFERS)` on realistic data.

## 6. Caching across requests

An indexed lookup of a few rows is usually a small part of a request. Measure before caching, because the price is stale access.

First, try folding the lookup into the session or user query that already runs on each request.

If a cache is still justified:

- **Cache assignments, not decisions.** Decisions multiply by resource and are hard to invalidate.
- **Key by tenant, user and version:** `access:{orgId}:{userId}:{version}`. Increment the version in the same transaction as the role change, and read it with the session row. Old entries simply stop being used. This also avoids the race where a slow reader writes stale data back after a delete.
- **Without a version, delete the key after commit** and set a TTL no longer than the agreed revocation time. The TTL is the real guarantee, since a delete can fail or lose that race.
- **In-process caches don't see invalidations from other instances.** Use them only with a TTL of seconds that the user has accepted.
- **Role definitions change too.** For custom roles, bump a tenant-level version when one is edited. For roles in code, include a policy version in the key so a deploy doesn't serve old expansions.
- **If the cache is down, read the database.** If that fails too, deny. Never allow on error.
- **For sensitive actions** such as payouts, deletions and role changes, skip the cache.

## 7. Tokens

Permissions in a JWT save a query but stay valid until the token expires. Put identity in the token and load access on the server. If permissions must be in the token (for example, services with no shared store), keep its lifetime within the agreed revocation time and re-check sensitive actions against the source.

Large permission lists also inflate every request and can exceed header limits.

## 8. Hierarchies and large scopes

- Expand the hierarchy once per request ("region North" becomes its location IDs), not on every check.
- For deep or frequently read trees, use a closure table or `ltree` instead of a recursive query each time.
- When a user has thousands of scope IDs, don't pass them as a list. Join or use `EXISTS` against the assignments table and let the database do it.
- Per-object sharing on many objects is where a relationship-based engine starts to pay off.

## 9. Row-level security

Postgres RLS is a good second barrier for tenant isolation. Keep it to simple rules such as `org_id`, and keep the detailed permissions in application code.

- Set the tenant with `set_config('app.org_id', $1, true)` inside the transaction. Session-level settings leak between users under transaction pooling.
- Superusers and roles with `BYPASSRLS` skip policies, and so do table owners unless `FORCE ROW LEVEL SECURITY` is set. Connect as a separate, non-owner role.
- Write `org_id = (SELECT nullif(current_setting('app.org_id', true), '')::uuid)`. A missing or reset setting then matches no rows. The subselect lets Postgres evaluate it once per query instead of potentially once per row, which matters most when the policy calls a slower function.
- Views run with their owner's rights and skip the policies. Create them with `security_invoker = true` (Postgres 15+).
- Several permissive policies on a table combine with OR, so adding one can only widen access. Use `AS RESTRICTIVE` for rules that must always hold.
- Unique and foreign key checks ignore policies, so constraint errors can still reveal other tenants' rows.
- Policy columns need indexes like any other filter.
- Test as the application's database role. Tests run as the owner can pass while policies do nothing.

## 10. Measuring

- Count authorization queries per request. The target is one, whatever the number of rows.
- Track latency of the access load separately from the rest of the request.
- If there is a cache, track hit rate and time from role change to effect.
- Load test with the worst realistic user: many roles, many locations, a large tenant.
