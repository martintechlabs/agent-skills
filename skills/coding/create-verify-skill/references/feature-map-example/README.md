# Tally verification map

Smoke journey: sign-in

Tally is an invented team expense tracker, used here only to show the shape of a feature
map. A real map names the real app's routes, handles, seed data and commands. This folder
is the maintained source for verifying what a Tally user can do: read this index, then
follow the matching feature file.

## Baseline preconditions

- Tally runs from `scripts/launch`, which prints and records its port. Every URL below is
  `http://localhost:$PORT`. Set `PORT` from the repository root with
  `PORT="$(bash -c '. .agents/skills/verify/scripts/lib.sh; verify_port')"`. Never guess a
  port: another workspace's app may answer on it.
- `scripts/doctor` exits 0 before the first drive and again after any failed drive.
- The seed creates the team `Demo team` and two expenses: `Team lunch` (42.00) and
  `Train tickets` (118.50). `scripts/launch` creates the sign-in user `verify@tally.test`
  when it is missing, with the password from `TALLY_VERIFY_PASSWORD` (in the shell or
  `.env.local`; read it only through `node --env-file-if-exists=.env.local`).
- The database is this workspace's own `neondb-branch` branch, made by the Orca setup
  step. Never point a drive at another workspace's port or database.
- Read the database with `scripts/sql "<select ...>"`: a read-only session, through
  Tally's own client and loader. Send reads only; the session guards against mistakes,
  it does not stop a write on purpose.
- `VERIFY_EVIDENCE_DIR` is set and the folder exists.

## Driving conventions

- Start each journey from the baseline. A journey that adds data removes it at the end
  through the UI, and keeps its evidence.
- Find elements by role and accessible name (`getByRole("button", { name: "Save expense" })`)
  or by `data-testid`. Never by coordinates, child index or generated class name.
- Wait for the state you assert (a heading, a row, a status message), never a fixed sleep.
- The CLI runs in its own `tmux` session per drive, named `tally-verify-<feature>`, on this
  worktree's own tmux server: `verify_tmux` from `scripts/lib.sh`, never bare `tmux`.

## Proof and skip reporting

- Capture the action and the resulting state: a screenshot after each key step, plus a
  `<feature>.md` with the text read back from the page or terminal.
- Check the side effect a journey promises (a stored row, a written file) from a second
  view, and record it in `<feature>.md`.
- Name evidence files after the feature (`sign-in-dashboard.png`, `export-cli.md`).
- Never write `$TALLY_VERIFY_PASSWORD`, a session cookie or a connection string into
  evidence. Screenshot the sign-in form before the password is typed.
- Report an entry point you could not reach with the command tried and the missing
  precondition. Never report it as verified through a different entry point.

## Features

- [Sign in](./sign-in.md): sign in, wrong password, protected-page redirect, sign out.
- [Add an expense](./add-expense.md): add from the form and the keyboard shortcut,
  validation, persistence.
- [Export from the CLI](./export-cli.md): CSV export to stdout and to a file.
