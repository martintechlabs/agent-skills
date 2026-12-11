#!/usr/bin/env bash
# Tests for references/verify-lib.sh. Each test runs in a subshell under `set -euo pipefail`
# (as a generated scripts/launch does), in a fresh temp git repo. A "server" is
# `bash -c 'sleep 300 & wait'`: a parent with one child, like `pnpm run dev`.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
lib="$here/../references/verify-lib.sh"
tmp="$(mktemp -d)"
leftovers=()
cleanup() { for p in ${leftovers[@]+"${leftovers[@]}"}; do kill "$p" 2>/dev/null || true; done; rm -rf "$tmp"; }
trap cleanup EXIT
fail=0
n=0

repo() { # repo [folder-name]: sets REPO to a fresh git repo (not in a subshell, so n advances)
  n=$((n + 1))
  REPO="$tmp/$n/${1:-app}"
  mkdir -p "$REPO" && git -C "$REPO" init -q
}

# t <name> <body>: runs body in a subshell inside a fresh repo with the lib sourced.
t() {
  local name="$1" body="$2" d out
  repo "${3:-app}"; d="$REPO"
  if out="$(cd "$d" && bash -c "set -euo pipefail; . '$lib'; $body" 2>&1)"; then
    echo "ok   $name"
  else
    echo "not ok $name"; printf '%s\n' "$out" | sed 's/^/    /'; fail=1
  fi
}

# Shared helpers available inside test bodies.
helpers='
gone() { [ -z "$(verify_started "$1")" ]; }
# No stdout for the server: a surviving child would hold the capture pipe open and hang the suite.
serve() {
  bash -c "sleep 300 & wait" >/dev/null 2>&1 & SERVER=$!; sleep 0.3; CHILD="$(pgrep -P "$SERVER" | head -n 1)"
  trap "kill $SERVER $CHILD 2>/dev/null || true" EXIT
}
'

t "state dir is private" "$helpers"'
d="$(verify_state_dir)"
case "$d" in "$PWD/.git/"*) ;; *) echo "state dir $d is not under .git/"; exit 1;; esac
mode="$(stat -c %a "$d" 2>/dev/null || stat -f %OLp "$d")"
[ "$mode" = 700 ] || { echo "mode $mode"; exit 1; }'

t "state dir refuses a symlink" "$helpers"'
mkdir -p "$PWD/elsewhere"; ln -s "$PWD/elsewhere" .git/verify-state
if err="$(verify_state_dir 2>&1 >/dev/null)"; then echo "accepted a symlink"; exit 1; fi
case "$err" in *"is a symlink"*) ;; *) echo "refused for another reason: $err"; exit 1;; esac'

t "state dir differs per worktree" "$helpers"'
git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git worktree add -q ../second
a="$(verify_state_dir)"; b="$(cd ../second && verify_state_dir)"
[ "$a" != "$b" ] || { echo "both worktrees use $a"; exit 1; }'

t "reads create nothing (doctor is read-only)" "$helpers"'
if verify_running >/dev/null; then echo "running with no record"; exit 1; fi
verify_port >/dev/null
[ ! -e .git/verify-state ] || { echo "a read created .git/verify-state"; exit 1; }'

t "record then running" "$helpers"'
serve; verify_record "$SERVER" 4100
[ "$(verify_running)" = "$SERVER" ] || { echo "running did not report $SERVER"; exit 1; }
kill "$SERVER" "$CHILD"'

t "second launch is detected" "$helpers"'
serve; verify_record "$SERVER" 4100
if ! verify_running >/dev/null; then echo "a live record was not detected"; exit 1; fi
kill "$SERVER" "$CHILD"'

t "stop kills descendants" "$helpers"'
serve; [ -n "$CHILD" ] || { echo "server has no child"; exit 1; }
verify_record "$SERVER" 4100; verify_stop
gone "$SERVER" || { echo "server $SERVER survived"; exit 1; }
gone "$CHILD" || { echo "child $CHILD survived"; exit 1; }
if verify_running >/dev/null; then echo "record still running"; exit 1; fi'

