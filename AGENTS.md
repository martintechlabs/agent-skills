# AGENTS.md

## What this repo is

This is **not** an application — there's no server, no build, no database. It's a
collection of [Agent Skills](https://agentskills.io/) for Claude Code and other
skill-aware agents: each skill is a directory under `skills/<category>/<skill-name>/`
containing a `SKILL.md` (YAML frontmatter + Markdown instructions) plus optional
`scripts/`, `references/`, and `tests/`. Consumers install skills with
`npx skills add martintechlabs/agent-skills`. Some skills shell out to real CLIs
against whatever repo or account they're pointed at — `github-lockdown` mutates live
GitHub state (branch protection, rulesets, repo settings) via `gh`, `neondb-branch`
creates and recreates real Neon branches via the REST API, and `consult-codex`,
`codex-review`, and `shipit` invoke the `codex` CLI. Treat those as
live-system tooling, not sandboxed scripts.

## Operating mode

Every skill in this repo was built through the superpowers workflow: brainstorm → spec
→ plan → implement. `docs/superpowers/specs/YYYY-MM-DD-<skill>-design.md` and
`docs/superpowers/plans/YYYY-MM-DD-<skill>.md` exist in pairs for every skill here —
that's not incidental, it's how work happens in this repo. A new skill or a
non-trivial change to an existing one gets a spec + plan before implementation, same
as everywhere else superpowers is used.

Skills here get validated against **real repos** before being considered done, not
just unit-tested in isolation. `BACKLOG.md` exists specifically to hold non-blocking
findings surfaced during that real-repo validation — deliberately deferred rather than
scope-creeping the PR that found them. If you validate a skill live and find a
tangential issue, prefer adding it to `BACKLOG.md` over pulling it into your current
change.

## Autonomy policy

Safe to do without asking:
- Add, edit, or fix a skill's `SKILL.md`, `scripts/`, or `references/`.
- Run a skill's own test suite (`tests/run.sh` — fake `gh`, no network).
- `bash -n` syntax-check any shell script before running it live.
- `--dry-run` invocations of any skill script — `github-lockdown`'s `lockdown.sh`
  ships one; use it first, always.
- Read-only exploration of a target repo (e.g. `gh issue list`, `gh pr view`).

Needs explicit confirmation first:
- Any live invocation of `github-lockdown` against a real repo, which changes branch
  protection, rulesets, and repo settings — dry-run it first, show the human what it
  would do, then proceed.
- Running `neondb-branch`'s provisioning against a real Neon project. It has no
  `--dry-run`, and re-running it recreates the workspace branch and discards whatever
  data was in the old one — confirm the target project and branch with the human first.
- Merging a PR in this repo (`gh pr merge`) — even one you authored yourself. Treat
  "let's ship this" as "push it and get it PR-ready," not "merge it," unless merging
  is named explicitly.
- Deleting branches, closing issues, or force-pushing on any repo other than a
  disposable local worktree you created for testing.
- Widening what an unattended coding-agent subprocess is allowed to run
  (`--dangerously-skip-permissions`, broad `--allowedTools` grants) — this changes the
  security posture of whatever's invoking it; confirm the scope with the human first.

## Decision rules

- Ambiguous or creative work (new skill design, a behavior change to an existing
  skill's control flow) gets a clarifying question or a brainstorm/spec pass before
  code — don't jump straight to implementation on a fuzzy ask.
- When a live validation run surfaces a real bug in a skill's script (not the thing
  you were testing), fix it at the root rather than working around it in the test —
  this repo's own tooling is fair game to fix, same as application code would be.
- When you find yourself repeatedly re-deriving the same workaround during a live
  test (an env var, a permission flag, a CLI quirk), that's a signal the skill's
  `SKILL.md` or a reference doc is missing it — document it, don't just remember it.

## Subagent policy

Skills here are largely independent of each other (different directories, no shared
runtime state). That makes parallel dispatch a good fit:
- Auditing, reviewing, or testing multiple skills → one subagent per skill, dispatched
  in a single batch (see `CTO-PROMPT.md` for the pattern this repo already uses to run
  CTO-toolkit skills concurrently against a target repo).

Skip subagents for: editing a single `SKILL.md` section, a one-line script fix, or
tightly-coupled debugging of a live failing run (you need the full trace in your own
context, not summarized back from a subagent).

## Validation strategy

One repo-wide check: `bash scripts/check-frontmatter.sh` parses every `SKILL.md`
frontmatter as YAML and checks that `name` and `description` exist and that `name`
matches the directory. CI runs it on every PR (`.github/workflows/validate.yml`).
`npx skills` skips a skill whose frontmatter does not parse and reports only "Failed
to update". So a `description` that contains `: ` or quotes must use a block scalar
(`description: >-`). Otherwise, each skill validates independently:

```bash
bash skills/<category>/<skill-name>/tests/run.sh
```

Present on `github-lockdown` (a plain-bash suite against `fake-gh` fixtures in the
skill's `tests/` dir), `design-md` (a bash contract check plus a `node --test`
suite) and `create-verify-skill` (plain bash against temp git repos; it starts short-lived
`sleep` process trees and binds a loopback port, and kills only what it started). None
makes network calls or touches real GitHub state. A test result line looks like
`ok   <description>`; grep for `not ok` to find failures.

`neondb-branch` is the one exception to "no network": its script is TypeScript, not
bash, so its `run.sh` bootstraps a throwaway harness (vitest + `@electric-sql/pglite` +
typescript) in a temp dir outside this repo, typechecks with `tsc --noEmit`, and runs
vitest there. It still needs no Neon credentials and no live database — the control
plane is faked and the SQL runs in-process against PGlite.

Before trusting a fixture-based test result for anything that touches `gh` output
shape: verify the fixture matches what real `gh` actually returns (field names,
casing) — a fixture drifting from reality is exactly how a real bug (case-sensitive
`state` comparison, real `gh` returns `"OPEN"`/`"CLOSED"` uppercase) can pass 41/41
tests while being broken in production. When in doubt, spot-check the real `gh`
command's JSON output shape, not just the fixture's.

For a skill whose whole job is mutating live GitHub state, the test suite is
necessary but not sufficient — a live `--dry-run` (or, with explicit confirmation, a
live run against a disposable sandbox repo) is what actually validates it end-to-end.

## Tooling

No package manager in the JS sense — nothing here is an npm package. `.tool-versions`
pins the Node version used by `design-md`'s `node --test` suite and by the
`npx @google/design.md` lint it shells out to; skills whose *target* repos need Node
at runtime get it from the same pin. The rest of this repo is bash
(`skills/**/*.sh`) plus the occasional CLI dependency a skill shells out to (`gh`,
`jq`, `codex`, `git`).

External CLI auth a live run needs, verified before you rely on it working:
- `gh auth status` must be green for anything touching GitHub.
- `codex` needs its own auth; if it's a ChatGPT-plan login rather than an API key, a
  given model may not be available — check `~/.codex/models_cache.json` for what's
  actually supported under the current auth rather than assuming a default works.
- `neondb-branch` needs `NEON_API_KEY`, `NEON_PROJECT_ID`, and `NEON_PARENT_BRANCH`
  in the target repo's environment. It uses Node's built-in fetch, not `neonctl`.

## Environment variables

No `.env` files in this repo — it doesn't run a service, and nothing here reads an
environment variable of its own. The variables skills care about belong to the *target*
repo: `neondb-branch` reads `NEON_API_KEY`/`NEON_PROJECT_ID`/`NEON_PARENT_BRANCH` and
resolves workspace identity from Orca, `WORKSPACE_NAME`, or the current git
branch. That precedence chain lives in its `SKILL.md`, not here.

## Implementation guidelines

- New skill: `skills/<category>/<skill-name>/SKILL.md`, `<skill-name>` matching the
  frontmatter `name` exactly. Pick a category matching an existing
  `skills.sh.json` grouping, or add a new grouping if none fit — folder and grouping
  must agree (nothing enforces this automatically; see README's "Repository layout").
- Frontmatter: `name` and `description` required, `metadata.author` +
  `metadata.version` expected. **Bump `metadata.version` in the same change that ships
  a meaningful fix or feature to that skill — not as a follow-up.** Follow this repo's
  existing semver-ish convention (patch for small fixes, minor for new capabilities;
  `weekly-risk-review` is at 1.2.0, `codebase-audit` at 0.2.0 after iterating). If a
  version-carrying PR already merged without the bump (branch protection can force
  this if it's caught late), a small immediate follow-up PR is the fallback — not a
  reason to skip the bump.
- `description` is what triggers the skill — lead with what it does, then the
  concrete situations/phrasings that should activate it, and when to prefer a
  different skill instead if there's overlap.
- Supporting material a skill only sometimes needs (long tables, vendored prompts/
  schemas, example configs) goes in `references/`, loaded on demand — keep `SKILL.md`
  itself to the day-to-day procedure.
- Scripts that manage state via hidden markers (e.g. namespaced HTML comments in
  issue bodies) should keep that marker-parsing narrowly anchored — a loose regex
  matching human-readable prose elsewhere in the same body is a real bug class in
  this repo's history, not a hypothetical.
- Bookkeeping comments a skill posts to a GitHub thread (lock markers, dedup markers)
  should carry a human-readable line, not just a hidden HTML comment — a comment that
  renders as blank "No description provided" reads as broken even when it's working
  as designed.

## Review checklist

Before considering a skill change done:
- [ ] `metadata.version` bumped for the skill(s) changed.
- [ ] `tests/run.sh` passes (0 `not ok` lines) if the skill has one.
- [ ] New skill: added to `skills.sh.json`'s matching grouping *and* README's
      "Available skills" table.
- [ ] Any script change that touches `gh`/`codex` invocation shape re-verified with
      `--dry-run` before considering it live-ready.
- [ ] If validated live against a real/sandbox repo: temporary branches, worktrees,
      and test issues/PRs cleaned up (or explicitly left for the human to review).

## References

- `README.md` — full skill-authoring walkthrough ("Adding a new skill"), category
  list, repository layout. Don't duplicate it here; it's the source of truth for the
  mechanics.
- `skills.sh.json` — category groupings/ordering for the skills.sh listing page.
- `docs/superpowers/specs/` + `docs/superpowers/plans/` — design history per skill,
  one pair per skill, useful context before changing one you didn't build.
- `BACKLOG.md` — deliberately-deferred findings from real-repo validation.
- `CTO-PROMPT.md` — the reference pattern for running multiple skills as parallel
  subagents against a target repo.
