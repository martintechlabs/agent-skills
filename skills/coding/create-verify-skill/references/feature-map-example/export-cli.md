# Export from the CLI

A member exports the team's expenses as CSV from the terminal, to stdout or to a file.
The export lists the seed expenses with a header row and exits 0.

## Sub-features

- `export-stdout` prints CSV with a header and one row per expense.
- `export-file` writes the same CSV to the path given with `--out`.
- `export-empty-team` prints only the header for a team with no expenses.

## How to get to it (user POV)

- Run `pnpm tally export --format csv` from the repository root.
- Run `pnpm tally export --format csv --out <path>` to write a file.

## Driving it with tmux

Preconditions:

- `scripts/doctor` exits 0 (the CLI reads the same database as the web app).
- `DATABASE_URL` is this workspace's own database.

- **Start a session.** `tmux new-session -d -s tally-verify-export -x 200 -y 50`.
- **Export to stdout.** `tmux send-keys -t tally-verify-export 'pnpm tally export --format csv; echo "exit=$?"' Enter`,
  wait for `exit=` with `tmux capture-pane -p -t tally-verify-export`. The pane shows the
  header `title,amount,date`, rows for `Team lunch` and `Train tickets`, and `exit=0`.
- **Export to a file.** Send `pnpm tally export --format csv --out "$VERIFY_EVIDENCE_DIR/export.csv"; echo "exit=$?"`.
  The pane shows `exit=0`, and `wc -l < "$VERIFY_EVIDENCE_DIR/export.csv"` prints `3`.
- **Capture.** `tmux capture-pane -p -t tally-verify-export > "$VERIFY_EVIDENCE_DIR/export-cli.txt"`.
- **End the session.** `tmux kill-session -t tally-verify-export`.

End state that proves it: `export-cli.txt` holds both commands, the CSV and `exit=0`;
`export-cli.md` records that `export.csv` has 3 lines, the same rows as stdout.

## Gotchas

- `pnpm` prints its own banner before the CSV. Assert on the header line, not line 1.
- `--out` refuses to overwrite an existing file. Use a fresh path in the evidence folder.
- The seed has only one team, so `export-empty-team` cannot be reached without making a
  team by hand. Report it as unreachable with that missing precondition.