repo; d="$REPO"; sleep 300 & bystander=$!; leftovers+=("$bystander")
if out="$(cd "$d" && bash -c "set -euo pipefail; . '$lib'
  s=\"\$(verify_state_dir)\"; printf '%s\n%s\n' $bystander 'Mon Jan  1 00:00:00 2001' > \"\$s/launch.pid\"
  verify_stop" 2>&1)" && kill -0 "$bystander" 2>/dev/null; then
  echo "ok   stop spares a pid whose start time changed"
else
  echo "not ok stop spares a pid whose start time changed"; printf '%s\n' "$out" | sed 's/^/    /'; fail=1
fi

t "stop with no state exits 0" "$helpers"'
verify_stop; verify_stop'

t "stop leaves evidence" "$helpers"'
mkdir -p .progress/verify/x && touch .progress/verify/x/a.png
serve; verify_record "$SERVER" 4100; verify_stop
[ -f .progress/verify/x/a.png ] || { echo "evidence removed"; exit 1; }'

if ! command -v python3 >/dev/null; then echo "ok   free port skips a held port (skipped: no python3 to hold a port)"; else
t "free port skips a held port" "$helpers"'
base="$(verify_port)"
python3 -m http.server "$base" --bind 127.0.0.1 >/dev/null 2>&1 & holder=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do (exec 3<>"/dev/tcp/127.0.0.1/$base") 2>/dev/null && break; sleep 0.3; done
next="$(verify_port)"; kill "$holder"
[ "$next" != "$base" ] || { echo "reused held port $base"; exit 1; }
[ "$next" -gt "$base" ] || { echo "port $next is below the base $base"; exit 1; }'
fi

t "stop kills a server that ignores TERM" "$helpers"'
bash -c "trap \"\" TERM; while :; do sleep 1; done" >/dev/null 2>&1 & stubborn=$!; sleep 0.3
trap "kill -KILL $stubborn 2>/dev/null || true" EXIT
verify_record "$stubborn" 4101; verify_stop
gone "$stubborn" || { echo "pid $stubborn survived verify_stop"; exit 1; }'

t "tmux socket is per worktree" "$helpers"'
mkdir bin; printf "#!/bin/sh\necho \"\$@\"\n" > bin/tmux; chmod +x bin/tmux; PATH="$PWD/bin:$PATH"
git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git worktree add -q ../second
a="$(verify_tmux kill-session -t export)"; b="$(cd ../second && verify_tmux kill-session -t export)"
case "$a" in "-L verify-"*" kill-session -t export") ;; *) echo "args: $a"; exit 1;; esac
[ "$a" != "$b" ] || { echo "both worktrees use: $a"; exit 1; }
[ "$a" = "$(verify_tmux kill-session -t export)" ] || { echo "socket changes between calls"; exit 1; }'

t "VERIFY_PORT wins" "$helpers"'
[ "$(VERIFY_PORT=4555 verify_port)" = 4555 ]'

t "recorded port wins while running" "$helpers"'
serve; verify_record "$SERVER" 4321
[ "$(VERIFY_PORT=4555 verify_port)" = 4321 ] || { echo "recorded port not reused"; exit 1; }
kill "$SERVER" "$CHILD"'

t "db name is sanitized and capped" "$helpers"'
[ "$(verify_db_name tally)" = tally_feature_login_2 ] || { echo "got $(verify_db_name tally)"; exit 1; }' "Feature.Login-2"

long="$(printf 'w%.0s' $(seq 1 70))"
t "db name is capped at 63" "$helpers"'
name="$(verify_db_name tally)"; [ "${#name}" -eq 63 ] || { echo "length ${#name}: $name"; exit 1; }' "$long"

exit $fail
