# Generating values

Examples are TypeScript with `@faker-js/faker` 10. Items marked **[tested]** were reproduced while writing this skill.

## Contents
1. Stable values per record
2. Uneven amounts
3. Dates
4. Values that can't belong to anyone
5. A complete example
6. Traps

## 1. Stable values per record

One shared random stream breaks easily: adding one field shifts every later record **[tested]**. Reseed from each record's own key instead.

```ts
type Ctx = { seed: string; now: Date };

function hash(key: string): Buffer {
  return createHash("sha256").update(key).digest();
}

const f = new Faker({ locale: [de, en] }); // en fills gaps in de

// Values for one record. Finish with it before calling this for another.
function fakerFor(ctx: Ctx, key: string): Faker {
  f.seed(hash(`${ctx.seed}:${key}`).readUInt32BE(0));
  f.setDefaultRefDate(ctx.now);
  return f;
}

// The same key always gives the same UUID
function stableId(ctx: Ctx, key: string): string {
  const h = hash(`${ctx.seed}:id:${key}`).subarray(0, 16);
  h[6] = (h[6]! & 0x0f) | 0x80; // version 8: custom
  h[8] = (h[8]! & 0x3f) | 0x80;
  const s = h.toString("hex");
  return `${s.slice(0, 8)}-${s.slice(8, 12)}-${s.slice(12, 16)}-${s.slice(16, 20)}-${s.slice(20)}`;
}
```

If the app validates UUID versions, set the version it expects.

## 2. Uneven amounts

```ts
// Rank 0 gets `max`, then it falls off quickly. Late ranks get 0.
function skewed(rank: number, max: number, steepness = 1.2): number {
  return Math.floor(max / (rank + 1) ** steepness);
}
```

With `max = 60`: 60, 26, 16, 11, 8 and so on, so one account is busy and most are small. Set the exact counts that matter, such as a full page, by hand. For choices, use `f.helpers.weightedArrayElement` with weights that resemble reality, such as 80% paid, 12% open, 5% overdue, 3% void. Then add any state that chance left out.

## 3. Dates

- **Tests:** a fixed `now`, such as `2027-01-15T10:00:00Z`.
- **Dev and demo:** the start of today. With fixed dates, "last 7 days" charts are empty within a week. Keep offsets fixed ("sent 12 days ago") and let only the anchor move.
- Build dates in causal order, each from the one before it, and never past `now` unless it is a due date or a booking.
- Include the end of a month, 29 February, and a time close to midnight in the user's time zone. Those are where date bugs show.

## 4. Values that can't belong to anyone

| Kind | Use |
|---|---|
| Email, domain | `example.com`, `example.org`, or anything under `.test`, `.example`, `.invalid` |
| US phone | Area code + `555-0100` to `555-0199` |
| German landline | Berlin `030 23125 000` to `999`, Frankfurt `069 90009 000` to `999`, Hamburg `040 66969 000` to `999`, Munich `089 99998 000` to `999` |
| German mobile | `0171 39200 00` to `99`, `0176 040690 00` to `99` |
| IPv4 | `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24` |
| IPv6 | `2001:db8::/32` |
| Cards, IBANs | Only the payment provider's published test values |
| Tax and ID numbers | Values that fail the checksum, or the authority's published examples |
| Images | Local files or generated initials. No external image URLs and no photos of real people |

The German ranges are published by the Bundesnetzagentur for use in media. For other countries, look up the regulator's fictional range. If there is none, leave the number empty.

## 5. A complete example

