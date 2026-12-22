---
name: stark-seed
description: Generate dummy data that covers every case an app can be in - all states, roles, empty and full lists, odd text, edge dates and broken-looking but valid records - entirely invented, repeatable and safe to run. Use this whenever the user wants seed data, sample data, fake or mock records, a populated dev database, demo accounts, test fixtures or factories, or believable content for screenshots, or says the app looks empty or a bug only shows up with real data, even if they only say "fill the database with something".
license: MIT
metadata:
  collection: stark-skills
  author: amin (github.com/iamaminmajid, aminmajid.com)
  version: "0.1.0"
---

# Stark Seed

Default seed data is ten users called John Doe, all active, all created today. Everything looks fine with it, and then real data breaks the app. The goal is a small set of invented records in which **every case the app can meet exists, has a name, and is checked for**.

Coverage comes from a list, not from volume. A thousand random invoices can still miss the one that is overdue, partly refunded and written by someone who has left.

## Hard rule: everything is invented

Every value comes from code. Don't read, copy, sample, export or "lightly anonymize" production data, and don't connect to production to look at its data. Learn the cases from the schema, the code and the user. If the user asks for masked production data, say that this skill doesn't cover it.

## Scope

Covers seed scripts, demo data, and test factories. Not covered: millions of rows for load testing, writing migrations, reference data the app needs in production (countries, permissions, plans), which belongs in migrations, and mocking external APIs.

## Workflow

1. **Read the schema and the code.** Tables, constraints, enums, triggers, ORM hooks, existing seeds or factories, and the rules that live only in application code, such as "an invoice can't be paid before it's sent".
2. **Write the case list.** Read `references/coverage.md` and go through all its sources. This is the main work. Don't start generating before it exists.
3. **Show the list to the user** in a short table, and ask which situation has caused a bug before and isn't on it. Ask at most two other questions, each with its default: who uses this data, and which screens matter most.
4. **Build it.** Read `references/generating.md` for the generator and `references/loading.md` for the safety check and inserting. Create the listed cases by hand, then add a modest amount of ordinary data around them.
5. **Check the coverage** with the automatic check and the case queries. Fix each gap, or record why it can't happen.
6. **Run it twice.** A seed that has only run once isn't finished.
7. **Summarize:** how to run it, the logins, the cases with the name of each record, and any gaps left on purpose.

Extend an existing seed setup instead of adding a second one.

## Modes

| Mode | For | Size | Dates |
|---|---|---|---|
| **Dev** | Daily work | Every case once, plus enough to fill two or three pages of the main lists | Relative to today |
| **Demo** | Sales, screenshots | One believable company, with the odd cases in a second one | Relative to today |
| **Test** | Automated tests | The fewest rows a test needs, built by that test | Fixed |

Usually that is dozens to a few hundred rows per table. If the seed takes more than a few seconds, it's too big for daily use.

Don't use one big shared seed for tests. Each test should create what it needs, or changing the seed breaks unrelated tests.

## Rules

### Coverage
- **Every enum value, both booleans, every optional field empty and filled.**
- **Every relation with none, one and several** children.
- **Every list** empty, with one item, exactly one page, and one more than a page.
- **Every role,** plus one person with different roles in two places.
- **Computed states** that no column shows: overdue, trial ending, over quota.
- **Contradictory but valid:** cancelled yet still active until month end, deleted but still referenced.
- **Text that hurts:** one letter, the maximum length, one very long word, umlauts, `O'Brien`, right-to-left, emoji, `<b>`.
- **At least two tenants** with similar data, so that leaks are visible.
- **Assign cases on purpose.** Never rely on randomness to produce a rare one.
- **Name each record after its case,** so people can find it.

### Consistency
- **Events happen in order:** created, sent, paid. Nobody acts before they joined or after they left.
- **Totals are computed** from their lines, never generated separately.
- **State matches history.** A paid invoice has a payment. A cancelled subscription has an end date.
- **Children stay in their parent's tenant.** A random foreign key from the whole table creates cross-tenant data that the app could never produce.
- **Details fit together:** city with postcode and country, currency with country, email with name.
- **Reuse the app's own functions** for hashes, slugs, totals and search fields, so that seeded rows can't differ from real ones. Check first that those functions have no side effects.

### Repeatable
- Same seed, same data. Pass one seed and one "now" through everything. Never call `Math.random()`, `Date.now()` or `new Date()` in a generator.
- Derive each record from its own key, not from one shared random stream. Otherwise adding a single field changes every record after it.
- Use stable IDs, so links, tests and screenshots keep working.
- Running it again changes nothing. No duplicates and no errors.
- Pin the generator library. Its output can change between versions, even with the same seed.

### Safe
- **Refuse by default.** Run only if the database is explicitly named, isn't production, and is either empty or was created by this seed. `NODE_ENV` alone isn't enough, and neither is "localhost", which may be a tunnel to production.
- **Nothing leaves the machine.** Turn off email, SMS, payments, webhooks, analytics and search indexing while seeding. ORM hooks and database triggers can start them.
- **Only addresses that can't belong to anyone:** `example.com` emails, fictional phone ranges, documentation IPs. Faker's normal `email()` returns real gmail.com, yahoo.com and hotmail.com addresses.
- **Known logins exist only in seeded databases.** Never add a default admin to a migration or to production.
- **No insults or real people.** Read through demo data before showing it to a customer.

## Checks

Run these after seeding. Most belong in an automated test.

- [ ] Running it twice gives the same row counts and the same values
- [ ] A normal insert through the app works afterwards (ID sequences are correct)
- [ ] The coverage check reports no unexplained gaps
- [ ] Every query in the case list finds a record
- [ ] Totals equal the sum of their lines
- [ ] No child points to another tenant, and no event precedes its cause
- [ ] No email or phone number outside the reserved ranges
- [ ] It refuses to run against a database that already holds other data
- [ ] The main screens open with no errors, including the empty account

## Reference files

| File | Read when |
|---|---|
| `references/coverage.md` | First, to build the case list, and at the end to check it |
| `references/generating.md` | Writing generators: stable values, uneven amounts, dates, reserved addresses, Faker traps |
| `references/loading.md` | The safety check, bulk inserts, re-running, sequences, Prisma, Drizzle |
