---
name: stark-authz
description: Design, build or review authorization - roles, permissions, RBAC, resource ownership and tenant isolation - with checks that are fast and hard to forget. Use this whenever the user adds roles or permissions, builds admin, team, organization or multi-tenant features, asks who can see or do what, protects an endpoint, mentions RBAC, access control, IDOR, privilege escalation or data leaking between customers, or says permission checks are slow, even if they never say "authorization".
license: MIT
metadata:
  collection: stark-skills
  author: amin (github.com/iamaminmajid, aminmajid.com)
  version: "0.1.0"
---

# Stark Authz

A missing permission check looks like working code until someone reads another customer's data. The goal is that forgetting a check fails loudly, and that checks are cheap enough that nobody is tempted to skip them.

## Scope

Covers who may do what, once the user is known. Not covered: login, sessions, passwords, token issuing (authentication), and running schema migrations in production. Follow the project's existing approach for those.

## Workflow

1. **Read the code first.** Find the user model, roles, tenant key, auth middleware, data access layer, and every existing check.
2. **Ask what the code can't answer** (see Questions).
3. **Write a role x permission table**, including scope and explicit denials. Get it confirmed before writing code; mistakes are far easier to spot there than in middleware.
4. **Implement** using the rules below. Read `references/enforcement-and-performance.md` before writing the check, any list query, or any cache. If the project uses an ORM, read its section in `references/orms.md` too: a missing value in a filter can silently return every tenant's rows.
5. **Go through** `references/edge-cases.md` and handle what applies.
6. **Test the denials**, not just the allowed paths.
7. **Summarize:** the table, assumptions made, edge cases left out, and anything unprotected.

If the project already has a sound authorization layer, extend it. Don't add a second one.

## Questions

Ask at most five, in one message, each with its default. Skip any the code already answers. Phrase them with the app's own nouns: "Can a manager in Berlin see Frankfurt's shifts?" beats "Do you need scoped roles?" If the user says "just build it", use the defaults and list them as assumptions.

| Ask first | Default |
|---|---|
| Who are the user types, and what must each never be able to do? | None, this needs an answer |
| What is the tenant boundary, and can a user belong to several? | One organization per resource, users can join many |
| Do roles apply everywhere, or per location, team or project? | Per organization |
| Are roles fixed, or can customers create their own? | Fixed, defined in code |
| Does access depend on the record (own items, draft only)? | Ownership only |

Ask only when relevant: how fast must revocation apply (default: next request)? Do parent scopes include children? Can support staff view or impersonate customers (default: no)? Do API keys need their own permissions? Which actions need a second approval? Any audit or retention requirements?

## Rules

### Model
- Check permissions, not roles: `can(access, "invoice:refund", invoice)`, never `role === "admin"`. Roles are named bundles of permissions.
- Name permissions `resource:action`. Keep the list in code and typed, so a typo fails to compile.
- Store an assignment as user + role + scope. The same person can be a manager at one location and staff at another.
- Permissions from several roles add up. Avoid deny rules; they make access hard to reason about.
- Fixed roles live in code. If customers define roles, store those in the database but still build them from the permission list in code.
- Don't add a policy engine (OpenFGA, Cedar, OPA) unless there is per-object sharing, deep nesting, or several services sharing one policy.

### Enforcement
- Deny by default. Every route declares a permission or is explicitly marked public, and a test or startup check fails otherwise.
- Check the specific resource, not only the action. Having `shift:update` somewhere doesn't mean having it for this shift.
- Put tenant and scope in the query's `WHERE`, for writes as well as reads.
- Take the tenant from the verified session or membership, never from the request body alone.
- Validate foreign IDs in the body too. Assigning a shift to `employeeId` needs a check that the employee is in the same tenant.
- Return 404 when the caller shouldn't know the resource exists, 403 when they can see it but not do this.
- Whitelist writable fields, so a request body can't set `role` or `orgId`. Restrict sensitive fields on reads too.
- If the check errors or its data can't be loaded, deny.
- UI checks are for convenience only. The server decides.

### Side doors
Apply the same checks to background jobs, exports, search indexes, file and signed URLs, GraphQL field resolvers, WebSocket subscriptions, bulk endpoints (every item) and internal admin tools. A queued job carries the actor and tenant, and re-checks access when it runs if time has passed.

### Privilege escalation
- Nobody grants a permission or scope they don't hold themselves.
- Nobody changes their own role.
- The last owner can't be removed or demoted. Enforce it in a transaction with a lock, since two concurrent removals can both pass a plain check.
- Invites carry a role, so they follow the same grant rules.

### Audit
Record role changes, support access and sensitive actions with actor, target, tenant, before, after and request ID. Log denials too, since a burst of them is either a bug or a probe.

## Performance

The short version. Details, code and caching are in the reference file.

- Load the user's access **once per request** in one indexed query. Every check after that is an in-memory lookup.
- **Never check row by row** after fetching a list. Turn the permission into a query filter.
- Start **without a cross-request cache**. Add one only when measurements show the access query matters.
- Never let a cache or token make revocation slower than what was agreed.

## Tests

- **Role x endpoint matrix**, generated from the table, denied cells included.
- **Cross-tenant:** for every resource, a user from tenant B tries read, update, delete and list on tenant A's data.
- **Mixed scopes:** manager at A and staff at B can't use manager permissions at B.
- **Escalation:** granting a higher role, editing one's own role, removing the last owner.
- **Revocation:** remove access mid-session and assert it takes effect within the agreed time.
- **Unprotected route:** a new route with no declared permission fails the suite.
- **Missing scope:** an undefined tenant or an empty location list never returns or changes rows.
- **Query count:** the number of authorization queries is the same for 1 row and 100 rows.

## Review mode

When asked to review rather than build:

1. List every entry point: routes, resolvers, jobs, webhooks, sockets.
2. For each, record the permission check, the resource or tenant scoping, and where it happens.
3. Report gaps by severity, each with a concrete exploit: "any logged-in user can GET /invoices/:id from another organization by changing the ID".
4. Flag role-name comparisons, fetch-then-check code, per-row checks, ORM traps (`references/orms.md`, section 7) and permissions stored in long-lived tokens.
5. Go through `references/edge-cases.md`.
6. Infer the intended rules from the code. Ask only where it contradicts itself.

State which entry points you couldn't trace. Don't report the code as safe because no gap was found.

## Reference files

| File | Read when |
|---|---|
| `references/enforcement-and-performance.md` | Writing checks, list queries, indexes, caching or RLS |
| `references/orms.md` | The project uses Prisma, Drizzle, TypeORM or another ORM |
| `references/edge-cases.md` | After the main design, and in every review |
