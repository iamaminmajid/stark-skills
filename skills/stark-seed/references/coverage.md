# Covering every case

A seed is good when every state the app can be in has a record someone can open. More rows don't help with that. A deliberate list does.

## Contents
1. Build the case list
2. Where to look for cases
3. Combinations
4. The automatic check
5. Cases only you know about
6. Finding records later

## 1. Build the case list

Before writing any generator, list the cases in a table and keep it next to the seed. Each case needs a named record.

| Case | Why it matters | Record |
|---|---|---|
| Organization with no data | Empty states, division by zero | `Empty Org` |
| Invoice open, past its due date | "Overdue" is computed, not stored | `INV-OVERDUE` |
| User removed, but wrote old comments | Missing author on old records | `Former Employee` |
| Exactly one page of results, and one more | Paging mistakes | `Org With 21 Projects` |

Then have the user look at the list once: "Which situation has caused a bug before and isn't here?" That question finds more than any amount of random data.

## 2. Where to look for cases

Go through these in order, and write down every case found:

1. **Schema:** every enum value, both values of each boolean, every optional column both empty and filled, every relation with zero, one and many children, limits from length and range checks.
2. **Conditions in the code:** each `if`, `switch`, filter, badge, colour and label is a case. Search for status names, `isExpired`, `canEdit`, `?? `, `|| "Unknown"`, `.length === 0`.
3. **Computed states** that no column shows: overdue, trial ending, over quota, almost full, inactive for 90 days.
4. **Roles:** one login for each role, one person with different roles in two places, one with none.
5. **Screens:** each list empty, with one item, full, and with a second page. Each chart with no data, one point, and a gap.
6. **Lifecycle:** just created, in progress, done, cancelled at each stage, reopened, archived, deleted but still referenced.
7. **Time:** past, today, future, crossing midnight, crossing a month and a year, on a daylight saving change, 29 February, never.
8. **Numbers:** zero, one, the maximum, one cent, amounts that round badly (three ways to split 100), negative where allowed, such as refunds.
9. **Text:** one character, the maximum length, one long word, umlauts, apostrophes, right-to-left, emoji, HTML, leading spaces, line breaks.
10. **Tenants:** at least two with similar data, so leaks between them are visible.
11. **Past bugs:** read the issue tracker and the commit messages that start with "fix". Each is a case that really happened.

## 3. Combinations

All combinations are too many, and most are boring. Include:

- **Each value once,** with everything else normal.
- **Pairs where the code reads both,** such as role and ownership, or status and due date.
- **Combinations that look contradictory but are allowed:** a cancelled subscription that's still active until the end of the month, a paid invoice that was partly refunded, an active user in a suspended organization.
- **Nothing the app can't produce.** An impossible record wastes someone's afternoon. If old production bugs did leave such rows, add them on purpose and name them that way ("Legacy: no owner").

## 4. The automatic check

This reads the schema and reports what the seed doesn't cover. Run it after seeding and in CI, so that a new column or enum value fails until the seed includes it.

