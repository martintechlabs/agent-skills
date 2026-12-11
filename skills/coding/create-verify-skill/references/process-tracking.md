# Process tracking for launch, doctor and cleanup

A generated verify skill copies [`verify-lib.sh`](./verify-lib.sh) unchanged to
`.agents/skills/verify/scripts/lib.sh`. Its three scripts source it and stay short. This page
shows how each script uses it, why it works in parallel Orca workspaces, and where it stops.

The examples use the invented Tally app from [`feature-map-example/`](./feature-map-example/).
Replace every Tally command with the target repo's own: its dev command, its migration and
seed scripts, its seed user and its routes. Keep the shape.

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
process alone.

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

# Database: this workspace's own. The local Postgres is shared by every worktree, so use a
# database named after this worktree, keeping the host and credentials the repo configured.
[ -f .env.local ] || { echo "no .env.local: copy .env.example to .env.local and fill it in" >&2; exit 1; }
set -a; . ./.env.local; set +a   # Tally's settings; the shell does not read them on its own
: "${DATABASE_URL:?DATABASE_URL is not set in .env.local}"
DB="$(verify_db_name tally)"
export DATABASE_URL="${DATABASE_URL%/*}/$DB"
psql "${DATABASE_URL%/*}/postgres" -tAc "select 1 from pg_database where datname = '$DB'" | grep -q 1 \
  || createdb --maintenance-db="${DATABASE_URL%/*}/postgres" "$DB"

pnpm db:migrate        # applies only the migrations this database lacks
seeded="$(psql "$DATABASE_URL" -tAc "select count(*) from users where email = 'demo@tally.test'")"
[ "$seeded" = 1 ] || pnpm db:seed

# Record this shell's pid: exec makes it the server's pid, with the same start time.
verify_record "$$" "$PORT"
exec pnpm exec next dev --port "$PORT"
```

Notes:

- `exec` matters. Without it, the recorded pid is a shell that exits or waits, and the server
  is only its child.
- `${DATABASE_URL%/*}` drops the database name from a URL with no query string. A URL with
  `?sslmode=...` needs the name replaced before the `?`.
- `verify_db_name` and the `createdb` step apply only to a shared local server. For a hosted
  per-workspace database, read what the workspace setup made, and refuse when it is missing:

```bash
# neondb-branch: the Orca setup step provisions the branch and writes .env.neondb.
grep -q '"status": *"ready"' .neondb/state.json 2>/dev/null \
  || { echo "this workspace has no ready database: run pnpm db:provision (a human step)" >&2; exit 1; }
set -a; . ./.env.neondb; set +a
```

`launch` never runs a provisioning command, a reset (`prisma migrate reset`), a drop, or
anything else that discards data.

## `scripts/launch` for a CLI or TUI

A CLI has no server to keep alive. `launch` builds it once and exits 0. Each drive then runs
in its own `tmux` session, named after the feature, which the drive ends itself.

```bash
#!/usr/bin/env bash
# Builds the tally CLI once. Each drive runs it in its own tmux session.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
pnpm install --frozen-lockfile
pnpm build:cli
```

Its `cleanup` stops the drive sessions the feature files name
(`tmux kill-session -t tally-verify-export 2>/dev/null || true`), never all of `tmux`.

## `scripts/doctor`

Read-only and quick. `verify_running` and `verify_port` only read the record; they create
nothing.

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

# The smoke journey signs in as the seed user.
set -a; . ./.env.local; set +a
DATABASE_URL="${DATABASE_URL%/*}/$(verify_db_name tally)"
users="$(psql "$DATABASE_URL" -tAc "select count(*) from users where email = 'demo@tally.test'" 2>/dev/null || true)"
[ "$users" = 1 ] || { echo "seed user demo@tally.test is missing: run scripts/cleanup, then scripts/launch"; exit 1; }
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
- There is a short race between `verify_port` finding a free port and the server binding it.
  If the server then fails with "address in use", `cleanup` and launch again.
- The lib needs bash, `git`, `ps`, `pgrep`, `cksum` and `stat`. It handles GNU `stat -c` and
  BSD/macOS `stat -f`.
