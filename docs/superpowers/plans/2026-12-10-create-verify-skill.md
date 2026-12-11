# create-verify-skill Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship `create-verify-skill`, a skill that an agent runs inside an app repo to write and prove that repo's own `verify` skill (launch/doctor/cleanup scripts plus a feature map), safe for parallel Orca workspaces.

**Architecture:** One skill folder under `skills/coding/`. `SKILL.md` holds the generator procedure and the contract for the generated skill. Two pieces are real, tested code rather than prose: `scripts/check.sh` validates a generated skill's structure, and `references/verify-lib.sh` holds the process-tracking functions that a generated skill copies to its own `scripts/lib.sh`. A worked example feature map in `references/` doubles as the good test fixture.

**Tech Stack:** bash (Linux and macOS), git, POSIX tools (`ps`, `pgrep`, `cksum`, `awk`). No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-10-create-verify-skill-design.md`

## Global Constraints

- Skill path `skills/coding/create-verify-skill/`; frontmatter `name: create-verify-skill`, `metadata.author: stephen-martin`, `metadata.version: "0.1.0"`; `description` as a `>-` block scalar.
- Generated skill lives at `.agents/skills/verify/` with `.claude/skills/verify -> ../../.agents/skills/verify` (relative symlink) only when the target root has `CLAUDE.md` or `.claude/`.
- Generated `SKILL.md` frontmatter `name: verify`; H2s in order: `Launch`, `Doctor`, `Drive`, `Evidence`, `Cleanup` (+ `Helpers` when helpers ship).
- Feature files: 3-5, names match `^[a-z0-9-]+$`; H2s exactly, in order: `Sub-features`, `How to get to it (user POV)`, `Driving it with <harness>`, `Gotchas`. `features/README.md` has `Smoke journey: <name>` naming one of them.
- Evidence file types: png, jpg, jpeg, gif, webp, md, txt, log. Evidence dir `$VERIFY_EVIDENCE_DIR`, default `.progress/verify/<YYYYMMDD-HHMMSS>`; proof run uses `.progress/verify/create`.
- State dir: `git rev-parse --git-path verify-state`, mode 700. Cleanup never by process name; never touches evidence or the database.
- No committed file named `SKILL.md` outside `skills/<category>/<name>/` (guard in `scripts/tests/run.sh`). Test fixtures are written to a temp dir at test time.
- Test output lines: `ok   <description>` / `not ok <description>`; runner exits non-zero on any failure.
- pstack credit line: adapted from pstack `create-verification-skill` (github.com/cursor/plugins/tree/main/pstack, MIT, Lauren Tan). Wording is ours; copy no pstack text.

## Review Focus

- A port held by another workspace's server: `verify_port` must skip it, not reuse it. Pinned by test `free port skips a held port` (Task 2).
- A recorded pid that the OS has since given to an unrelated process: `verify_stop` must leave that process alone. Pinned by test `stop spares a pid whose start time changed` (Task 2).
- `cleanup` run twice, or with no state at all: exit 0, no error. Pinned by test `stop with no state exits 0` (Task 2).
- A server that forks children (`next dev`, `pnpm run dev`): children must die with it. Pinned by test `stop kills descendants` (Task 2).
- A worktree folder like `Feature.Login-2` or a 70-character name: database name must be lowercase `[a-z0-9_]`, at most 63 chars. Pinned by test `db name is sanitized and capped` (Task 2).

---

## File Structure

```
skills/coding/create-verify-skill/
├── SKILL.md                              # Task 3: generator procedure + generated-skill contract
├── references/
│   ├── verify-lib.sh                     # Task 2: process-tracking functions, copied into a generated skill
│   ├── process-tracking.md               # Task 3: how launch/doctor/cleanup use verify-lib.sh; Orca isolation
│   └── feature-map-example/              # Task 1: invented app "Tally"; also the good fixture
│       ├── README.md
│       ├── sign-in.md
│       ├── add-expense.md
│       └── export-cli.md
├── scripts/
│   └── check.sh                          # Task 1: structural check of a generated verify skill
└── tests/
    ├── run.sh                            # runs both suites below
    ├── check.test.sh                     # Task 1
    └── verify-lib.test.sh                # Task 2
