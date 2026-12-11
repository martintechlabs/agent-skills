# create-verify-skill — Design

**Date:** 2026-12-10
**Category:** `coding`
**Status:** Approved

## Purpose

An agent cannot prove that a change works in the real app unless the repo gives it a
scripted way to launch the app, drive it as a user does, see the result, and stop what it
started. Most repos have none, so every agent writes throwaway click-through scripts or
says "tests pass" and stops there.

`create-verify-skill` runs **inside the app repo that should get this ability**. It
interviews that repo and writes the repo's own project-local `verify` skill: a `SKILL.md`,
three scripts (`launch`, `doctor`, `cleanup`) and a feature map. Then it runs that skill
once, end to end, to prove it works. After that, "verify it in the app" is a step any
agent in that repo can do cold, with no setup conversation.

The main environment is **Orca**: several workspaces (git worktrees) of the same repo run
on one machine at once, driven by Claude Code or Codex. A plain laptop checkout must work
too.

Sources:

- The user's verification-skill prompt (launch/doctor/cleanup contract, evidence
  standards, smoke journey, prove-it-here loop).
- pstack's `create-verification-skill` and `maintain-verification-skill`
  (`github.com/cursor/plugins/tree/main/pstack`, MIT, Lauren Tan). Ideas are adapted;
  the wording is ours. The skill credits pstack in one line.

## Goals

- One invocation in a target repo produces a committed-ready `verify` skill that another
  agent can follow cold. Every line is grounded in that repo: real commands, ports,
  routes, selectors, seed users. No placeholders.
- The generated skill is safe in Orca: parallel workspaces never fight over a port, a
  database or a process, and `cleanup` stops only what `launch` started.
- The generated skill is proved once before handover. A skill that never ran is a draft.
- The output has a fixed structure that a script can check, so a broken or partial skill
  is caught before it is handed over.

## Non-goals

- **No maintenance mode.** Auditing an existing verify skill against an app that has
  changed (pstack's `maintain-verification-skill`) is a follow-up skill. If a verify skill
  already exists, this skill stops and says so. It does not overwrite or merge.
- **No product-code changes.** If the app cannot build, start or reach a usable state as
  checked out, the skill stops and reports the blocker and the smallest change that would
  fix it. It changes only files inside the verify skill's own folder (plus the
  `.claude/skills/verify` symlink).
- **No new dependencies in the target repo.** The generated skill uses what the repo
  already has (its Playwright, its test client, `curl`, `tmux`). It never edits the app's
  `package.json`, lockfile or equivalent.
- **No control CLI.** When drives keep needing long inline scripts, the final report
  suggests building a small control CLI. It does not build one.
- **No commit, push or PR.** The skill writes files and leaves them for the human to
  review and commit.
- **No Software Factory specifics.** No `FACTORY_SANDBOX` branch, no factory contract.

## Anti-goals (a failure even if it "works")

- A journey weakened to pass: dropped assertions, a test-only endpoint, an internal
  setter, a mocked service that production does not mock.
- A `cleanup` that kills by process name, or stops a process from another workspace.
- A `launch` that reaches a shared or production database.
- Evidence that contains a password, token or connection string.
- A skill reported as working that was never run.

## Approaches

1. **Create-only generator from pstack plus the prompt (chosen).** One skill writes the
   verify skill and proves it once. A reference doc shows the safe process-tracking
   pattern; a shipped `check.sh` validates the output's structure. Maintenance comes
   later.
2. **Create plus maintain now, like pstack.** Covers drift from day one, but about
   twice the work. The maintain skill needs an existing verify skill to validate against,
   and approach 1's live run produces exactly that. Better as the next change.
3. **Fill-in script templates.** Ship `launch`/`doctor`/`cleanup` skeletons that the
   agent completes. More uniform, but stack assumptions leak into the templates, and
   unfilled slots become the placeholders the contract forbids.

The user chose approach 1.

## What the skill writes in the target repo

```
.agents/skills/verify/
├── SKILL.md
├── scripts/
│   ├── launch        # executable
│   ├── doctor        # executable
│   └── cleanup       # executable
│   └── (optional helpers, executable, each shown in SKILL.md's Helpers section)
└── features/
    ├── README.md     # first line of substance: "Smoke journey: <name>"
    └── <name>.md     # 3-5 files, <name> matches ^[a-z0-9-]+$
.claude/skills/verify -> ../../.agents/skills/verify   # relative symlink
```

