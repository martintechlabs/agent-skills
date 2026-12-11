# Process tracking for launch, doctor and cleanup

A generated verify skill copies [`verify-lib.sh`](./verify-lib.sh) unchanged to
`.agents/skills/verify/scripts/lib.sh`. Its scripts source it and stay short. This page
shows how each script uses it, why it works in parallel Orca workspaces, and where it stops.

The examples use the invented Tally app from [`feature-map-example/`](./feature-map-example/):
a Next.js app whose per-workspace Postgres is a `neondb-branch` branch, made by the Orca
setup step, with its URL in `.env.neondb`. Tally's own loader, `scripts/load-env.cjs`, reads
`.env.local` and `.env.neondb` literally. Replace every Tally command with the target repo's
own: its loader, its dev command, its migration and seed scripts, its sign-in user and its
routes. Keep the shape.

## The record

`verify_record PID PORT` writes two files to the state folder from `verify_state_dir`:

- `port`: the port the server listens on.
- `launch.pid`: the pid, then that pid's start time (`ps -o lstart`, in UTC).

The state folder is `git rev-parse --git-path verify-state`. In a linked worktree, which is
what every Orca workspace is, that is `.git/worktrees/<name>/verify-state`. So each workspace
has its own record, the record is never committed, and no `.gitignore` change is needed. The
folder is created mode 700 and refused if it is a symlink.

`verify_running` prints the pid and returns 0 only while that pid is alive **and** still has
the recorded start time. After a reboot or a crash, the OS can give the same pid to another
process. Its start time differs, so `verify_running` returns 1, and `verify_stop` leaves that
process alone. `verify_running` and `verify_port` only read; they create nothing.

## The port

`verify_port` prints, in order of preference:

1. The recorded port, while the recorded process runs. `doctor` uses this.
2. `$VERIFY_PORT`, when set.
3. The first free port at or above this worktree's base port, `3000 + (cksum of the
   worktree path % 1000)`. The base is the same on every run, so the workspace's URL stays
   stable, and two workspaces rarely start on the same base. A port that answers on
   `127.0.0.1` or `localhost` counts as taken.

If the app only works on one port (an OAuth callback registered for `localhost:3000`), set
`VERIFY_PORT` to it in `launch`, say so under Gotchas, and say the app is not isolated (see
the generator's Isolation section). `launch` then refuses when another process holds it.

## The environment

Load it the way the repo does: its loader script, `node --env-file-if-exists=<file>`, or the
framework's own loading. Never `source` a `.env` file in bash. Bash expands `$` inside
values, so a password with a `$` changes, and `set -a` exports every secret, API keys
included, into the server's environment. To check that a variable is set, test it without
printing it: `test -n "${NAME:-}"`.

## `scripts/sql`: read the database through the repo's client

`psql` is often not installed. A small helper uses the repo's own driver instead, behind
its own loader, in a read-only session. That guards against an accidental write; it is not
a boundary. The caller holds a URL that can write, and SQL can turn the setting off
(`set default_transaction_read_only = off; commit; ...`). For a hard limit, connect as a
database role without write privileges.

```bash
#!/usr/bin/env bash
# Read SQL against this workspace's database, through Tally's own pg client and loader.
# Usage: scripts/sql "select count(*) from users"   (prints one row per line, tab-separated)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
exec node --require ./scripts/load-env.cjs -e '
const { Client } = require("pg");
// Read-only by default for the session: a guard against accidental writes, not a boundary.
const client = new Client({ connectionString: process.env.DATABASE_URL, options: "-c default_transaction_read_only=on" });
(async () => {
  await client.connect();
  const { rows } = await client.query(process.argv[1]);
  for (const row of rows) console.log(Object.values(row).join("\t"));
  await client.end();
})().catch((e) => { console.error(e.message); process.exit(1); });' "$1"
```

Feature files and `doctor` call it for side-effect checks: `scripts/sql "select count(*) from sessions"`.

## `scripts/launch` for a long-running server

```bash
#!/usr/bin/env bash
# Starts Tally for verification and keeps running as its server (exec).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
cd "$(verify_root)"

if pid="$(verify_running)"; then
  echo "Tally is already running as pid $pid on port $(verify_port): run scripts/cleanup first" >&2
  exit 1
