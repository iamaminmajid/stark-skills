# <img src="assets/logo.svg" alt="" width="44" height="51" align="absmiddle"> Stark Skills

Single-purpose engineering skills for AI coding agents, written to the open [Agent Skills](https://agentskills.io) standard (`SKILL.md`). They work in Claude Code, Codex, Cursor, GitHub Copilot, Gemini CLI, OpenCode and other agents that support the format.

Each skill does one thing and only loads when the task needs it, so installing all of them costs almost nothing in context.

## Skills

| Skill | What it does |
|---|---|
| [`stark-api`](skills/stark-api/SKILL.md) | Build or review API endpoints that survive retries, concurrency, partial failures and bad input: idempotency, race conditions, transactions and outbox, outbound call resilience, error model, pagination, rate limiting, observability, failure-case tests. |
| [`stark-authz`](skills/stark-authz/SKILL.md) | Design, build or review roles and permissions: scoped RBAC, tenant isolation, fast permission checks, query-level filtering, safe caching and revocation, privilege escalation, edge cases, denial tests. Includes Prisma, Drizzle and TypeORM patterns. |
| [`stark-jobs`](skills/stark-jobs/SKILL.md) | Build, review or debug queues, workers and cron: duplicates, crashes, leases, retries, deploys, daylight saving, missed runs and silent failures. Includes a tested Postgres queue and the traps in BullMQ and pg-boss. |
| [`stark-seed`](skills/stark-seed/SKILL.md) | Generate dummy data that covers every case the app can be in: all states, roles, empty and full lists, odd text and edge dates, with an automatic check for gaps. Repeatable, safe to run, and entirely invented. |

Planned: observability, RAG, LLM integrations, database migrations, authentication (each as its own skill).

## Install

### Any agent

```bash
npx skills add iamaminmajid/stark-skills
```

It asks which skills to install and for which agents. For a single skill, add its name:

```bash
npx skills add iamaminmajid/stark-skills --skill stark-api
```

### Claude Code plugin

```
/plugin marketplace add iamaminmajid/stark-skills
/plugin install stark-skills@stark-skills
```

### Manually

Download this repository and copy the folders you want from `skills/` into your agent's skills directory, keeping the folder names.

| Agent | Project | Personal |
|---|---|---|
| Claude Code | `.claude/skills/` | `~/.claude/skills/` |
| Codex, Cursor, Gemini CLI, OpenCode | `.agents/skills/` | `~/.agents/skills/` |
| GitHub Copilot | `.github/skills/` | `~/.copilot/skills/` |

Agent support and paths change; check your tool's docs if a skill isn't picked up.

## Adding a skill

1. Create `skills/stark-<name>/SKILL.md`. The folder name and the `name` field must match (spec rule), and every skill uses the `stark-` prefix so it stays recognisable when installed on its own.
2. Frontmatter: `name`, `description` (what it does and when to use it, max 1024 chars), and `metadata` with `collection: stark-skills` and a `version`. Avoid agent-specific fields so the skill stays portable.
3. Keep `SKILL.md` under 500 lines and put detail in `references/`, linked with relative paths.
4. Validate: `skills-ref validate skills/stark-<name>`.
5. Add it to the table above.

## Author

Built by amin: [aminmajid.com](https://aminmajid.com) · GitHub [@iamaminmajid](https://github.com/iamaminmajid)

This is an independent project. It is not affiliated with Stark, the accessibility company.

## License

[MIT](LICENSE)
