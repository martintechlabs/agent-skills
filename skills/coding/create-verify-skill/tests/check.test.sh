#!/usr/bin/env bash
# Tests for scripts/check.sh. Each case builds a generated verify skill in a temp git repo
# (never committed: a file named SKILL.md outside skills/<category>/<name>/ fails the repo guard).
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
check="$here/../scripts/check.sh"
example="$here/../references/feature-map-example"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail=0
n=0

# check.sh parses the frontmatter with `npx yaml`; these fakes keep the tests offline. They
# prove only check.sh's branches; the real parser was checked by hand.
mkdir -p "$tmp/bin" "$tmp/bin-offline"
cat >"$tmp/bin/npx" <<'SH'
#!/usr/bin/env bash
# Fails like the real parser on an unclosed flow sequence ("metadata: ["); else it parses.
! grep -qE '^[a-z]+: \[$'
SH
printf '#!/usr/bin/env bash\necho "npm error network" >&2\nexit 1\n' >"$tmp/bin-offline/npx"
chmod +x "$tmp/bin/npx" "$tmp/bin-offline/npx"
npx_bin="$tmp/bin"

make_good() { # make_good <dir>
  local d="$1" s="$1/.agents/skills/verify"
  mkdir -p "$s/scripts" "$s/features" "$d/.claude/skills"
  git -C "$d" init -q
  cat >"$s/SKILL.md" <<'MD'
---
name: verify
description: >-
  Drive Tally (a team expense tracker) in a browser and from its CLI, as a member does.
  Use to prove a change to sign-in, expenses or export works in the running app.
---

# Verify: Tally

## Launch

Run `scripts/launch` in the background.

## Doctor

Run `scripts/doctor`.

## Drive

Follow `features/README.md`.

## Evidence

Write proof into `$VERIFY_EVIDENCE_DIR`.

## Cleanup

Run `scripts/cleanup`.

## Helpers

`scripts/lib.sh`: process tracking, sourced by the scripts.
MD
  for f in launch doctor cleanup; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$s/scripts/$f"
    chmod +x "$s/scripts/$f"
  done
  cp "$here/../references/verify-lib.sh" "$s/scripts/lib.sh"
  cp "$example"/*.md "$s/features/"
  ln -s ../../.agents/skills/verify "$d/.claude/skills/verify"
}

# expect <exit> <test name> <expected substring or "-" for "no not ok line"> <mutation...>
expect() {
  local want="$1" name="$2" needle="$3"; shift 3
  n=$((n + 1))
  local d="$tmp/case$n"
  mkdir -p "$d"
  make_good "$d"
  (cd "$d/.agents/skills/verify" && eval "$*") >/dev/null 2>&1
  local out got
  out="$(PATH="$npx_bin:$PATH" bash "$check" "$d" 2>&1)"; got=$?
  if [ "$got" -ne "$want" ]; then
    echo "not ok $name (exit $got, want $want)"; printf '%s\n' "$out" | grep '^not ok' | sed 's/^/    /'; fail=1; return
  fi
  if [ "$needle" = "-" ]; then
    if printf '%s\n' "$out" | grep -q '^not ok'; then echo "not ok $name (unexpected not ok)"; fail=1; return; fi
  elif ! printf '%s\n' "$out" | grep -qF -- "$needle"; then
    echo "not ok $name (no line containing [$needle])"; printf '%s\n' "$out" | sed 's/^/    /'; fail=1; return
  fi
  echo "ok   $name"
}

expect 0 "good fixture passes" - ":"
expect 1 "missing SKILL.md fails" "not ok SKILL.md exists" "rm SKILL.md"
expect 1 "wrong name fails" "not ok frontmatter name: verify" "sed -i.bak 's/^name: verify$/name: verify-tally/' SKILL.md && rm SKILL.md.bak"
expect 1 "missing description fails" "not ok frontmatter description" "awk 'BEGIN{skip=0} /^description:/{skip=1;next} skip && /^  /{next} {skip=0; print}' SKILL.md > x && mv x SKILL.md"
expect 1 "plain description fails (may not parse as YAML)" "not ok frontmatter description" "awk '/^description:/{print \"description: Drive Tally: sign in\"; skip=1; next} skip && /^  /{next} {skip=0; print}' SKILL.md > x && mv x SKILL.md"
expect 1 "empty block description fails" "not ok frontmatter description" "awk '/^description:/{print; skip=1; next} skip && /^  /{next} {skip=0; print}' SKILL.md > x && mv x SKILL.md"
expect 1 "misordered sections fail" "not ok sections in order" "sed -i.bak -e 's/^## Launch$/## TMP/' -e 's/^## Doctor$/## Launch/' -e 's/^## TMP$/## Doctor/' SKILL.md && rm SKILL.md.bak"
expect 1 "non-executable script fails" "not ok scripts/doctor executable" "chmod -x scripts/doctor"
expect 1 "script syntax error fails" "not ok scripts/launch bash -n" "echo 'if then' >> scripts/launch"
expect 1 "no smoke line fails" "not ok smoke journey line" "grep -v '^Smoke journey:' features/README.md > x && mv x features/README.md"
expect 1 "smoke file missing fails" "not ok smoke journey file" "sed -i.bak 's/^Smoke journey: .*/Smoke journey: checkout/' features/README.md && rm features/README.md.bak"
expect 1 "two features fail" "not ok 3-5 feature files" "rm features/export-cli.md"
expect 1 "six features fail" "not ok 3-5 feature files" "for i in 1 2 3; do cp features/add-expense.md features/extra-\$i.md; done"
expect 1 "bad feature name fails" "not ok feature name Add_Expense" "mv features/add-expense.md features/Add_Expense.md"
expect 1 "missing feature section fails" "not ok add-expense sections" "sed -i.bak '/^## Gotchas$/d' features/add-expense.md && rm features/add-expense.md.bak"
expect 1 "TODO fails" "not ok no TODO/TBD/FIXME" "echo 'TODO: finish' >> features/sign-in.md"
expect 1 "gitignored skill fails" "not ok not gitignored" "echo '.agents/' > ../../../.gitignore"
expect 1 "dangling symlink fails" "not ok .claude/skills/verify resolves" "rm ../../../.claude/skills/verify && ln -s ../../nowhere ../../../.claude/skills/verify"
expect 0 "linked .claude/skills folder passes" - "rm -r ../../../.claude/skills && ln -s ../.agents/skills ../../../.claude/skills"
expect 1 "absolute link fails" "not ok .claude/skills/verify is a relative link" "rm ../../../.claude/skills/verify && ln -s \"\$PWD\" ../../../.claude/skills/verify"
expect 1 "gitignored link fails" "not ok .claude/skills/verify not gitignored" "echo '.claude/' > ../../../.gitignore"
expect 1 "missing link fails" "not ok .claude/skills/verify link exists" "rm -r ../../../.claude"
expect 1 "absolute .claude/skills link fails" "not ok .claude/skills is a relative link" "rm -r ../../../.claude/skills && ln -s \"\$(cd .. && pwd)\" ../../../.claude/skills"
expect 1 "gitignored .claude/skills link fails" "not ok .claude/skills not gitignored" "rm -r ../../../.claude/skills && ln -s ../.agents/skills ../../../.claude/skills && echo '.claude/' > ../../../.gitignore"
expect 1 "unterminated frontmatter fails" "not ok frontmatter closed by ---" "awk 'NR > 1 && /^---\$/ && !done {done = 1; next} {print}' SKILL.md > x && mv x SKILL.md"
expect 1 "mismatched name quotes fail" "not ok frontmatter name: verify" "sed -i.bak \"s/^name: verify\$/name: \\\"verify'/\" SKILL.md && rm SKILL.md.bak"
expect 0 "good frontmatter parses as YAML" "ok   frontmatter parses as YAML" ":"
expect 1 "invalid YAML frontmatter fails" "not ok frontmatter parses as YAML" "awk '{print} /^name: verify\$/ {print \"metadata: [\"}' SKILL.md > x && mv x SKILL.md"
npx_bin="$tmp/bin-offline"
expect 0 "YAML parse skipped, not failed, when npx cannot run" "ok   frontmatter YAML parse skipped" ":"
npx_bin="$tmp/bin"
expect 1 "missing Helpers section fails" "not ok sections in order" "sed -i.bak '/^## Helpers$/d' SKILL.md && rm SKILL.md.bak"
expect 1 "changed lib.sh fails" "not ok scripts/lib.sh is an unchanged copy" "echo '# local edit' >> scripts/lib.sh"
expect 1 "missing lib.sh fails" "not ok scripts/lib.sh is an unchanged copy" "rm scripts/lib.sh"

exit $fail
