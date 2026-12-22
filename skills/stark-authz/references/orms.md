# ORM patterns and traps

How to apply a permission's scope through an ORM. `ScopeFilter`, `Access` and `scopeFor` come from `enforcement-and-performance.md`. Check the installed version before writing code; defaults differ between majors.

## Contents
1. Rules for every ORM
2. Prisma 7 (and 5, 6)
3. Prisma 8
4. Drizzle
5. TypeORM
6. Other ORMs
7. What to search for in a review

## 1. Rules for every ORM

- **One scope function per model** returns the filter. Handlers never build tenant conditions by hand.
- **AND the scope with the user's filter.** Never merge objects with spread: a later `orgId` or `locationId` key silently replaces the scope.
- **An empty filter means every row.** Make sure a missing value throws or denies before it reaches the ORM.
- **Relations need their own scope.** Filtering the parent does nothing to rows pulled in with `include`, `with`, `relations` or lazy loading.
- **Scoped writes use the bulk form** and check the affected count, because it accepts any filter in one statement.
- **Whitelist writable fields.** Passing the request body as `data` lets a caller set `orgId` or `role`.
- **Nested writes and `connect` take foreign IDs.** Check that each belongs to the tenant.
- **Global hooks are a safety net, not the control.** Middleware, extensions and default filters usually miss raw SQL and nested operations.
- **Select only the needed columns** for access checks, and load assignments without joining the full user.

## 2. Prisma 7 (and 5, 6)

```ts
function shiftScope(s: ScopeFilter): Prisma.ShiftWhereInput {
  if (!s.orgId) throw new Error("Missing tenant scope");
  return s.locationIds === null
    ? { orgId: s.orgId }
    : { orgId: s.orgId, locationId: { in: s.locationIds } };
}

// List: the user's filter goes inside AND, so it can only narrow the scope
async function listShifts(db: PrismaClient, access: Access, filter: Prisma.ShiftWhereInput) {
  const s = scopeFor(access, "shift:read");
  if (!s) return [];
  return db.shift.findMany({
    where: { AND: [filter, shiftScope(s)] },
    orderBy: [{ startsAt: "asc" }, { id: "asc" }],
    take: 20,
  });
}

// Write: one statement. Null means not found or not allowed, so return 404
async function moveShift(db: PrismaClient, access: Access, id: string, startsAt: Date) {
  const s = scopeFor(access, "shift:update");
  if (!s) return null;
  const rows = await db.shift.updateManyAndReturn({
    where: { AND: [{ id }, shiftScope(s)] },
    data: { startsAt },
  });
  return rows[0] ?? null;
}
```

`updateManyAndReturn` needs Prisma 6.2+ and PostgreSQL, CockroachDB or SQLite. Elsewhere use `updateMany` and check `count`. A single `update` also works from 5.0 with `where: { id, AND: [shiftScope(s)] }`; it throws `P2025` when nothing matches, which should become a 404, not a 500.

Build `filter` from validated fields. Don't accept a raw Prisma `where` from the client: relation filters let a caller probe data they can't read.

**Traps**

| Code | What happens |
|---|---|
| `where: { orgId: undefined }` | The condition is dropped and every tenant's rows match. With `deleteMany` it deletes them |
| `{ in: undefined }` | Also dropped |
| `AND: []` | Matches everything |
| `{ in: [] }`, `OR: []` | Match nothing, which is safe |
| `{ ...shiftScope(s), ...filter }` | `filter` can overwrite the scope |
| `include: { shifts: true }` | Loads all related rows. Use `include: { shifts: { where: shiftScope(s) } }` |

The `strictUndefinedChecks` preview feature turns explicit `undefined` into an error. Recommend it for multi-tenant apps, but turn it on as its own change, since existing code may rely on `undefined` meaning "skip".

**Extensions.** A `$extends` hook on `$allModels` doesn't see `$queryRaw`, and it runs for the top-level operation only, so nested reads and writes aren't scoped by it. Don't rely on it as the only check.

**Raw SQL.** Use the `$queryRaw` tagged template, never `$queryRawUnsafe` with input, and add the scope by hand.

**With RLS**, the setting and the queries must share one transaction:

```ts
async function withTenant<T>(
  db: PrismaClient,
  orgId: string,
  fn: (tx: Prisma.TransactionClient) => Promise<T>,
): Promise<T> {
  return db.$transaction(async (tx) => {
    await tx.$executeRaw`SELECT set_config('app.org_id', ${orgId}, true)`;
    return fn(tx); // use tx inside, never the outer client
  });
}
```

This holds a connection for the whole callback, so make no network calls inside. The app's database user must not own the tables or have `BYPASSRLS`. Hosted providers often hand out an owner role by default, and policies then do nothing.

**Schema.** `@@index([userId, orgId])` on assignments and `@@index([orgId, locationId, startsAt])` on scoped tables. Policies and `NULLS NOT DISTINCT` constraints go in a SQL migration.