- `.agents/skills/verify/` is the real folder, so Codex and other agentskills.io agents
  read it. The relative symlink makes Claude Code read the same files. This is the
  layout `npx skills` already uses (`~/.claude/skills/<x> -> ../../.agents/skills/<x>`).
- The symlink is always created. (Changed after the live run: a repo with only `AGENTS.md`
  got no link, and a relative link costs nothing.)
- **Existing skill:** if `.agents/skills/verify/SKILL.md` or
  `.claude/skills/verify/SKILL.md` exists, stop and report. No overwrite.
- Nothing under the skill folder may be gitignored: a skill that git ignores never
  reaches another workspace.

## The generated `SKILL.md`

- Frontmatter: `name: verify`, and a `description` that names the app, the surface a user
  touches, and when to use the skill (for example "prove a change to a page, form or API
  works in the running app"). Use a `>-` block scalar when the text has `: ` or quotes.
- Sections, as H2s, in this order: **Launch**, **Doctor**, **Drive**, **Evidence**,
  **Cleanup**, and **Helpers** when the skill ships any helper script.
- A short preamble before Launch: the surface, the seed user to sign in as and where its
  password comes from (the variable name only, never the value), and any action the
  driving agent must never take (for example one that sends real email or charges a
  card).

### Launch (`scripts/launch`)

- Starts from the workspace as the repo's own setup leaves it (dependencies installed per
  the README or setup script) and reaches a **usable** state with the repo's own
  commands, migrations and seed data included. Usable means the smoke journey can start:
  for example the seed user exists and a database-backed page answers. A port that
  answers is not enough.
- Either exits 0 (a CLI or TUI: build once; each drive then runs in its own PTY or
  `tmux` session) or keeps running as the server (`exec` into the server command).
- **Port:** never hardcoded. Use `$VERIFY_PORT` when set, else pick a free port, and
  record it. Exception: an app that only works on one port (an auth callback pinned to
  `localhost:3000`) keeps that port; the skill says so in Gotchas, and `launch` refuses
  when that port is held by a process `launch` did not start.
- **Database:** only the repo's own per-workspace database path (for example a
  `neondb-branch` workspace branch, SQLite in a per-workspace data dir). If the repo
  has only a shared or production database, `launch` refuses and the skill says why.
  - **Never provisions or resets.** `launch` uses the database the workspace's setup
    already made (for example `neondb-branch`'s Orca setup step). When it is missing,
    `launch` refuses with the command that makes it. It never runs a provisioning
    command, a reset (`prisma migrate reset`), a drop, or anything that discards data.
    *(Builder-check call: provisioning can delete and rebuild a hosted branch, so it
    stays a human step.)*
  - **Idempotent migrate and seed.** Apply only the migrations the database lacks; run
    the seed only when its marker (for example the seed user) is missing.
  - **Shared local server.** `launch` never starts shared infrastructure (a
    docker-compose Postgres); it requires it to be up and refuses with the command
    that starts it. When the app reads its database URL from the environment and the
    server is shared by every worktree, `launch` uses a database of this workspace's
    own on that server, named from the worktree folder, and creates it once when
    missing. `cleanup` never drops it, so the next `launch` reuses it; the skill shows
    the one command that drops it. If the app cannot take a per-workspace URL, the
    skill says it is not isolated (see Isolation). *(Builder-check call.)*
- **State:** records the server's pid, that pid's start time and the port in a private
  directory from `git rev-parse --git-path verify-state`. In an Orca worktree that path is
  inside `.git/worktrees/<name>/`, so it is per workspace, never committed, and needs no
  `.gitignore` change. Created mode 700; refuses a symlink.
- A second `launch` while the recorded process still runs refuses and says to run
  `cleanup` first. A record whose process has gone (or whose pid now has a different start
  time) is stale and is replaced.
- If proving the skill needs something external or costly created first (a hosted
  database branch, a cloud resource), the generator stops and asks the human before
  running that command. `launch` itself never creates one (see Database).

### Doctor (`scripts/doctor`)

- Read-only and quick (a few seconds). Exit 0 when the instance is worth driving.
  Otherwise print **one line to stdout** that says why not, and exit non-zero.
- Checks, as they apply: the recorded process is alive and is ours (start time matches),
  the recorded port answers, a database-backed probe answers (for example an anonymous
  request to a protected page redirects to sign-in rather than erroring), and the smoke
  journey's precondition exists (the seed user).
- Safe to poll until it passes after `launch`.

### Drive

- Harness order: the repo's existing harness first (Playwright or Cypress specs, an
  `expect` script, a curl-able API, a debug port). Otherwise a generic recipe: a browser
  for web and Electron apps, a PTY or `tmux` session for CLIs and TUIs, plain HTTP for
  services.
