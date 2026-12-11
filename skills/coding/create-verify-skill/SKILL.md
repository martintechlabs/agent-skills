---
name: create-verify-skill
description: >-
  Write and prove a project-local `verify` skill for the app repo you are in, so any agent
  can launch the app, drive it the way a user does, capture evidence, and stop only what it
  started. Interviews the repo, writes `.agents/skills/verify/` (SKILL.md, executable
  launch/doctor/cleanup scripts, a feature map with a smoke journey), links it for Claude
  Code, checks its structure, then runs it once end to end. Built for parallel Orca
  workspaces: each worktree gets its own port, database and process record. Use when asked
  to "create a verify skill", "make this app verifiable by agents", "set up a way for agents
  to drive the app", "add app verification to this repo", or "/create-verify-skill". Not
  for a repo that already has a verify skill (this skill stops), and not for running one
  (use that repo's own `verify` skill).
metadata:
  author: stephen-martin
  version: "0.1.0"
---

# Create a verify skill

You are in an app repo that has no scripted way for an agent to prove a change works in the
running app. Write one: a project-local skill named `verify` that another agent will read
**cold**, mid-task, with no setup conversation. Every line must be grounded in this repo:
real commands, ports, routes, selectors, seed users. No placeholders.

Then prove it by running it once, end to end. A skill that never ran is a draft.

The main environment is Orca: several workspaces (git worktrees) of one repo run on the same
machine at once, driven by Claude Code or Codex. A plain laptop checkout must work too.

Adapted from pstack's `create-verification-skill`
(github.com/cursor/plugins/tree/main/pstack, MIT, Lauren Tan).

In the commands below, `SKILL_DIR` is this skill's folder (the one holding this file):
`SKILL_DIR=<path to create-verify-skill>`. Files in it that you will use:

- `scripts/check.sh`: checks the structure of the skill you write.
- `references/verify-lib.sh`: process tracking. Copy it unchanged into the new skill.
- `references/process-tracking.md`: how `launch`, `doctor` and `cleanup` use that lib.
- `references/feature-map-example/`: a worked feature map for an invented app.

## What you write

```
.agents/skills/verify/
├── SKILL.md
├── scripts/
│   ├── launch        # executable
│   ├── doctor        # executable
│   ├── cleanup       # executable
│   └── lib.sh        # copy of references/verify-lib.sh
└── features/
    ├── README.md     # holds the line "Smoke journey: <name>"
    └── <name>.md     # 3-5 files, <name> matches ^[a-z0-9-]+$
.claude/skills/verify -> ../../.agents/skills/verify
```

- `.agents/skills/verify/` is the real folder, so Codex and other agents read it.
- Create the relative symlink only when the repo already uses Claude Code (`CLAUDE.md` or a
  `.claude/` folder at the root): `mkdir -p .claude/skills && ln -s ../../.agents/skills/verify .claude/skills/verify`.
- Nothing under `.agents/skills/verify/` may be gitignored: another workspace would never get it.
- Change nothing else in the repo. No product code, no dependency, no lockfile.

## Procedure

### 1. Preflight

- Work from the repo root: `cd "$(git rev-parse --show-toplevel)"`.
- **Stop** if `.agents/skills/verify/SKILL.md` or `.claude/skills/verify/SKILL.md` exists.
  Report its path. Do not overwrite or merge; updating an existing verify skill is not this
  skill's job.
- Note the branch and `git status`. You write files; you never commit or push.
- Make the evidence folder and keep `.progress/` out of git, locally:

  ```bash
  export VERIFY_EVIDENCE_DIR=.progress/verify/create
  mkdir -p "$VERIFY_EVIDENCE_DIR"
  git check-ignore -q .progress/ || echo '.progress/' >> "$(git rev-parse --git-path info/exclude)"
  ```

### 2. Interview the repo, not the user

Answer each question from the code: README, package scripts, Makefile, Procfile, compose
files, `.env.example`, CI workflows, test config, routes, commands, docs. Use a read-only
subagent for the broad sweep when you have one. Ask the user only what the repo cannot
answer.

- **Surface:** what does a user touch? Web UI, API, CLI or TUI, desktop app. If several,
  pick the primary one and name the others.
- **Run:** the repo's own dev or start command, how it takes a port, and how it loads its
  environment (a loader script, `node --env-file`, the framework).
- **Environment:** the variable names the app needs to start and to sign in, from
  `.env.example` and its config loader. Check each is set without printing a value:
  `for v in NAME_A NAME_B; do test -n "${!v:-}" || echo "missing: $v"; done`, and list the
  keys an env file sets with `grep -E '^[A-Za-z_][A-Za-z0-9_]*=.' .env.local | sed 's/=.*//'`.
  In Orca, secrets set for a repo reach the sessions Orca opens in that repo's workspace. A
  session started from another workspace does not get them: run this skill from a session
  opened in the target workspace.
- **Data:** migrations and seed. Where the database lives: a hosted per-workspace branch (for example `neondb-branch`), a local
  server shared by every worktree, SQLite in a data folder, or none.
- **Sign-in account:** the user a drive signs in as, and the variable that holds its
  password. When the seed creates no user, find the repo's own account-creation command and
  whether it runs without a terminal (flags, or a password piped on stdin). The password
  always comes from a variable the human names and sets; never invent one. If the repo has
  no such variable yet, that is a question for the human (step 3).
- **Drive:** an existing harness first (Playwright or Cypress specs, an `expect` script, a
  curl-able API, a debug port). Otherwise a browser for web and Electron, a `tmux` session
  for a CLI or TUI, plain HTTP for a service.
- **Observe:** screenshots, terminal captures, response bodies, logs, exit codes, rows.
- **Isolate:** can two instances run side by side? Check ports, database, data folders,
  browser profiles, caches, and auth callbacks pinned to one host or port.
- **Danger:** actions a driving agent must never take (send real email, charge a card, call
  a paid API, start a production job).

### 3. Check the base

Start the app the way the repo documents it, in the background, recorded so you can stop
exactly what you started:

```bash
. "$SKILL_DIR/references/verify-lib.sh"
PORT="$(verify_port)"
<the repo's start command, on $PORT> > "$VERIFY_EVIDENCE_DIR/base.log" 2>&1 &
verify_record $! "$PORT"
# probe it (curl), read base.log, then:
verify_stop
```

If it does not build, start, or reach a usable state, **stop**: report the exact error and
the smallest change that would fix it. Do not change product code to get past it, and never
make up a secret, a token or a password to get past a missing one.

If this workspace has no database yet and making one is external or costly (a
`neondb-branch` provision, a cloud resource), **ask the human first**, naming the exact
command and target. `neondb-branch` provisioning deletes and rebuilds the workspace branch.

**Stop** means: write nothing under `.agents/skills/verify/`, give step 7's blocked report,
and end. Blockers that only the human can clear: a missing secret, a sign-in account with no
password variable, a database that needs provisioning, a product bug.

### 4. Write the skill

Follow [The generated skill](#the-generated-skill) below, the shapes in
`references/process-tracking.md`, and the worked map in `references/feature-map-example/`.
Copy `references/verify-lib.sh` unchanged to `.agents/skills/verify/scripts/lib.sh`. Make
`launch`, `doctor` and `cleanup` executable. Create the symlink when the rule above says so.

### 5. Check the structure

```bash
bash "$SKILL_DIR/scripts/check.sh" "$(git rev-parse --show-toplevel)"
```

Fix the skill until no line starts with `not ok`. `check.sh` checks structure only. Whether
the commands work is what step 6 proves.

### 6. Prove it

```bash
.agents/skills/verify/scripts/launch     # a server keeps running: start it in the background
.agents/skills/verify/scripts/doctor     # poll until it exits 0; a first compile can take minutes
# drive the smoke journey exactly as features/<smoke>.md says, saving evidence
.agents/skills/verify/scripts/cleanup
```

- Run a server's `launch` in the background: the Bash tool's background mode in Claude Code,
  or `nohup .agents/skills/verify/scripts/launch > "$VERIFY_EVIDENCE_DIR/launch.log" 2>&1 &`.
- Drive with what the feature file says, as a cold agent would. Do not use knowledge the
  file does not hold; if you needed it, the file is missing it.
- After `cleanup`, confirm all three: the evidence files still exist; the record is gone
  (`bash -c '. .agents/skills/verify/scripts/lib.sh; ! verify_running'`); the port no
  longer answers.
- After every failed attempt, run `cleanup` first, then fix the **skill** and try again.
  After 3 failed attempts, stop and report what blocks it.
- A journey that fails because the app itself is broken is a finding. Report it; never
  weaken the journey to make it pass.

### 7. Report

**Blocked:** what blocks, the exact human step that clears it, and the interview answers from
step 2 (surface, run, environment names, data, account, drive, isolation, danger), so the
next run starts from them. Save the same text to `$VERIFY_EVIDENCE_DIR/blocked.md`.

**Proved:**

- The files you wrote.
- The proof: each evidence file's path, `doctor`'s result, `cleanup`'s result.
- What stays unproven: the agent or environment you did not run in (Codex, a laptop
  checkout), entry points the map lists as unreachable, and any setup step your environment
  did that the real one will not.
- Data the seed lacks for a journey.
- If the drive needed long inline scripts, suggest a small control CLI that the skill calls
  instead: fewer tokens and repeatable runs.
- Next step for the human: review and commit `.agents/skills/verify/` and the link. Suggest
  one line in `AGENTS.md` or `CLAUDE.md`: "To prove a change in the running app, use the
  `verify` skill."

## The generated skill

### `SKILL.md`

- Frontmatter: `name: verify`; a `description` that names the app, the surface, and when to
  use it ("prove a change to a page, form or API works in the running app"). Use a `>-`
  block scalar when the text has `: ` or quotes.
- A short preamble: the surface; the sign-in user and the variable that holds its password
  (never the value); whether two workspaces can run side by side; the danger list.
- These H2s, in this order: `Launch`, `Doctor`, `Drive`, `Evidence`, `Cleanup`, then
  `Helpers` (it lists `scripts/lib.sh` and any other helper, with its invocation).

### Launch (`scripts/launch`)

- Starts from the workspace as the repo's own setup leaves it and reaches a **usable**
  state with the repo's own commands, migrations and seed included. Usable means the smoke
  journey can start: the seed user exists and a database-backed page answers. A port that
  answers is not enough.
- Either exits 0 (a CLI or TUI: build once; each drive gets its own `tmux` session) or
  keeps running as the server, with `exec` so the recorded pid is the top of the server's
  process tree. When the repo's dev script chains steps (`db:sync && build && next dev`),
  run the steps in `launch` and `exec` only the last one.
- Loads the environment the way the repo does (its loader script, `node --env-file`, the
  framework). Never `source` a `.env` file in bash: bash expands `$` inside values, and
  `set -a` exports every secret to the server.
- When the seed creates no sign-in user, creating that user with the repo's own command is
  part of the seed: run it only when the user is missing, with the password from the
  variable the human named. Refuse, naming the variable, when it is not set.
- Refuses while `verify_running` says the last launch still runs: "run scripts/cleanup first".
- Port from `verify_port`, never hardcoded. An app that only works on one port sets
  `VERIFY_PORT`, says so in Gotchas, and refuses when another process holds that port.
- Records with `verify_record "$$" "$PORT"` just before `exec`.
- Database, this workspace's own only:
  - **Never provisions or resets.** It uses what the workspace setup made and refuses with
    the command that makes it when it is missing. No provisioning, no `migrate reset`, no
    drop, nothing that discards data.
  - Applies only the migrations the database lacks; seeds only when the sign-in user is missing.
  - Reads the database through the repo's own client (its driver or ORM, run with `node`
    behind its env loader), shipped as a read-only helper such as `scripts/sql`. `psql`
    may not be installed.
  - A local server shared by every worktree: never start it (a compose Postgres must
    already be up; refuse with the command that starts it). Use a database named
    `verify_db_name <app>` on it, created once when missing. `cleanup` never drops it; the
    skill shows the one command that does.
  - Only a shared or production database, with no per-workspace option: refuse, and say so
    in the preamble.

### Doctor (`scripts/doctor`)

- Read-only and quick: a few seconds. Exit 0 when the instance is worth driving.
  Otherwise print **one line to stdout** that says why not, and exit non-zero.
- Checks, as they apply: the recorded process runs (`verify_running`); its port answers; a
  database-backed probe answers (for example a protected page redirects to sign-in rather
  than erroring); the smoke journey's precondition exists (the sign-in user).
- Safe to poll until it passes.

### Drive

- The canonical recipe in each feature file is runnable by a cold agent: a script using the
  repo's own Playwright when it has one, or exact `curl` or `tmux` commands. Say that an
  available browser tool (Playwright MCP, agent-browser) may follow the same path with the
  same handles.
- A repo's Playwright config may not fit a drive against the dev server: a `channel` such as
  `chrome` that is not installed, or fixtures that build and serve their own copy. Then
  import the library directly (`chromium.launch()` from `playwright` or `@playwright/test`),
  which uses the browser in `~/.cache/ms-playwright`.
- Stable handles only: ARIA roles and accessible names, `data-*` attributes, route paths,
  prompt strings. Never coordinates, tab order, child indexes or generated class names.
- Use the real user path. Never test-only endpoints, internal setters, or direct writes to
  storage to create the state under test. Arranging a precondition (a seed row, a flag) is
  fine; creating the behavior under test that way is not.

### Evidence

- All proof goes in `$VERIFY_EVIDENCE_DIR`. The skill gives the line a run starts with:
  `export VERIFY_EVIDENCE_DIR=.progress/verify/$(date +%Y%m%d-%H%M%S); mkdir -p "$VERIFY_EVIDENCE_DIR"`,
  plus the `info/exclude` line from step 1 so git ignores `.progress/` locally.
- File types: png, jpg, jpeg, gif, webp, md, txt, log. Names start with the feature
  (`sign-in-dashboard.png`, `sign-in.md`).
- The proof standards below, written for this app.

### Cleanup (`scripts/cleanup`)

- `verify_stop`: stops the recorded pid and its descendants, only while the pid still has
  its recorded start time. Never by process name or port owner.
- Never touches `$VERIFY_EVIDENCE_DIR` or the database. Exits 0 when nothing runs. Removes
  any scaffolding `launch` created.

### Feature map

`features/README.md`, shaped like `references/feature-map-example/README.md`:

- `Smoke journey: <name>`: the journey a run proves first, and one of the feature files.
  Pick the shortest journey that proves the app works for a user (often sign-in).
- **Baseline preconditions**, **Driving conventions**, **Proof and skip reporting**, and
  **Features** (one linked line per file).

Each `features/<name>.md`, for the top 3-5 user-facing features found from routes,
commands, menus and docs:

- An H1 and one paragraph on what the user sees.
- Exactly these H2s, in this order:
  1. `Sub-features`: short IDs, one line each.
  2. `How to get to it (user POV)`: every entry point (button, shortcut, route, command).
  3. `Driving it with <harness>` (for example `Driving it with Playwright`): `Preconditions:`,
     then labeled steps that each pair a user action with an exact command and the observable
     result, ending with the end state that proves the feature and the evidence files that
     show it.
  4. `Gotchas`: traps that waste or invalidate a run. When a journey needs data the seed
     lacks, say so here and report that path unreachable; never weaken the journey.

### Isolation

- Two instances can run side by side: per-workspace port and data, as above. Say so in the
  preamble.
- They cannot: say so plainly in the preamble. `launch` and `doctor` refuse to drive an
  instance on the shared resource that this workspace's `launch` did not start. Refusing
  beats corrupting another workspace's session.

## Proof standards

These hold for your own proof in step 6 and go, for this app, into the generated skill.

- Capture the action and the resulting state, not only the final screen.
- Check side effects (a row written, a file created, a message queued) from a second view,
  and record them in a `.md` or `.txt` file.
- Mocks only where a production boundary already isolates an outside system.
- Trust a dry run or test mode only after observing what it skips (files, network, git refs).
- Never report a skipped entry point as verified through a different one. Report an
  unreachable path with the command tried and the missing precondition.
- Never write a password, token, cookie or connection string into evidence. Screenshot a
  login form before the password is typed, or after sign-in.
