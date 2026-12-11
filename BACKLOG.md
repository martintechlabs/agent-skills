# Backlog

Deferred improvements surfaced during real-repo validation of the CTO toolkit. None
are blocking; each was consciously kept out of scope to keep PRs focused.

## 1. `weekly-risk-review`: split the pattern catalog into core + stack packs

The anti-pattern catalog is heavily Supabase/Next.js-flavored. The *method* (auth →
money → DB → webhooks → cron → integrations, each with grep targets) generalizes
fine, but the concrete grep strings don't: the Rails/Django subsection is thin and
there's no tRPC/GraphQL coverage at all, so a reviewer on a non-Supabase repo gets
much less leverage.

**Do:** restructure into a stack-agnostic core (the questions to ask at each surface)
plus stack packs — Supabase, Rails, Django, Prisma, tRPC/GraphQL — so a non-Supabase
repo isn't reviewed with Supabase greps. *Biggest remaining item.*

## 2. `delivery-health/references/signals.md`: review-coverage fetch + concentration denominator

- The bulk `gh pr list --json …,reviews` call **times out (502/504)** on active
  repos because the `reviews` field payload is heavy. Document a fallback: pull
  `reviewDecision` in bulk (cheap) and fetch full reviews per-PR or via a sample.
  Flag that this is the one signal that doesn't window cleanly for trend use.
- **Bus-factor / concentration:** report human contributor concentration on a
  **human-only denominator**. A changing bot-authorship share between periods
  mechanically moves the human top-author share (a denominator artifact, not the lead
  dev doing more) — `signals.md §7` says "report bot share separately" but doesn't
  connect it to this distortion.

## 3. Diffability stamps for `evaluation-trend`

Each evaluation skill's output should stamp **date + commit SHA + skill version** and
keep section/dimension/signal labels stable across versions, so `evaluation-trend`
gets cleanly comparable inputs. The trend skill degrades gracefully without them
(it flags the comparison "approximate"), but the stamps remove that caveat.

## 4. (Optional) `skills.sh.json` grouping

Done — all seven skills are grouped under "CTO toolkit". Listed here only as a marker
that the grouping decision was made deliberately; revisit if the suite grows enough to
warrant sub-groups.

## 5. `github-lockdown`: ignore org-level rulesets when finding its own

`find_ruleset_id` lists `repos/<repo>/rulesets`, which includes parent (org) rulesets by
default. If an org has a ruleset that is also named `github-lockdown`, the script matches it
by name and tries to `PUT repos/<repo>/rulesets/<org-id>`. **Do:** pass
`includes_parents=false` or filter on `source_type == "Repository"`. Found while fixing the
read-back verify step.

## 6. `create-verify-skill`: record a "starting" state during `launch` setup

Found in a live run against a private Next.js + Neon app (2026-12-11). `launch` records its pid only just before
`exec`, so during its setup steps (sync, migrations, account, build; tens of seconds)
`doctor` says "not running" and a second `launch` in the same worktree is not refused. The
two would race on the port and the record. Fix: have `verify-lib.sh` record a "starting"
state at the top of `launch`, then record again before `exec`; `doctor` reports "launch in
setup". Low risk today: one agent drives one worktree.

## 7. `create-verify-skill`: lib edge cases declined in review

- `verify_db_name` maps worktree names that differ only by case or punctuation
  (`Feature.Login-2`, `feature_login_2`) to the same database name, and two 70-character
  names that differ only at the end collide after the 63 cut. **Do:** append a short
  `cksum` of the worktree path when this bites. Unlikely with Orca's generated names.
- When the recorded top pid has died but a descendant still holds the port, `cleanup` is
  silent. **Do:** after `verify_stop`, warn (read-only) when the recorded port still answers.
- `verify_stop` lists the tree once, before TERM. A child that a SIGTERM handler or a
  supervisor starts during the 10-second grace is not in the list and keeps running
  (Codex review, PR #58). **Do:** while the top pid lives, list its descendants again in
  the wait loop and add new ones, with their start times, before KILL. The port warning
  above would also catch it.