## 3. Prisma 8

Check `package.json`: at the time of writing 8 was a release candidate, yet it was what `prisma@latest` installed. The API is still moving, so confirm against the current docs. The query API is different:

```ts
// Chained where() calls are ANDed
let q = db.orm.public.Shift.where((s) => s.orgId.eq(scope.orgId));
if (scope.locationIds !== null) {
  const ids = scope.locationIds;
  q = q.where((s) => s.locationId.in(ids));
}
const rows = await q.limit(20).all();
const updated = await q.where((s) => s.id.eq(id)).updateAndCount({ startsAt });
```

- In the shorthand `where({ orgId })`, an `undefined` value is skipped, as in Prisma 7. Validate the scope first.
- `in([])` matches nothing. `notIn([])` matches everything.
- `updateAll` and `deleteAll` without a `where` touch every row.
- There is no `$extends`. Reusable scopes go in a `Collection` subclass or a query fragment.
- Transactions use `db.transaction(async (tx) => ...)`. RLS policies can be declared in the schema.

## 4. Drizzle

```ts
function shiftScope(s: ScopeFilter): SQL {
  if (!s.orgId) throw new Error("Missing tenant scope");
  const tenant = eq(shifts.orgId, s.orgId);
  return s.locationIds === null ? tenant : and(tenant, inArray(shifts.locationId, s.locationIds))!;
}

async function listShifts(db: NodePgDatabase, access: Access, filter?: SQL) {
  const s = scopeFor(access, "shift:read");
  if (!s) return [];
  return db.select().from(shifts)
    .where(and(shiftScope(s), filter))
    .orderBy(shifts.startsAt, shifts.id)
    .limit(20);
}

async function moveShift(db: NodePgDatabase, access: Access, id: string, startsAt: Date) {
  const s = scopeFor(access, "shift:update");
  if (!s) return null;
  const rows = await db.update(shifts).set({ startsAt })
    .where(and(eq(shifts.id, id), shiftScope(s)))
    .returning();
  return rows[0] ?? null;
}
```

- `.where(undefined)`, `and()` and `or()` with no real conditions produce no `WHERE` at all. Optional filters are fine next to a scope, never on their own.
- In dynamic queries a second `.where()` **replaces** the first. Combine with `and()`.
- Relational queries (`db.query.x.findMany({ with })`) need a scope on each nested relation.

## 5. TypeORM

```ts
function shiftScope(s: ScopeFilter): FindOptionsWhere<Shift> {
  if (!s.orgId) throw new Error("Missing tenant scope");
  return s.locationIds === null
    ? { orgId: s.orgId }
    : { orgId: s.orgId, locationId: In(s.locationIds) };
}

async function moveShift(repo: Repository<Shift>, access: Access, id: string, startsAt: Date) {
  const s = scopeFor(access, "shift:update");
  if (!s) return false;
  const res = await repo.update({ id, ...shiftScope(s) }, { startsAt });
  return res.affected === 1;
}
```

Spread is acceptable here only because `id` isn't a scope key and the scope comes last. For a user-supplied filter on the same columns, use the query builder with `andWhere`.

- Version 1.x throws on `undefined` and `null` in `where`. In 0.3.x they are ignored by default, so `findOneBy({ id: undefined })` returns the first row. Set `invalidWhereValuesBehavior` to `throw` where the version supports it.
- An array in `where` means OR. The scope must be in **every** element.
- In the query builder, a second `.where()` replaces the first, and a trailing `.orWhere()` escapes the scope. Wrap alternatives in `Brackets` inside `andWhere`.
- `save()` updates by primary key with no scope. Use `update` with a scoped filter, or load the entity through the scope first.
- Subscribers don't fire for `update()` and `delete()` in the same way as for `save()`, so don't put checks there.

## 6. Other ORMs

Answer these before relying on one, by test if the docs are unclear:

1. What does a null, undefined or empty filter match?
2. Does calling `where` twice combine or replace?
3. Do global scopes apply to joins, eager loads, bulk updates, raw SQL and cached entities?
4. How are they disabled, and is that call easy to find in review?

Global scopes in Django managers, Rails `default_scope`, Laravel, EF Core query filters, Hibernate and SQLAlchemy all have an escape hatch. Search for it.

## 7. What to search for in a review

- `findUnique`, `findFirst`, `findOne`, `findByPk`, `update`, `delete` with only an ID in the filter
- Spread or `Object.assign` inside a `where`
- `data: req.body`, `.set(req.body)`, `save(req.body)`
- `$queryRaw`, `$executeRaw`, `Unsafe`, `sql.raw`, `query(`
- `include`, `with` and `relations` with no nested filter
- `updateMany` or `deleteMany` with optional values in the filter
- `count`, `groupBy` and `aggregate` without the scope
