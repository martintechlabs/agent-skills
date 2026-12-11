#!/usr/bin/env bash
# Process tracking for a generated verify skill. Copy this file, unchanged, to
# .agents/skills/verify/scripts/lib.sh and source it from scripts/launch, doctor and cleanup:
#
#   . "$(dirname "$0")/lib.sh"
#
# It keeps one record per git worktree: the server's pid, that pid's start time, and its
# port, in a private folder inside the worktree's own git dir (never committed, never shared
# with another worktree). cleanup stops only that pid and its descendants, and only while the
# pid still has the recorded start time, so a pid the OS has given to another process is
# left alone. Works under `set -euo pipefail`, on Linux and macOS.
#
# Functions (each prints one line to stderr and returns non-zero when it refuses):
#   verify_root            print the repository toplevel
#   verify_state_dir       print the private state folder, creating it mode 700
#   verify_started PID     print PID's start time; nothing once it has exited
#   verify_running         print the recorded pid and return 0 while it still runs
#   verify_record PID PORT record PID (with its start time) and PORT
#   verify_port            print the port: the recorded one while it runs, else $VERIFY_PORT,
#                          else the first free port at or above this worktree's base port
#   verify_stop            stop the recorded pid and its descendants; clear the record
#   verify_db_name PREFIX  print PREFIX_<worktree folder>, safe as a database name
#   verify_tmux ARGS...    run tmux on this worktree's own server socket

verify_root() {
  git rev-parse --show-toplevel 2>/dev/null || { echo "verify: not inside a git work tree" >&2; return 1; }
}

_verify_uid()  { stat -c %u "$1" 2>/dev/null || stat -f %u "$1"; }
_verify_mode() { stat -c %a "$1" 2>/dev/null || stat -f %OLp "$1"; }

# The state folder's path, without creating it, so doctor's reads stay read-only.
_verify_state_path() {
  local root d
  root="$(verify_root)" || return 1
  # Inside a linked worktree this is .git/worktrees/<name>/verify-state: one per workspace.
  d="$(cd "$root" && git rev-parse --git-path verify-state)" || return 1
  case "$d" in /*) ;; *) d="$root/$d" ;; esac
  if [ -L "$d" ]; then echo "verify: refusing: $d is a symlink" >&2; return 1; fi
  printf '%s\n' "$d"
}

verify_state_dir() {
  local d
  d="$(_verify_state_path)" || return 1
  if [ ! -d "$d" ]; then (umask 077 && mkdir -p "$d") || { echo "verify: cannot create $d" >&2; return 1; }; fi
  if [ "$(_verify_uid "$d")" != "$(id -u)" ]; then echo "verify: refusing: $d is not owned by $(id -un)" >&2; return 1; fi
  chmod 700 "$d" && [ "$(_verify_mode "$d")" = 700 ] || { echo "verify: refusing: $d is not mode 700" >&2; return 1; }
  printf '%s\n' "$d"
}

verify_started() {
  case "$(ps -o stat= -p "$1" 2>/dev/null || true)" in
    "" | *Z*) return 0 ;; # exited, or a zombie nobody has reaped yet
  esac
  LC_ALL=C TZ=UTC ps -o lstart= -p "$1" 2>/dev/null || true
}

verify_running() {
  local d pid="" started=""
  d="$(_verify_state_path)" || return 1
  [ -f "$d/launch.pid" ] || return 1
  { IFS= read -r pid; IFS= read -r started; } <"$d/launch.pid" || true
  case "$pid" in "" | *[!0-9]*) return 1 ;; esac
  [ -n "$started" ] && [ "$(verify_started "$pid")" = "$started" ] || return 1
  printf '%s\n' "$pid"
}

_verify_write() { # _verify_write <dir> <name> <content>: write a new file, then rename it over the name
  local tmp
  tmp="$(mktemp "$1/.$2.XXXXXX")" || return 1
  printf '%s\n' "$3" >"$tmp" && mv -f "$tmp" "$1/$2" || { rm -f "$tmp"; return 1; }
}

verify_record() {
  local d started
  d="$(verify_state_dir)" || return 1
  started="$(verify_started "$1")"
  [ -n "$started" ] || { echo "verify: cannot read the start time of pid $1" >&2; return 1; }
  # Port first: a reader that sees launch.pid also sees its port.
  _verify_write "$d" port "$2" && _verify_write "$d" launch.pid "$1"$'\n'"$started"
}

# shortcut: probes loopback only, so launch binds to loopback; to bind elsewhere, change
# references/verify-lib.sh in create-verify-skill (check.sh wants an unchanged copy).
_verify_port_used() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || (exec 3<>"/dev/tcp/localhost/$1") 2>/dev/null
}

verify_port() {
  local d root base p
  if verify_running >/dev/null 2>&1; then
    d="$(_verify_state_path)" && cat "$d/port" && return 0
  fi
  if [ -n "${VERIFY_PORT:-}" ]; then printf '%s\n' "$VERIFY_PORT"; return 0; fi
  root="$(verify_root)" || return 1
  # The same base port every time for this worktree, so its URL stays stable between runs.
  base=$((3000 + $(printf '%s' "$root" | cksum | cut -d' ' -f1) % 1000))
  for ((p = base; p < base + 100; p++)); do
    _verify_port_used "$p" || { printf '%s\n' "$p"; return 0; }
  done
  echo "verify: no free port in $base-$((base + 99))" >&2
  return 1
}

_verify_descendants() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null || true); do
    _verify_descendants "$child"
    printf '%s\n' "$child"
  done
}

verify_stop() {
  local d pid pids p alive=""
  d="$(_verify_state_path)" || return 1
  [ -d "$d" ] || return 0
  if pid="$(verify_running)"; then
    # Collect first: children are re-parented once their parent dies.
    pids="$(_verify_descendants "$pid") $pid"
    # Pin each pid to its start time, so KILL never reaches a pid the OS reused meanwhile.
    local started=() i
    for p in $pids; do started+=("$(verify_started "$p")"); done
    # shellcheck disable=SC2086
    kill -TERM $pids 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      alive=""; i=0
      for p in $pids; do
        [ -n "${started[$i]}" ] && [ "$(verify_started "$p")" = "${started[$i]}" ] && alive="$alive $p"
        i=$((i + 1))
      done
      [ -z "$alive" ] && break
      sleep 1
    done
    # shellcheck disable=SC2086
    [ -z "$alive" ] || kill -KILL $alive 2>/dev/null || true
  fi
  rm -f "$d/launch.pid" "$d/port" "$d"/.launch.pid.?????? "$d"/.port.??????
  rmdir "$d" 2>/dev/null || true
}

verify_db_name() {
  local root
  root="$(verify_root)" || return 1
  printf '%s_%s' "$1" "$(basename "$root")" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_]/_/g' | cut -c1-63
}

# One tmux server per worktree: a fixed session name on the shared default server would let
# two workspaces type into, or kill, each other's sessions.
verify_tmux() {
  tmux -L "verify-$(verify_root | cksum | cut -d ' ' -f 1)" "$@"
}