fi
PORT="$(verify_port)"
if [ -n "${VERIFY_PORT:-}" ] && (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
  echo "port $PORT is held by a process this launch did not start" >&2
  exit 1
fi

# This workspace's own database, made by the Orca setup step. Never provision here.
grep -q '"status": *"ready"' .neondb/state.json 2>/dev/null \
  || { echo "this workspace has no ready database: run npm run db:provision (a human step)" >&2; exit 1; }
# The password may be in the shell or in .env.local: Node's env-file option reads both, shell first.
pw="$(node --env-file-if-exists=.env.local -e 'process.stdout.write(process.env.TALLY_VERIFY_PASSWORD ?? "")')"
# Tally's owner command takes 12-128 characters: check here, before any setup step. Never echo it.
[ "${#pw}" -ge 12 ] && [ "${#pw}" -le 128 ] \
  || { echo "TALLY_VERIFY_PASSWORD must be 12-128 characters (shell or .env.local): a human sets it" >&2; exit 1; }
# launch picks the port, so it sets the origin too; next.mjs binds to the origin's host.
export TALLY_APP_ORIGIN="http://localhost:$PORT"

# `npm run dev` is `db:sync && build:worker && next dev`: run the steps, exec only the server.
npm run db:sync        # checks this workspace owns its Neon branch: before any write
# Tally's db:migrate and owner scripts preload scripts/load-env.cjs (check package.json).
# A script without the loader would write to whatever DATABASE_URL the shell holds.
npm run db:migrate     # applies only the migrations this database lacks
# The seed makes no sign-in user, so create it with Tally's own command when it is missing.
users="$("$here/sql" "select count(*) from users where email = 'verify@tally.test'")"
if [ "$users" = 0 ]; then
  printf '%s\n' "$pw" \
    | npm run --silent owner -- --name Verify --email verify@tally.test \
    || { echo "owner refused (it runs only while Tally has no owner): add verify@tally.test from Members" >&2; exit 1; }
fi
npm run build:worker
echo "launch: Tally on http://localhost:$PORT (pid $$)"
verify_record "$$" "$PORT"   # exec keeps this pid and its start time for the server
exec node scripts/next.mjs dev --port "$PORT"
```

Notes:

- `exec` matters. Without it, the recorded pid is a shell that waits, and the server is only
  its child. A launcher such as `scripts/next.mjs` that spawns the real server is fine as the
  top of the tree: `verify_stop` stops every descendant.
- **A local Postgres shared by every worktree** (not Tally's case): keep the host and
  credentials the repo configured and use a database named `$(verify_db_name tally)` on it.
  Create it once when missing with the repo's own client, pass the rewritten URL in the
  environment of each command (`DATABASE_URL="$url" npm run db:migrate`), and never start
  the server itself: a compose Postgres must already be up, or `launch` refuses with the
  command that starts it. `cleanup` never drops that database; the skill shows the one
  command that does.
- `launch` never runs a provisioning command, a reset (`prisma migrate reset`), a drop, or
  anything else that discards data.

## `scripts/launch` for a CLI or TUI

A CLI has no server to keep alive. `launch` builds it once and exits 0. Each drive then runs
in its own `tmux` session, named after the feature, on this worktree's own tmux server
(`verify_tmux`), which the drive ends itself.

```bash
#!/usr/bin/env bash
# Builds the tally CLI once. Each drive runs it in its own tmux session.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
npm ci
npm run build:cli
```

Its `cleanup` stops the drive sessions the feature files name, on this worktree's server
only (`verify_tmux kill-session -t tally-verify-export 2>/dev/null || true`), never all of
`tmux` and never the default server.

## `scripts/doctor`

Read-only and quick.

```bash
#!/usr/bin/env bash
# Read-only. Exit 0 when Tally is worth driving; otherwise one line on stdout says why not.
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
cd "$(verify_root)" || { echo "not inside the repository"; exit 1; }

pid="$(verify_running)" || { echo "Tally is not running: start scripts/launch"; exit 1; }
port="$(verify_port)"
base="http://localhost:$port"

code="$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$base/sign-in" || true)"
[ "$code" = 200 ] || { echo "GET $base/sign-in answered '${code:-nothing}', not 200 (pid $pid)"; exit 1; }

# A protected page must redirect, which proves the database answers the session lookup.
redirect="$(curl -s -o /dev/null -m 15 -w '%{http_code} %{redirect_url}' "$base/expenses" || true)"
case "$redirect" in
  "307 $base/sign-in"*) ;;
  *) echo "GET $base/expenses answered '$redirect', expected a 307 to /sign-in: the database may be down"; exit 1 ;;
esac

# The smoke journey signs in as the verify user.
users="$("$here/sql" "select count(*) from users where email = 'verify@tally.test'" 2>/dev/null || true)"
[ "$users" = 1 ] || { echo "sign-in user verify@tally.test is missing: run scripts/cleanup, then scripts/launch"; exit 1; }
exit 0
```

## `scripts/cleanup`

```bash
#!/usr/bin/env bash
# Stops what scripts/launch started, and nothing else. Leaves the evidence and the database.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/lib.sh"
verify_stop
```

`verify_stop` sends TERM to the recorded pid and every descendant (collected first, since
children are re-parented once their parent dies), waits up to 10 s, then sends KILL to
survivors. It then removes the record. It exits 0 when nothing runs. It never looks up a
process by name or by who holds a port, and it never touches `$VERIFY_EVIDENCE_DIR` or the
database. If `launch` created verification scaffolding (a file the app needs only to start),
`cleanup` removes that file too.

## Limits

- A process that detaches itself (`setsid`, a daemonizing server, `docker compose up -d`) is
  not a descendant, so `verify_stop` cannot see it. `launch` never starts such a process.
  Shared infrastructure, such as a compose Postgres, must already be up: `launch` and
  `doctor` refuse with the command that starts it.
- There is a race between `verify_port` finding a free port and the server binding it,
  as long as `launch`'s setup steps. The server must bind `$PORT` strictly (Vite:
  `--strictPort`): one that moves to the next free port can land on another worktree's
  port. If it fails with "address in use", `cleanup` and launch again.
- The lib needs bash, `git`, `ps`, `pgrep`, `cksum` and `stat`. It handles GNU `stat -c` and
  BSD/macOS `stat -f`.
