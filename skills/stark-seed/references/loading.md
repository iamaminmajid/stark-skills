# Loading the data

Examples are TypeScript with `pg` and Postgres. Items marked **[tested]** were reproduced while writing this skill.

## Contents
1. The safety check
2. Bulk upsert
3. Putting it together
4. Sequences
5. Prisma
6. Drizzle
7. Seeding with plain SQL

## 1. The safety check

Run it on the same connection that writes, before anything else.

```ts
async function assertSeedable(db: pg.ClientBase, env: NodeJS.ProcessEnv = process.env): Promise<void> {
  if ([env.NODE_ENV, env.APP_ENV].some((e) => /^prod/i.test(e ?? "")))
    throw new Error("Refusing to seed: this is a production environment");

  const name = (await db.query("SELECT current_database() AS name")).rows[0].name as string;
  if (env.SEED_DATABASE !== name)
    throw new Error(`Refusing to seed: set SEED_DATABASE=${name} to confirm the target`);

  const marker = await db.query("SELECT to_regclass('public.seed_marker') AS found");
  if (marker.rows[0].found) return;

  // No marker, so every table must be empty
  const tables = await db.query(
    `SELECT format('%I.%I', schemaname, tablename) AS name FROM pg_tables
     WHERE schemaname NOT IN ('pg_catalog', 'information_schema') AND tablename !~ 'migration'`);
  for (const t of tables.rows) {
    if ((await db.query(`SELECT 1 FROM ${t.name} LIMIT 1`)).rowCount)
      throw new Error(`Refusing to seed: ${t.name} already has data that this seed didn't create`);
  }
  await db.query("CREATE TABLE public.seed_marker (created_at timestamptz NOT NULL DEFAULT now())");
}
```

- The marker catches what environment variables miss: a tunnel, a wrong `.env` file, a copied connection string.
- If migrations insert reference data, list those tables as exceptions.
- If a seeded database is ever promoted to production, drop the marker and delete the seeded logins.
- The migration tool may report the extra table as drift. Create it in a separate schema, or add it to the tool's ignore list.

## 2. Bulk upsert

```ts
async function upsert(db: pg.ClientBase, table: string, rows: object[], size = 2000): Promise<void> {
  if (!rows.length) return;
  const cols = Object.keys(rows[0]!); // names come from code, never from input
  const list = cols.map((c) => `"${c}"`).join(", ");
  const updates = cols.filter((c) => c !== "id").map((c) => `"${c}" = excluded."${c}"`).join(", ");
  for (let i = 0; i < rows.length; i += size) {
    await db.query(
      `INSERT INTO "${table}" (${list})
       SELECT ${list} FROM jsonb_populate_recordset(NULL::"${table}", $1::jsonb)
       ON CONFLICT (id) DO UPDATE SET ${updates}`,
      [JSON.stringify(rows.slice(i, i + size))]);
  }
}
```

- It sends one parameter per batch. Postgres allows at most 65,535 per statement, and `pg` fails above that with a confusing error **[tested]**.
- A column missing from the first row is left to its default. A key missing from a later row becomes NULL, so give all rows the same keys.
- Stable IDs with an upsert make it safe to re-run, and edits to the seed are applied. Rows that the seed no longer produces stay behind, so reset when removing records.

## 3. Putting it together

```ts
async function seed(db: pg.ClientBase, ctx: Ctx, reset = false): Promise<void> {
  await assertSeedable(db);
  const data = generate(ctx);
  await db.query("BEGIN");
  try {
    if (reset) await db.query("TRUNCATE invoice_lines, invoices, users, orgs"); // no CASCADE
    await upsert(db, "orgs", data.orgs); // parents first
    await upsert(db, "users", data.users);
    await upsert(db, "invoices", data.invoices);
    await upsert(db, "invoice_lines", data.lines);
    await db.query("COMMIT");
  } catch (err) {
    await db.query("ROLLBACK");
    throw err;
  }
}
```

- **Avoid `TRUNCATE ... CASCADE`.** It also empties every table that references these, including ones you forgot. Without it, Postgres stops with an error instead.
- **Circular references** (an org has an owner, the owner belongs to the org): insert with NULL and update afterwards, or use a deferrable constraint.
- Don't switch off constraints or triggers to get data in. If the data breaks a constraint, the data is wrong.
- Parallel test workers need a database or schema each, or one seed at a time under a lock.

## 4. Sequences

After inserting explicit numeric IDs, the sequence still points to 1, and the app's next insert fails with a duplicate key **[tested]**. For each such table:

```sql
SELECT setval(pg_get_serial_sequence('orders', 'id'), coalesce(max(id), 0) + 1, false) FROM orders;
```

The shorter `setval(..., max(id))` does nothing on an empty table, and 0 is rejected **[tested]**. UUID keys don't have this problem.

## 5. Prisma

- In Prisma 7, set `migrations: { seed: "tsx prisma/seed.ts" }` in `prisma.config.ts` and run `npx prisma db seed`. Version 7 no longer seeds automatically after `migrate dev` or `migrate reset`, so add that to the project's setup command. Check the current docs for Prisma 8.
- `createMany` is much faster than `create` in a loop. Use `createManyAndReturn` when you need the rows.
- For re-runs, `skipDuplicates` avoids errors but doesn't apply changes. Use `upsert` for small sets.
- Client extensions run for seeded rows too. Use a plain client if they send events or emails.
- Set `createdAt` and `updatedAt` yourself, or every row gets the same moment.
- Explicit autoincrement IDs need the sequence fix above.

## 6. Drizzle

- `drizzle-seed` generates repeatable data from the schema with a `seed` number. It is quick for filling tables, but it doesn't know your business rules, so use `refine` or write generators where totals, states and dates must agree.
- Its `reset()` truncates with CASCADE on Postgres. Run the safety check first.
- Its `email()` produces addresses at real providers such as yahoo.com.br, gmx.de and web.de **[tested]**. Override email columns in `refine`.
- It inserts explicit serial IDs without moving the sequence, so the next normal insert fails **[tested]**. Apply the fix from section 4.
- For your own generators, use `db.insert(t).values(rows).onConflictDoUpdate(...)` in batches, and mind the parameter limit: rows times columns.

## 7. Seeding with plain SQL

A random parent from a subquery is the same for every row **[tested]**. Postgres evaluates `(SELECT id FROM users ORDER BY random() LIMIT 1)` once for the whole statement. Compute the parent from the row number instead. `random()` also changes on every run unless `setseed()` is called first in the same session.