README.md, skills.sh.json                 # Task 3 (listing)
```

---

### Task 1: `check.sh` and the worked example feature map

**Files:**
- Create: `skills/coding/create-verify-skill/scripts/check.sh` (executable)
- Create: `skills/coding/create-verify-skill/references/feature-map-example/{README.md,sign-in.md,add-expense.md,export-cli.md}`
- Create: `skills/coding/create-verify-skill/tests/run.sh`, `tests/check.test.sh` (executable)

**Interfaces:**
- Produces: `check.sh [repo-root]` (default `.`). Prints one line per check, `ok   <desc>` or `not ok <desc>`; exits 1 if any `not ok`, else 0. Task 3's SKILL.md tells the agent to run it.
- Produces: `tests/run.sh` runs every `tests/*.test.sh`, prints their output, exits non-zero if any fails. Task 2 adds a suite to it by file name alone.

The example app, **Tally**, is invented: a small team expense tracker. Web UI at `http://localhost:$PORT` with sign-in (seed user `demo@tally.test`, password from `$TALLY_SEED_PASSWORD`), an Add expense form, and a `tally export --format csv` CLI. `sign-in` is the smoke journey; `export-cli` uses `Driving it with tmux`, the other two `Driving it with Playwright`. Each file follows the spec's feature-file shape (H1 + paragraph, `Preconditions:`, labeled action → command → observable-result bullets, end state naming evidence files, a seed-gap line in Gotchas for at least one file). README has the `Smoke journey: sign-in` line plus Baseline preconditions, Driving conventions, Proof and skip reporting, Features.

- [ ] **Step 1: Write the failing tests in `tests/check.test.sh`**

A `make_good <dir>` function: `git init -q`, writes `.agents/skills/verify/SKILL.md` (frontmatter `name: verify`, a description, the five H2s), three executable bash scripts (`#!/usr/bin/env bash` + `exit 0`), copies `references/feature-map-example/*` into `features/`, writes `CLAUDE.md`, and creates the `.claude/skills/verify` symlink. Each case runs `check.sh` on a fresh copy and asserts exit code plus one output substring:

| Test name | Mutation | Expect exit | Expect line contains |
|---|---|---|---|
| `good fixture passes` | none | 0 | no `not ok` |
| `missing SKILL.md fails` | rm SKILL.md | 1 | `not ok SKILL.md exists` |
| `wrong name fails` | `name: verify-tally` | 1 | `not ok frontmatter name: verify` |
| `missing description fails` | delete description line | 1 | `not ok frontmatter description` |
| `misordered sections fail` | swap `## Doctor` and `## Launch` | 1 | `not ok sections in order` |
| `non-executable script fails` | `chmod -x scripts/doctor` | 1 | `not ok scripts/doctor executable` |
| `script syntax error fails` | append `if then` to launch | 1 | `not ok scripts/launch bash -n` |
| `no smoke line fails` | delete the `Smoke journey:` line | 1 | `not ok smoke journey line` |
| `smoke file missing fails` | `Smoke journey: checkout` | 1 | `not ok smoke journey file` |
| `two features fail` | rm `export-cli.md` | 1 | `not ok 3-5 feature files` |
| `six features fail` | add 3 valid copies | 1 | `not ok 3-5 feature files` |
| `bad feature name fails` | rename to `Add_Expense.md` | 1 | `not ok feature name Add_Expense` |
| `missing feature section fails` | delete `## Gotchas` in `add-expense.md` | 1 | `not ok add-expense sections` |
| `TODO fails` | append `TODO` to `sign-in.md` | 1 | `not ok no TODO/TBD/FIXME` |
| `gitignored skill fails` | `.gitignore` with `.agents/` | 1 | `not ok not gitignored` |
| `dangling symlink fails` | repoint symlink to `../../nowhere` | 1 | `not ok .claude/skills/verify resolves` |
| `no symlink is fine` | rm symlink and `CLAUDE.md` | 0 | no `not ok` |

- [ ] **Step 2: Run to verify it fails**

Run: `bash skills/coding/create-verify-skill/tests/run.sh`
Expected: `not ok` lines (check.sh does not exist yet), non-zero exit.

- [ ] **Step 3: Write the example feature map** (four files above).

- [ ] **Step 4: Implement `check.sh`**

`awk` reads frontmatter between the first two `---` lines and H2 lists (`^## `). Smoke line regex: `^Smoke journey:[[:space:]]*\`?([a-z0-9-]+)\`?[[:space:]]*$`. Feature-file H2 list must equal exactly the four headings, the third matched as prefix `Driving it with `. `bash -n` only for scripts whose shebang names bash or sh. Ignored-file check: `git -C "$root" check-ignore -q` per file under the skill folder. Symlink check runs only when `.claude/skills/verify` exists or is a symlink: it must be a symlink and `pwd -P` of both folders must match.

- [ ] **Step 5: Run to verify it passes**

Run: `bash skills/coding/create-verify-skill/tests/run.sh`
Expected: every line `ok`, exit 0.

- [ ] **Step 6: Commit**

```bash
git add skills/coding/create-verify-skill
git commit -m "feat(create-verify-skill): structural check and worked feature map"
```

---

### Task 2: `verify-lib.sh` process-tracking functions

**Files:**
- Create: `skills/coding/create-verify-skill/references/verify-lib.sh`
- Create: `skills/coding/create-verify-skill/tests/verify-lib.test.sh`

**Interfaces:**
- Consumes: `tests/run.sh` from Task 1 (picks up `verify-lib.test.sh` automatically).
- Produces (sourced with `. "$(dirname "$0")/lib.sh"` from a generated skill's scripts; every function returns non-zero and prints one line to stderr on refusal):
  - `verify_root` → echo repo toplevel.
  - `verify_state_dir` → echo absolute path of `$(git rev-parse --git-path verify-state)`; create it mode 700; refuse a symlink or a dir owned by another uid.
  - `verify_started PID` → echo the start time (`LC_ALL=C TZ=UTC ps -o lstart= -p PID`); echo nothing for an exited or zombie process.
  - `verify_running` → exit 0 and echo the pid when the recorded pid is alive with the recorded start time; else exit 1.
  - `verify_record PID PORT` → atomically write `port`, then `launch.pid` (pid line + start-time line) in the state dir.
  - `verify_port` → echo recorded port if a recorded process runs; else `$VERIFY_PORT` if set; else the first free port at or above `3000 + (cksum of the toplevel path % 1000)`, probing with bash `/dev/tcp`.
  - `verify_stop` → if `verify_running`, TERM the pid and all descendants (`pgrep -P`, recursive), wait up to 10 s, then KILL survivors; then remove the state files. Exit 0 when there was nothing to stop.
  - `verify_db_name PREFIX` → echo `PREFIX_<worktree folder>`, lowercased, non-`[a-z0-9_]` → `_`, cut to 63 chars.

- [ ] **Step 1: Write the failing tests in `tests/verify-lib.test.sh`**

Each test runs in a fresh temp git repo with the lib sourced. A "server" is `bash -c 'sleep 300 & wait'` started in the background.

- `state dir is private`: `verify_state_dir` path is under `.git/`, mode `700`.
- `state dir refuses a symlink`: pre-create it as a symlink → non-zero exit.
- `record then running`: start server, `verify_record $! 4100`, `verify_running` echoes that pid.
- `second launch is detected`: after record, `verify_running` exit 0 (scripts use this to refuse).
- `stop kills descendants`: record server, `verify_stop`; server pid and its `sleep` child are both gone.
- `stop spares a pid whose start time changed`: start an unrelated `sleep 300`, hand-write `launch.pid` with its pid and a different start time; `verify_stop` exits 0 and the process is still alive (kill it in teardown).
- `stop with no state exits 0`: fresh repo, `verify_stop` twice, both exit 0.
- `stop leaves evidence`: `mkdir -p .progress/verify/x && touch .progress/verify/x/a.png`; record + stop; file still there.
- `free port skips a held port`: compute the base port, hold it with a listener (`python3 -m http.server` if present, else `nc -l`; skip with `ok … (skipped: no listener tool)` only if neither exists), `verify_port` echoes a different port.
- `VERIFY_PORT wins`: `VERIFY_PORT=4555 verify_port` → `4555`.
- `db name is sanitized and capped`: worktree folder `Feature.Login-2` → `tally_feature_login_2`; a 70-char folder → length 63.

- [ ] **Step 2: Run to verify it fails**

Run: `bash skills/coding/create-verify-skill/tests/run.sh`
Expected: `not ok` lines for the lib suite (lib missing), non-zero exit.

- [ ] **Step 3: Implement `references/verify-lib.sh`** with the functions above. Header comment: copy this file to `.agents/skills/verify/scripts/lib.sh`; `stat -c` (Linux) with `stat -f` (macOS) fallback for owner and mode.

- [ ] **Step 4: Run to verify it passes**

Run: `bash skills/coding/create-verify-skill/tests/run.sh`
Expected: every line `ok`, exit 0. Also `bash -n skills/coding/create-verify-skill/references/verify-lib.sh` exits 0.

- [ ] **Step 5: Commit**

```bash
git add skills/coding/create-verify-skill
git commit -m "feat(create-verify-skill): process-tracking lib for generated scripts"
```

---

### Task 3: Generator `SKILL.md`, `process-tracking.md`, listing

**Files:**
- Create: `skills/coding/create-verify-skill/SKILL.md`
- Create: `skills/coding/create-verify-skill/references/process-tracking.md`
- Modify: `README.md` (Coding table: new row after `optimize-agents-md`)
- Modify: `skills.sh.json` (Coding grouping: add `"create-verify-skill"` after `"optimize-agents-md"`)

**Interfaces:**
- Consumes: `scripts/check.sh` (Task 1), `references/verify-lib.sh` and its function names (Task 2), `references/feature-map-example/` (Task 1).

`SKILL.md` sections, in order:
1. Frontmatter (`>-` description: what it does; triggers such as "create a verify skill", "make this repo verifiable by agents", "set up app verification for this repo", "/create-verify-skill"; when not to use: a verify skill already exists).
2. Intro: what it writes, for whom (a cold agent), Orca-first; the pstack credit line.
3. **Procedure**: the spec's seven steps (Preflight, Interview, Check the base, Write, Check structure with `bash <this skill>/scripts/check.sh <target root>`, Prove, Report), each with its stop conditions: existing skill, base fails to start, provisioning needs confirmation, 3 failed proof attempts.
4. **The generated skill**: layout + symlink rule; `SKILL.md` contract; Launch / Doctor / Drive / Evidence / Cleanup rules, Database sub-rules (never provisions or resets, idempotent migrate and seed, shared local server → per-workspace database name via `verify_db_name`), copy `references/verify-lib.sh` to `scripts/lib.sh`; feature map contract pointing at `references/feature-map-example/`; Isolation question.
5. **Proof standards** (spec's Evidence list) and **Report** shape.

`process-tracking.md`: one section per lib function's role in launch/doctor/cleanup; a short example `launch` for a long-running server (`verify_running` → refuse; `PORT=$(verify_port)`; migrate; seed if missing; `verify_record $$ "$PORT"`; `exec <server> --port "$PORT"`) and for a CLI (build, exit 0); a `doctor` example (recorded process, port probe with `curl -s -o /dev/null -w '%{http_code}'`, database-backed probe, seed precondition, one-line reason); a `cleanup` example (`verify_stop`); the Orca notes (why the port is derived from the worktree path, why state lives under `.git/worktrees/<name>/`, shared Postgres → `verify_db_name`).

- [ ] **Step 1: Write `SKILL.md` and `process-tracking.md`.**

- [ ] **Step 2: Add the README row and `skills.sh.json` entry.**

- [ ] **Step 3: Run repo checks**

Run: `bash scripts/check-frontmatter.sh && bash scripts/tests/run.sh && bash skills/coding/create-verify-skill/tests/run.sh && jq . skills.sh.json >/dev/null`
Expected: every line `ok` (including `ok   skills/coding/create-verify-skill/SKILL.md` and `ok   no SKILL.md outside skills/<category>/<name>/`), exit 0.

- [ ] **Step 4: Check the doc examples match the lib**

Run: `grep -oE 'verify_[a-z_]+' skills/coding/create-verify-skill/{SKILL.md,references/process-tracking.md} | cut -d: -f2 | sort -u` and compare with `grep -oE '^verify_[a-z_]+' skills/coding/create-verify-skill/references/verify-lib.sh | sort -u`.
Expected: every name in the docs is defined in the lib.

- [ ] **Step 5: Commit and push**

```bash
git add skills/coding/create-verify-skill README.md skills.sh.json
git commit -m "feat: add create-verify-skill (0.1.0)"
git push
```

---

### Task 4: Live validation in a real app repo

**Files:**
- Modify (only if the run finds a generator defect): files under `skills/coding/create-verify-skill/`, with `metadata.version` kept at `0.1.0` (unreleased).
- Modify (tangential findings only): `BACKLOG.md`.

The user names the target repo. Work in a fresh Orca workspace (git worktree) of it, never its main checkout.

- [ ] **Step 1: Confirm with the user** the target repo and, if the workspace has no database yet, the provisioning command and target (AGENTS.md: `neondb-branch` provisioning needs confirmation).

- [ ] **Step 2: Run the skill** in that workspace, following `SKILL.md` exactly as a cold agent would (read it fresh; do not rely on this plan).

- [ ] **Step 3: Confirm the proof**

Expected, all observed: `check.sh` prints no `not ok`; `doctor` exits 0; smoke-journey screenshots and a `.md` with side effects in that repo's `.progress/verify/create/`; after `cleanup`, the evidence files still exist, `verify_running` exits 1, and the port no longer answers.

- [ ] **Step 4: Fix generator defects at the root**, rerun `tests/run.sh`, commit, push. Record anything tangential in `BACKLOG.md`.

- [ ] **Step 5: Hand over** the generated files uncommitted in the target workspace (or clean them up if the user prefers), with the evidence paths and the unproven list (Codex, laptop checkout if proved only in Orca).