- The canonical recipe in each feature file is something a cold agent can run: a script
  using the repo's own Playwright when it has one, or exact `curl` / `tmux` commands. The
  skill may add that an available browser tool (Playwright MCP, agent-browser) can follow
  the same path with the same handles.
- Stable handles only: ARIA roles and accessible names, `data-*` attributes, route
  paths, prompt strings. Never coordinates, tab order, child indexes or generated class
  names.

### Evidence

- All proof goes in `$VERIFY_EVIDENCE_DIR`. The driving agent sets it once per run; the
  skill gives the line, defaulting to `.progress/verify/<YYYYMMDD-HHMMSS>`, plus the
  one-liner that makes git ignore `.progress/` locally through `info/exclude` when it is
  not already ignored.
- File types: png, jpg, jpeg, gif, webp, md, txt, log. Name files after the feature
  (`sign-in-dashboard.png`, `sign-in.md`).
- Proof standards:
  - Use the real user path; no test-only endpoints, internal setters or direct writes to
    storage to create the state under test.
  - Capture the action and the resulting state, not only the final screen.
  - Check side effects where there are any (a row written, a file created, a message
    queued) and record them in a `.md` or `.txt` file.
  - Mocks stand only where a production boundary already isolates an outside system.
  - A dry run or test mode is trusted only after observing what it skips (files,
    network, git refs).
  - A skipped entry point is never reported as verified through a different path; an
    unreachable path is reported with the command tried and the missing precondition.
- Never write a password, token or connection string into evidence. Take a screenshot of
  a login form before the password is typed or after sign-in.

### Cleanup (`scripts/cleanup`)

- Stops the recorded pid and its descendants, and only while that pid still has the
  recorded start time. Never by process name or port owner.
- Removes the state directory. Never touches `$VERIFY_EVIDENCE_DIR` or the database.
- Exits 0 when there is nothing to stop. Removes any verification scaffolding that
  `launch` created.

### Scripts in general

- `bash`, executable, runnable from any directory inside the repo
  (`cd "$(git rev-parse --show-toplevel)"` first).
- A script may source a helper beside it (for example `scripts/lib.sh` for the shared
  state-directory checks). Each helper is executable or sourced, and shown in the
  Helpers section.
- Portable across Linux and macOS where the two differ (`stat`, `ps -o lstart`): the
  reference doc gives both forms.

## The generated feature map

`features/README.md`:

- A line `Smoke journey: <name>`, naming the journey a run proves first. `<name>` must
  be one of the feature files.
- **Baseline preconditions:** how the app is launched for verification, the seed data
  every journey assumes, the seed user.
- **Driving conventions:** start each journey from the baseline; stable handles only;
  restore seeded data after a journey changes it; never remove evidence.
- **Proof and skip reporting:** the evidence rules above, in one short list.
- **Features:** one line per feature file, linked.

Each `features/<name>.md` (3-5 files, the top user-facing features found from routes,
commands, menus and docs):

- An H1 title and one paragraph on what the user sees.
- Exactly these H2s, in this order:
  1. `Sub-features`: short IDs, one line each.
  2. `How to get to it (user POV)`: every entry point a user has (button, shortcut,
     route, command).
  3. `Driving it with <harness>` (for example `Driving it with Playwright`): starts with
     `Preconditions:`, then labeled steps that each pair a user action with an exact
     command and the observable result. Ends with the observable end state that proves
     the feature works, naming the evidence files.
  4. `Gotchas`: traps that waste or invalidate a run. If a journey needs data the seed
     lacks, say so here; never weaken the journey to pass.

## Isolation (the Orca question)

The interview must answer: **can two instances run side by side?** Check ports, database,
data directories, browser profiles, caches, and auth callbacks pinned to a host or port.

- Yes: per-workspace port (above) and per-workspace data. Say so in the preamble.
- No: the skill says so plainly, and `launch` / `doctor` refuse to drive an instance on
  the shared resource that this workspace's `launch` did not start. Refusing beats
  corrupting another workspace's session.

## The generator's procedure (what `create-verify-skill/SKILL.md` tells the agent)

1. **Preflight.** Inside a git work tree. Stop if a verify skill already exists (see
   above). Note the current branch; the skill does not commit.
2. **Interview the repo, not the user.** Surface, run, drive, observe, isolate, data
   (migrations, seed, seed user), secrets (variable names only), and actions that must
   never be pressed. Use a read-only subagent for the broad sweep when one is available.
   Ask the user only what the repo cannot answer.