```ts
async function coverageGaps(db: pg.ClientBase, ignore: string[] = []): Promise<string[]> {
  const gaps: string[] = [];
  const add = (key: string, text: string) => { if (!ignore.includes(key)) gaps.push(`${key}: ${text}`); };
  const rows = async (sql: string) => (await db.query(sql)).rows;

  const columns = await rows(`
    SELECT c.oid::regclass::text AS tbl, quote_ident(a.attname) AS col, a.attnotnull AS required, t.typname AS type,
      (SELECT json_agg(e.enumlabel) FROM pg_enum e WHERE e.enumtypid = t.oid) AS labels,
      (SELECT string_agg(pg_get_constraintdef(k.oid), ' ') FROM pg_constraint k
        WHERE k.conrelid = c.oid AND k.contype = 'c' AND k.conkey = ARRAY[a.attnum]) AS checks
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    JOIN pg_type t ON t.oid = a.atttypid
    WHERE c.relkind IN ('r', 'p') AND c.relname !~ 'migration|seed_marker'
    ORDER BY c.relname, a.attnum`);

  const empty = new Set<string>();
  for (const tbl of new Set<string>(columns.map((c) => c.tbl))) {
    if (!(await rows(`SELECT 1 FROM ${tbl} LIMIT 1`)).length) { empty.add(tbl); add(tbl, "no rows"); }
  }

  for (const c of columns) {
    if (empty.has(c.tbl)) continue;
    const key = `${c.tbl}.${c.col}`;
    // Allowed values from a Postgres enum, or from CHECK (col IN (...))
    const list = /ANY \(+ARRAY\[(.*?)\]/s.exec(c.checks ?? "")?.[1];
    const allowed: string[] = c.labels ?? [...(list ?? "").matchAll(/'((?:[^']|'')*)'/g)].map((m) => m[1]!.replaceAll("''", "'"));
    if (c.type === "bool") allowed.push("true", "false");
    if (allowed.length) {
      const seen = new Set((await rows(`SELECT DISTINCT ${c.col}::text AS v FROM ${c.tbl}`)).map((r) => r.v));
      const missing = allowed.filter((v) => !seen.has(v));
      if (missing.length) add(key, `never ${missing.join(", ")}`);
    }
    if (!c.required) {
      const n = (await rows(`SELECT count(*)::int AS total, count(${c.col})::int AS filled FROM ${c.tbl}`))[0];
      if (n.filled === 0) add(key, "always empty");
      else if (n.filled === n.total) add(key, "never empty");
    }
  }

  // Each relation: parents with zero, one and several children
  const relations = await rows(`
    SELECT k.conrelid::regclass::text AS child, k.confrelid::regclass::text AS parent,
      quote_ident(a.attname) AS col, quote_ident(p.attname) AS ref,
      EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = k.conrelid AND i.indisunique
              AND i.indpred IS NULL AND i.indnatts = 1 AND i.indkey[0] = a.attnum) AS single
    FROM pg_constraint k
    JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = k.conkey[1]
    JOIN pg_attribute p ON p.attrelid = k.confrelid AND p.attnum = k.confkey[1]
    WHERE k.contype = 'f' AND cardinality(k.conkey) = 1 AND k.connamespace = 'public'::regnamespace`);
  for (const r of relations) {
    if (empty.has(r.child) || empty.has(r.parent)) continue;
    const n = (await rows(`
      SELECT bool_or(n = 0) AS zero, bool_or(n = 1) AS one, bool_or(n > 1) AS many
      FROM (SELECT count(c.${r.col}) AS n FROM ${r.parent} p LEFT JOIN ${r.child} c ON c.${r.col} = p.${r.ref}
            GROUP BY p.${r.ref}) x`))[0];
    const missing = [!n.zero && "none", !n.one && "exactly one", !n.many && !r.single && "several"].filter(Boolean);
    if (missing.length) add(`${r.parent} > ${r.child}.${r.col}`, `no ${r.parent} row with ${missing.join(", ")}`);
  }
  return gaps;
}
```

Not every gap is a mistake. An organization without any user may be impossible. Put those in `ignore` with a comment saying why, so that each one is a decision and not an oversight.

The check reads single-column foreign keys in the `public` schema. For values that only the code knows, such as a TypeScript union on a plain text column, use the list below, or suggest a database constraint.

## 5. Cases only you know about

The schema can't know what "overdue" means. Write the case list from section 1 as queries, and fail when one finds nothing:

```ts
type Case = { name: string; sql: string };

async function missingCases(db: pg.ClientBase, cases: Case[]): Promise<string[]> {
  const missing: string[] = [];
  for (const c of cases) if (!(await db.query(`SELECT 1 FROM (${c.sql}) x LIMIT 1`)).rowCount) missing.push(c.name);
  return missing;
}

const CASES: Case[] = [
  { name: "org with exactly one page of invoices (20)", sql: "SELECT org_id FROM invoices GROUP BY org_id HAVING count(*) = 20" },
  { name: "org with one more than a page (21)", sql: "SELECT org_id FROM invoices GROUP BY org_id HAVING count(*) = 21" },
  { name: "invoice created by someone who has left", sql: "SELECT i.id FROM invoices i JOIN users u ON u.id = i.created_by WHERE u.left_at IS NOT NULL" },
  { name: "invoice worth zero", sql: "SELECT id FROM invoices WHERE total_cents = 0" },
  { name: "open for more than 30 days", sql: "SELECT id FROM invoices WHERE status = 'open' AND created_at < $NOW - interval '30 days'" },
  { name: "name with right-to-left text", sql: "SELECT id FROM users WHERE name ~ '[\\u0590-\\u06FF]'" },
  { name: "very long name", sql: "SELECT id FROM users WHERE length(name) >= 60" },
];
```

Replace `$NOW` with the seed's own "now", so that the check and the data agree.

## 6. Finding records later

Coverage is useless if nobody can find the record.

- Name records after their case: "Overdue Invoice", "Org With 21 Projects", `suspended@org-1.example.com`.
- Print the logins and the case list at the end of the seed, and keep them in the README.
- For demo data, put the odd cases in a second company, so that the main one looks natural.