```ts
type Org = { id: string; name: string; slug: string; created_at: Date };
type User = { id: string; org_id: string; name: string; email: string; phone: string | null; role: string; created_at: Date; left_at: Date | null };
type Invoice = { id: string; org_id: string; created_by: string; status: string; total_cents: number; created_at: Date; paid_at: Date | null };
type Line = { id: string; invoice_id: string; description: string; quantity: number; unit_cents: number };
type Data = { orgs: Org[]; users: User[]; invoices: Invoice[]; lines: Line[] };

const DAY = 86_400_000;
const PAGE = 20; // the app's page size
const ROLES = ["owner", "manager", "staff"];
const STATUSES = ["draft", "open", "paid", "void"];
const EDGE_NAMES = ["Bo", "Seán O'Brien", "مريم الهاشمي", "Zoë 🚀", "<b>Bold</b>", "Wolfeschlegelsteinhausenbergerdorff".repeat(2)];

function generate(ctx: Ctx, { orgs = 4, maxUsers = 25, maxInvoices = 60 } = {}): Data {
  const data: Data = { orgs: [], users: [], invoices: [], lines: [] };
  const between = (from: Date, to: Date, r: number) => new Date(+from + (+to - +from) * r);

  // Organizations after the first few exist for one case each
  const special = [
    { name: "Org With 20 Invoices", invoices: PAGE },
    { name: "Org With 21 Invoices", invoices: PAGE + 1 },
    { name: "Org With 1 Invoice", invoices: 1 },
    { name: "Empty Org", invoices: 0 },
  ];

  for (let o = 0; o < orgs + special.length; o++) {
    const fixed = special[o - orgs];
    const g = fakerFor(ctx, `org:${o}`);
    const org: Org = {
      id: stableId(ctx, `org:${o}`),
      name: fixed?.name ?? g.company.name(),
      slug: `org-${o + 1}`,
      created_at: new Date(+ctx.now - g.number.int({ min: 200, max: 700 }) * DAY),
    };
    data.orgs.push(org);

    const members: User[] = [];
    const userCount = fixed?.invoices === 0 ? 1 : Math.max(ROLES.length + 1, skewed(o, maxUsers));
    for (let u = 0; u < userCount; u++) {
      const key = `org:${o}:user:${u}`;
      const g = fakerFor(ctx, key);
      const edge = o === 0 ? EDGE_NAMES[u - ROLES.length] : undefined;
      members.push({
        id: stableId(ctx, key),
        org_id: org.id,
        name: edge ?? g.person.fullName(),
        email: `${ROLES[u] ?? `user${u + 1}`}@${org.slug}.example.com`, // unique and easy to guess
        phone: g.datatype.boolean(0.7) ? `030 23125 ${String(g.number.int(999)).padStart(3, "0")}` : null,
        role: ROLES[u] ?? "staff",
        // The owner exists from the start, everyone else joins later
        created_at: u === 0 ? org.created_at : between(org.created_at, ctx.now, g.number.float({ max: 0.5 })),
        left_at: u === ROLES.length ? new Date(+ctx.now - 10 * DAY) : null, // one former employee per org
      });
    }
    data.users.push(...members);
    for (let i = 0; i < (fixed?.invoices ?? skewed(o, maxInvoices)); i++) {
      const key = `org:${o}:invoice:${i}`;
      const g = fakerFor(ctx, key);
      // Same org, never the whole table. Invoice 0 belongs to the former employee.
      const author = (i === 0 ? members[ROLES.length] : undefined) ?? g.helpers.arrayElement(members);
      const latest = author.left_at ?? ctx.now;
      // Invoice 1 is open and old, so it shows as overdue
      const created = i === 1 ? between(author.created_at, new Date(+latest - 45 * DAY), 0.9)
        : between(author.created_at, latest, g.number.float({ max: 1 }));
      const status = STATUSES[i] ?? g.helpers.weightedArrayElement([
        { value: "paid", weight: 80 }, { value: "open", weight: 12 },
        { value: "draft", weight: 5 }, { value: "void", weight: 3 },
      ]);
      const id = stableId(ctx, key);
      const lines = Array.from({ length: g.number.int({ min: 1, max: 5 }) }, (_, l): Line => ({
        id: stableId(ctx, `${key}:line:${l}`),
        invoice_id: id,
        description: g.commerce.productName(),
        quantity: g.number.int({ min: 1, max: 20 }),
        unit_cents: i === 4 ? 0 : g.number.int({ min: 100, max: 250_000 }), // invoice 4 is worth zero
      }));
      data.lines.push(...lines);
      data.invoices.push({
        id, org_id: org.id, created_by: author.id, status,
        total_cents: lines.reduce((sum, x) => sum + x.quantity * x.unit_cents, 0),
        created_at: created,
        paid_at: status === "paid" ? between(created, ctx.now, g.number.float({ max: 1 })) : null,
      });
    }
  }
  return data;
}
```

The cases are assigned by hand: `STATUSES[i]`, `ROLES[u]`, the special organizations, the former employee, the overdue and the zero invoice. Randomness only fills in the ordinary data around them.

## 6. Traps

- **`faker.internet.email()` returns real providers [tested].** In 1,000 calls, every address was at gmail.com, yahoo.com or hotmail.com. Build addresses yourself or use `exampleEmail()`.
- **`faker.phone.number()`, `internet.url()` and `internet.ip()`** can return values that belong to someone. `faker.image.url()` points to an outside service.
- **A seed doesn't fix dates [tested].** `date.past()` and similar count from the current time unless `setDefaultRefDate` is set.
- **Random isn't unique [tested].** 50,000 generated emails included 161 duplicates. Put the index in anything that must be unique.
- **Hashing every password** makes seeding crawl. Hash one known dev password once and reuse it, in seeded databases only.
- **Sets and unordered queries** can change the order between runs. Sort before choosing from them.
- **Money** is integer minor units, or a decimal string. Never a float.