3. **Check the base.** Build and start the app as the repo documents it. If it fails,
   stop and report (non-goal: product fixes).
4. **Write the skill**, following the contract above and the worked example in
   `references/`.
5. **Check the structure** with `scripts/check.sh <target-repo-root>` from this skill.
   Fix until it prints no `not ok`.
6. **Prove it.** With `VERIFY_EVIDENCE_DIR` set to the run's `.progress/verify/create-<stamp>` folder (read back from `.progress/verify/current`) for every script
   and that folder made: run `launch` (in the background when it is a server), poll
   `doctor` until it exits 0, drive the smoke journey and capture evidence, run `cleanup`.
   Then confirm the evidence files still exist, the recorded process is gone, and the
   port is free. Run `cleanup` after every failed attempt too. Stop after 3 failed
   attempts and report the blocker.
7. **Report.** Files written; evidence paths from the proof; what stayed unproven (for
   example the laptop path when proved in Orca, or a step a stand-in environment did that
   the real one will not); seed gaps; a control-CLI suggestion when drives were long;
   next step: review and commit.

## Files in this repo

```
skills/coding/create-verify-skill/
├── SKILL.md
├── references/
│   ├── process-tracking.md          # pid + start time, git-path state dir, free port,
│   │                                # descendants, Linux/macOS forms; bash snippets
│   └── feature-map-example/         # our own small example app, not pstack's text
│       ├── README.md
│       └── <two feature files>.md
├── scripts/
│   └── check.sh                     # structural check of a generated verify skill
└── tests/
    └── run.sh                       # builds fixtures in a temp git repo at test time
```

- No committed file named `SKILL.md` outside `skills/<category>/<name>/` (the
  `scripts/tests/run.sh` guard from commit 5a8d0cb fails on one). Test fixtures are
  written to a temp directory when `tests/run.sh` runs.
- `README.md` gets a row in the Coding table; `skills.sh.json` lists the skill in the
  Coding grouping; `metadata.version: "0.1.0"`.

### `scripts/check.sh <repo-root>`

Prints one `ok` / `not ok` line per check and exits non-zero on any `not ok`:

- `.agents/skills/verify/SKILL.md` exists; its frontmatter is closed by `---`, has
  `name: verify` and a non-empty `description` block scalar (`>-`), and parses as YAML
  with `npx yaml@2.9.1` (the repo's own pinned parser). When that cannot run, an `ok`
  line says the parse was skipped.
- H2s `Launch`, `Doctor`, `Drive`, `Evidence`, `Cleanup`, `Helpers` exist in that order.
- `scripts/launch`, `scripts/doctor`, `scripts/cleanup` exist, are executable, and pass
  `bash -n`; `scripts/lib.sh` is an unchanged copy of `references/verify-lib.sh`.
- `features/README.md` has a `Smoke journey: <name>` line and `features/<name>.md`
  exists.
- 3-5 feature files whose names match `^[a-z0-9-]+$`; each has the four H2s in order
  (the third starting `Driving it with `).
- No `TODO`, `TBD` or `FIXME` in the skill's files.
- No file under the skill folder is gitignored (`git check-ignore`).
- `.claude/skills/verify` exists and resolves to `.agents/skills/verify`. The link it
  goes through (`.claude/skills/verify`, or `.claude/skills` when that folder is the
  link) is relative and not gitignored.

## Validation

- `bash skills/coding/create-verify-skill/tests/run.sh`: one good fixture passes; each
  broken variant (missing smoke file, non-executable script, missing or misordered
  section, bad feature name, 2 or 6 feature files, gitignored skill, `TODO`, dangling
  symlink) fails with the matching `not ok`.
- `bash scripts/check-frontmatter.sh` and `bash scripts/tests/run.sh` pass.
- **Live run (required before "done"):** run the skill in a real app repo in an Orca
  workspace, through the full prove loop, with screenshots in that repo's `.progress/`.
  The user names the repo. If the workspace needs anything external provisioned first,
  confirm first. The run is under Claude Code; Codex stays listed as unproven in the
  report unless a Codex run is done too. *(Builder-check call.)* Leave the generated files uncommitted for the user, or clean them up, as the
  user prefers.

## Left to the builder

- Exact wording of both `SKILL.md`s and the reference docs.
- The worked example app in `references/feature-map-example/` (small, invented, a web
  app with sign-in plus one CLI entry point is enough to show both harness styles).
- `doctor`'s exact time budget and probe choice per app type.
- `check.sh` implementation details, within the checks listed.
