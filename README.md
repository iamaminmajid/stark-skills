# <img src="assets/logo.svg" alt="" width="44" height="51" align="absmiddle"> Stark Skills

Single-purpose engineering skills for AI coding agents, written to the open [Agent Skills](https://agentskills.io) standard (`SKILL.md`). They work in Claude Code, Codex, Cursor, GitHub Copilot, Gemini CLI, OpenCode and other agents that support the format.

Each skill does one thing and only loads when the task needs it, so installing all of them costs almost nothing in context.

## Skills

| Skill | What it does |
|---|---|
| [`stark-api`](skills/stark-api/SKILL.md) | Build or review API endpoints that survive retries, concurrency, partial failures and bad input: idempotency, race conditions, transactions and outbox, outbound call resilience, error model, pagination, rate limiting, observability, failure-case tests. |
| [`stark-authz`](skills/stark-authz/SKILL.md) | Design, build or review roles and permissions: scoped RBAC, tenant isolation, fast permission checks, query-level filtering, safe caching and revocation, privilege escalation, edge cases, denial tests. Includes Prisma, Drizzle and TypeORM patterns. |

Planned: authentication, database migrations, LLM/RAG integrations (each as its own skill).

## Install

### Any agent (script)

```bash
git clone https://github.com/iamaminmajid/stark-skills.git
cd stark-skills

./install.sh                          # personal: ~/.claude/skills and ~/.agents/skills
./install.sh --project ~/code/my-app  # one project: .claude/, .agents/ and .github/skills
./install.sh --project . --copy       # copy instead of symlink, to commit into the repo
./install.sh --only stark-api         # just one skill
```

Symlinks mean a `git pull` here updates every place the skills are installed.

### Claude Code (plugin)

```
/plugin marketplace add iamaminmajid/stark-skills
/plugin install stark-skills@stark-skills
```

### Manually

Copy a folder from `skills/` into your agent's skills directory, keeping the folder name.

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

## License

[MIT](LICENSE)
