#!/usr/bin/env bash
# Structural check of a generated verify skill at <repo-root>/.agents/skills/verify.
# Usage: check.sh [repo-root]   (default: the current directory)
# Prints one "ok   <check>" or "not ok <check>" line per check; exits 1 if any check fails.
set -uo pipefail

root="$(cd "${1:-.}" 2>/dev/null && pwd)" || { echo "not ok repo root ${1:-.} exists"; exit 1; }
skill="$root/.agents/skills/verify"
lib="$(cd "$(dirname "$0")/../references" && pwd)/verify-lib.sh"
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "not ok $1"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# H2 headings of a markdown file, one per line, without the "## ".
h2s() { awk '/^```/ {fence = !fence} !fence && /^## / {sub(/^## /, ""); print}' "$1"; }

git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 || bad "inside a git work tree"

# --- SKILL.md -------------------------------------------------------------------------
md="$skill/SKILL.md"
if [ -f "$md" ]; then
  ok "SKILL.md exists"
  fm="$(awk 'NR == 1 && /^---$/ {f = 1; next} f && /^---$/ {exit} f' "$md")"
  # Unclosed, the whole file reads as frontmatter and a loader skips the skill.
  check "frontmatter closed by ---" "awk 'NR == 1 && !/^---\$/ {exit 1} NR > 1 && /^---\$/ {c = 1; exit} END {exit !c}' \"\$md\""
  check "frontmatter name: verify" "printf '%s\n' \"\$fm\" | grep -Eq '^name:[[:space:]]*(verify|\"verify\"|'\''verify'\'')[[:space:]]*$'"
  # A block scalar (>-, |) with an indented non-blank line: a plain value with ": " or a
  # quote may not parse as YAML, and loaders skip a skill whose frontmatter does not parse.
  check "frontmatter description (a >- block scalar)" "printf '%s\n' \"\$fm\" | awk '
    d && /^[[:space:]]+[^[:space:]]/ {found = 1; exit}
    d {exit}
    /^description:[[:space:]]*[>|][-+]?[[:space:]]*$/ {d = 1}
    END {exit !found}'"
  # The line checks above miss other broken YAML ("metadata: ["), so parse it too, with the
  # pinned parser this repo's own frontmatter check uses. Run from a neutral folder: the
  # app's package.json and .npmrc do not apply. A known-good probe tells "cannot run"
  # (no npx, offline) from "does not parse". A network that drops packets can stall the
  # probe about 2 minutes.
  parse_yaml() { (cd "${TMPDIR:-/tmp}" && npm_config_fetch_retries=0 npx -y yaml@2.9.1 --single --strict >/dev/null 2>&1); }
  if printf 'a: 1\n' | parse_yaml; then
    check "frontmatter parses as YAML" "printf '%s\n' \"\$fm\" | parse_yaml"
  else
    ok "frontmatter YAML parse skipped (could not run npx yaml@2.9.1)"
  fi
  order="$(h2s "$md" | awk '
    { for (i = 1; i <= 6; i++) if (!(i in at) && ($0 == want[i] || index($0, want[i] " ") == 1)) at[i] = NR }
    BEGIN { split("Launch Doctor Drive Evidence Cleanup Helpers", want, " ") }
    END { for (i = 1; i <= 6; i++) { if (!(i in at) || (i > 1 && at[i] < at[i - 1])) { print "no"; exit } } print "yes" }')"
  check "sections in order (Launch, Doctor, Drive, Evidence, Cleanup, Helpers)" "[ \"\$order\" = yes ]"
else
  bad "SKILL.md exists"
fi

# --- scripts --------------------------------------------------------------------------
for s in launch doctor cleanup; do
  f="$skill/scripts/$s"
  check "scripts/$s executable" "[ -f \"\$f\" ] && [ -x \"\$f\" ]"
  if [ -f "$f" ] && head -n 1 "$f" | grep -Eq '^#!.*(bash|/sh)'; then
    check "scripts/$s bash -n" "bash -n \"\$f\" 2>/dev/null"
  fi
done
check "scripts/lib.sh is an unchanged copy of references/verify-lib.sh" "cmp -s \"\$skill/scripts/lib.sh\" \"\$lib\""

# --- feature map ----------------------------------------------------------------------
readme="$skill/features/README.md"
smoke="$( [ -f "$readme" ] && sed -nE 's/^Smoke journey:[[:space:]]*`?([a-z0-9-]+)`?[[:space:]]*$/\1/p' "$readme" | head -n 1)"
check "smoke journey line in features/README.md" "[ -n \"\$smoke\" ]"
[ -n "$smoke" ] && check "smoke journey file features/$smoke.md" "[ -f \"\$skill/features/\$smoke.md\" ]"

count=0
want_h2="$(printf '%s\n' "Sub-features" "How to get to it (user POV)" "Driving it with" "Gotchas")"
for f in "$skill"/features/*.md; do
  [ -f "$f" ] || continue
  name="$(basename "$f" .md)"
  [ "$name" = README ] && continue
  if ! printf '%s\n' "$name" | grep -Eq '^[a-z0-9-]+$'; then bad "feature name $name matches ^[a-z0-9-]+\$"; continue; fi
  count=$((count + 1))
  got_h2="$(h2s "$f" | sed -E 's/^Driving it with .+$/Driving it with/')"
  check "$name sections (Sub-features, How to get to it (user POV), Driving it with <harness>, Gotchas)" "[ \"\$got_h2\" = \"\$want_h2\" ]"
done
check "3-5 feature files (found $count)" "[ $count -ge 3 ] && [ $count -le 5 ]"

# --- hygiene --------------------------------------------------------------------------
if [ -d "$skill" ]; then
  hits="$(grep -rIlwE 'TODO|TBD|FIXME' "$skill" 2>/dev/null | sed "s|^$root/||")"
  check "no TODO/TBD/FIXME${hits:+ ($(echo $hits))}" "[ -z \"\$hits\" ]"
  ignored="$(find "$skill" -type f -exec git -C "$root" check-ignore {} + 2>/dev/null | sed "s|^$root/||")"
  check "not gitignored${ignored:+ ($(echo $ignored))}" "[ -z \"\$ignored\" ]"
fi

# Claude Code reads .claude/skills; the real folder is .agents/skills/verify.
link="$root/.claude/skills/verify"
if [ -e "$link" ] || [ -L "$link" ]; then
  # Not -L: .claude/skills may itself be a link to .agents/skills.
  check ".claude/skills/verify resolves to .agents/skills/verify" \
    "[ -d \"\$link\" ] && [ \"\$(cd \"\$link\" && pwd -P)\" = \"\$(cd \"\$skill\" 2>/dev/null && pwd -P)\" ]"
  # The link to check: verify itself, or .claude/skills when that folder is the link.
  rel=.claude/skills/verify
  [ -L "$link" ] || { [ -L "$root/.claude/skills" ] && rel=.claude/skills; }
  # An absolute link points into this worktree from every other one.
  [ -L "$root/$rel" ] && check "$rel is a relative link" "readlink \"\$root/\$rel\" | grep -qv '^/'"
  # Exit 1 only: check-ignore exits 128 on a path beyond a symlink.
  check "$rel not gitignored" "git -C \"\$root\" check-ignore -q \"\$rel\"; [ \$? -eq 1 ]"
else
  bad ".claude/skills/verify link exists"
fi

exit $fail
