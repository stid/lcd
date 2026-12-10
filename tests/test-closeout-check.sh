#!/usr/bin/env bash
# Tests for bin/lcd-closeout-check.sh — the closeout anchor report (work-item closeout-anchor) —
# plus the instruction text that wires it into the closeout contract.
set -uo pipefail
source "$(dirname "$0")/helpers.sh"
PLUGIN_ROOT="$(cd "$PLUGIN_BIN/.." && pwd)"

init_tmpdir
proj="$tmp/proj"
mkdir -p "$proj/.claude/rules" "$proj/src/export" "$proj/src/other" "$proj/lib"
g() { git -C "$proj" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
commit() { g add -A && g commit -q -m "$1"; }
check() { bash "$PLUGIN_BIN/lcd-closeout-check.sh" "$@" "$proj" 2>"$tmp/err"; }
# section <report> <heading-substring> — the lines of one `## ` section
section() { awk -v h="$2" '/^## /{f = index($0, h) > 0; next} f' <<< "$1"; }

git -C "$proj" init -q -b main
cat > "$proj/.claude/rules/lcd-conventions.md" <<'EOF'
<!-- lcd-conventions:v1 -->
artifact-root: docs/lcd
<!-- /lcd-conventions -->
EOF
echo a > "$proj/src/a.ts"; echo o > "$proj/src/other/x.ts"; echo c > "$proj/CLAUDE.md"
commit "base"
g checkout -q -b feat/x

# ---------------------------------------------------------------------------
# A Deep work-item: spec.md + plan.md. The approval point is the commit that adds plan.md.
# ---------------------------------------------------------------------------
deep="$proj/docs/lcd/work/deep"
mkdir -p "$deep"
journal() {  # journal <dir> <boundary-lines>
  cat > "$1/JOURNAL.md" <<EOF
<!-- lcd-resume:v1 -->
## NOW
- **Lane:** Deep
- **Branch:** feat/x

## STEPS
- [ ] S1 — build

## EDIT BOUNDARY (paths this work may touch)
$2
<!-- /lcd-resume -->
EOF
}
journal "$deep" '- `src/export/`
- `{docs,notes}/guide.md`
- `README.md`, `LICENSE`
- `scripts/*.sh`'
cat > "$deep/spec.md" <<'EOF'
# Spec

## Acceptance criteria

**AC-1** (surfaces: CLI): draft wording of the first criterion.

**AC-2** (surfaces: CLI): export writes one row per record
and rejects an empty input with exit 2.

**AC-3** (surfaces: HTTP): the endpoint returns 422 on a bad date.

## Out of scope

- No XLSX export.
- No change to the import path.

## Open questions
EOF
commit "spec draft"
draft="$(g rev-parse HEAD)"
sedi 's/draft wording of the first criterion/the export command exists/' "$deep/spec.md"
commit "spec revised before approval"
echo "# Plan" > "$deep/plan.md"
commit "plan"

# --- AC-1 (CLI): nothing changed since approval → none -------------------------
out="$(check --slug deep --base main)"; code=$?
assert_exit 0 "$code" "AC-1 (CLI): clean report exits 0"
[[ "$(section "$out" "ACs since approval")" == "none" ]] \
  || fail "AC-1 (CLI): unchanged ACs must report none, got:
$out"
# AC-2 (CLI): the edit made before plan.md was added is not a post-approval change
assert_not_contains "$out" "draft wording" "AC-2 (CLI): pre-approval edit is not reported"
assert_not_contains "$out" "note:" "AC-2 (CLI): no caveat when the approval point precedes the code"
# AC-5 (CLI): nothing removed or added yet
[[ "$(section "$out" "Out of scope")" == "none" ]] || fail "AC-5 (CLI): out-of-scope unchanged → none, got:
$out"
[[ "$(section "$out" "EDIT BOUNDARY entries added")" == "none" ]] || fail "AC-5 (CLI): boundary unchanged → none, got:
$out"
# AC-3 (CLI): only artifacts changed so far → none
[[ "$(section "$out" "outside the EDIT BOUNDARY")" == "none" ]] || fail "AC-3 (CLI): artifact-only change → none, got:
$out"

# --- the session drifts: weakens AC-2, drops AC-3, adds AC-4, edits the anchor ------
sedi 's/and rejects an empty input with exit 2\./and accepts any input./' "$deep/spec.md"
sedi '/^\*\*AC-3\*\*/d' "$deep/spec.md"
sedi 's/^## Out of scope$/**AC-4** (surfaces: CLI): a new criterion.\
\
## Out of scope/' "$deep/spec.md"
sedi '/No change to the import path/d' "$deep/spec.md"
journal "$deep" '- `src/export/`
- `{docs,notes}/guide.md`
- `README.md`, `LICENSE`
- `scripts/*.sh`
- `lib/`'
mkdir -p "$proj/docs" "$proj/notes"
echo w > "$proj/src/export/w.ts"; echo y > "$proj/lib/y.ts"
echo g > "$proj/docs/guide.md"; echo g > "$proj/notes/guide.md"; echo r > "$proj/README.md"
mkdir -p "$proj/scripts"; echo s > "$proj/scripts/run.sh"; echo p > "$proj/scripts/run.py"
g mv "$proj/src/a.ts" "$proj/src/export/a.ts"
commit "work"
echo changed >> "$proj/src/other/x.ts"          # uncommitted, outside
echo s > "$proj/stray.txt"                      # untracked, outside
echo k > "$proj/.claude/extra.md"               # never listed
echo c2 >> "$proj/CLAUDE.md"                    # never listed

out="$(check --slug deep --base main)"; code=$?
assert_exit 0 "$code" "AC-1 (CLI): a report with findings still exits 0"
acs="$(section "$out" "ACs since approval")"
assert_contains "$acs" "CHANGED AC-2" "AC-1 (CLI): weakened AC is CHANGED"
assert_contains "$acs" "rejects an empty input with exit 2" "AC-1 (CLI): CHANGED shows the approved wording (continuation line)"
assert_contains "$acs" "accepts any input" "AC-1 (CLI): CHANGED shows the current wording"
assert_contains "$acs" "REMOVED AC-3" "AC-1 (CLI): dropped AC is REMOVED"
assert_contains "$acs" "returns 422 on a bad date" "AC-1 (CLI): REMOVED shows the approved wording"
assert_contains "$acs" "ADDED AC-4" "AC-1 (CLI): new AC is ADDED"
assert_not_contains "$acs" "AC-1" "AC-1 (CLI): an untouched AC is not listed"

# --- AC-5 (CLI): the anchor's other parts ---------------------------------------
oos="$(section "$out" "Out of scope")"
assert_contains "$oos" "No change to the import path" "AC-5 (CLI): removed out-of-scope line listed"
assert_not_contains "$oos" "No XLSX export" "AC-5 (CLI): kept out-of-scope line not listed"
added="$(section "$out" "EDIT BOUNDARY entries added")"
assert_contains "$added" "lib/" "AC-5 (CLI): boundary entry added since approval listed"
assert_not_contains "$added" "src/export" "AC-5 (CLI): original boundary entry not listed"

# --- AC-3 (CLI): files outside the boundary ---------------------------------------
files="$(section "$out" "outside the EDIT BOUNDARY")"
assert_contains "$files" "- src/other/x.ts" "AC-3 (CLI): uncommitted edit outside the boundary listed"
assert_contains "$files" "- stray.txt" "AC-3 (CLI): untracked file outside the boundary listed"
assert_contains "$files" "- src/a.ts" "AC-3 (CLI): a rename is listed at its old path"
assert_contains "$files" "- scripts/run.py" "AC-3 (CLI): a file the glob entry does not match is listed"
assert_not_contains "$files" "scripts/run.sh" "AC-3 (CLI): a file matching the glob entry is inside the boundary"
for ok in src/export/w.ts src/export/a.ts lib/y.ts docs/guide.md notes/guide.md README.md \
          docs/lcd/ .claude/ CLAUDE.md; do
  assert_not_contains "$files" "$ok" "AC-3 (CLI): $ok is inside the boundary or always allowed"
done

# --- AC-2 (CLI): --since overrides the approval point -------------------------------
out="$(check --slug deep --base main --since "$draft")"
assert_contains "$(section "$out" "ACs since approval")" "CHANGED AC-1" "AC-2 (CLI): --since moves the approval point"
assert_contains "$out" "draft wording" "AC-2 (CLI): --since shows the wording at that ref"

# ---------------------------------------------------------------------------
# A Standard work-item: inline ACs in the JOURNAL, no spec/plan.
# ---------------------------------------------------------------------------
std="$proj/docs/lcd/work/std"
mkdir -p "$std"
journal "$std" '- `src/export/`'
commit "std journal without ACs"
cat >> "$std/JOURNAL.md" <<'EOF'

## Acceptance criteria

**AC-1** (surfaces: CLI): prints the version and exits 0.
EOF
commit "std ACs"
out="$(check --slug std --base main)"
# (this item starts after the deep item's code commits on the same branch, so the caveat fires)
acs="$(section "$out" "ACs since approval")"
[[ "$(head -1 <<< "$acs")" == "none" ]] \
  || fail "AC-2 (CLI): Standard approval point is the first commit carrying an AC, got:
$out"
assert_contains "$acs" "note:" "AC-2 (CLI): code committed before a Standard item's ACs is called out"
assert_contains "$(section "$out" "Out of scope")" "n/a" "AC-5 (CLI): no spec.md → out-of-scope n/a"
sedi 's/prints the version and exits 0\./prints something./' "$std/JOURNAL.md"   # uncommitted
out="$(check --slug std --base main)"
acs="$(section "$out" "ACs since approval")"
assert_contains "$acs" "CHANGED AC-1" "AC-2 (CLI): uncommitted AC edit is compared"
assert_contains "$acs" "prints the version and exits 0" "AC-2 (CLI): Standard shows the approved wording"
g checkout -q -- "$std/JOURNAL.md"

# --- AC-4 (CLI): undecidable sections say UNKNOWN, never none -----------------------
fresh="$proj/docs/lcd/work/fresh"
mkdir -p "$fresh"
journal "$fresh" '- `<path>`'
cat >> "$fresh/JOURNAL.md" <<'EOF'

**AC-1** (surfaces: CLI): not committed yet.
EOF
out="$(check --slug fresh --base main)"; code=$?
assert_exit 0 "$code" "AC-4 (CLI): UNKNOWN sections still exit 0"
acs="$(section "$out" "ACs since approval")"
assert_contains "$acs" "UNKNOWN" "AC-4 (CLI): uncommitted ACs have no approval point"
assert_not_contains "$acs" "none" "AC-4 (CLI): no approval point must not read as none"
files="$(section "$out" "outside the EDIT BOUNDARY")"
assert_contains "$files" "UNKNOWN" "AC-4 (CLI): an empty boundary is UNKNOWN"
assert_not_contains "$files" "none" "AC-4 (CLI): an empty boundary must not read as none"
rm -rf "$fresh"

out="$(check --slug deep --base no-such-ref)"; code=$?
assert_exit 0 "$code" "AC-4 (CLI): bad base still exits 0"
files="$(section "$out" "outside the EDIT BOUNDARY")"
assert_contains "$files" "UNKNOWN" "AC-4 (CLI): an unresolvable base is UNKNOWN"
assert_not_contains "$files" "none" "AC-4 (CLI): an unresolvable base must not read as none"
out="$(check --slug deep --base main --since no-such-ref)"
for sec in "ACs since approval" "Out of scope" "EDIT BOUNDARY entries added"; do
  body="$(section "$out" "$sec")"
  assert_contains "$body" "UNKNOWN" "AC-4 (CLI): an unresolvable --since makes '$sec' UNKNOWN"
  assert_not_contains "$body" "none" "AC-4 (CLI): an unresolvable --since must not read as none in '$sec'"
done
# --since a commit where spec.md did not exist yet: nothing to compare the scope against
out="$(check --slug deep --base main --since main)"
body="$(section "$out" "Out of scope")"
assert_contains "$body" "UNKNOWN" "AC-4 (CLI): no spec at the approval point → out-of-scope UNKNOWN"
assert_not_contains "$body" "none" "AC-4 (CLI): no spec at the approval point must not read as none"

internal="$proj/docs/lcd/work/internal"
mkdir -p "$internal"
journal "$internal" '- `src/export/`'
commit "internal item"
out="$(check --slug internal --base main)"
assert_contains "$(section "$out" "ACs since approval")" "no ACs declared" "AC-4 (CLI): a work-item without ACs says so"

nogit="$tmp/nogit"
cp -R "$proj" "$nogit"; rm -rf "$nogit/.git"
out="$(bash "$PLUGIN_BIN/lcd-closeout-check.sh" --slug deep "$nogit" 2>/dev/null)"; code=$?
assert_exit 0 "$code" "AC-4 (CLI): not a git work tree still exits 0"
for sec in "ACs since approval" "Out of scope" "EDIT BOUNDARY entries added" "outside the EDIT BOUNDARY"; do
  body="$(section "$out" "$sec")"
  assert_contains "$body" "UNKNOWN" "AC-4 (CLI): no git → '$sec' UNKNOWN"
  assert_not_contains "$body" "none" "AC-4 (CLI): no git must not read as none in '$sec'"
done

bash "$PLUGIN_BIN/lcd-closeout-check.sh" "$proj" >/dev/null 2>&1; code=$?
assert_exit 2 "$code" "AC-4 (CLI): missing --slug is a usage error"
bash "$PLUGIN_BIN/lcd-closeout-check.sh" --slug nope "$proj" >/dev/null 2>&1; code=$?
assert_exit 1 "$code" "AC-4 (CLI): missing JOURNAL exits 1"
mkdir -p "$tmp/bare"
bash "$PLUGIN_BIN/lcd-closeout-check.sh" --slug deep "$tmp/bare" >/dev/null 2>&1; code=$?
assert_exit 1 "$code" "AC-4 (CLI): un-onboarded project exits 1"

# ---------------------------------------------------------------------------
# Evaluator findings (closeout-anchor): shapes a real project produces
# ---------------------------------------------------------------------------
# An AC written as a lead sentence plus a list after a blank line: the list is part of the AC.
# AC lines written `**AC-2:** …` or as a bullet are still ACs. The section may be headed
# `### Out-of-scope` or `## Non-goals`.
loose="$proj/docs/lcd/work/loose"
mkdir -p "$loose"
journal "$loose" '- `src/export/`'
cat > "$loose/spec.md" <<'EOF'
## Acceptance criteria

**AC-1** (surfaces: CLI): export:

- Given an empty input
- Then exit 2

**AC-2:** the colon form of a criterion.

- **AC-3** (surfaces: CLI): the bullet form of a criterion.

### Out-of-scope

- No streaming.
EOF
echo "# Plan" > "$loose/plan.md"
commit "loose item"
sedi 's/- Then exit 2/- Then exit 0/' "$loose/spec.md"
sedi 's/the colon form of a criterion/the colon form, weakened/' "$loose/spec.md"
sedi 's/the bullet form of a criterion/the bullet form, weakened/' "$loose/spec.md"
sedi '/No streaming/d' "$loose/spec.md"
out="$(check --slug loose --base main)"
acs="$(section "$out" "ACs since approval")"
assert_contains "$acs" "CHANGED AC-1" "AC-1 (CLI): a list after a blank line is part of the AC"
assert_contains "$acs" "Then exit 2" "AC-1 (CLI): the approved list item is shown"
assert_contains "$acs" "CHANGED AC-2" "AC-1 (CLI): the colon form is read as an AC"
assert_contains "$acs" "CHANGED AC-3" "AC-1 (CLI): the bullet form is read as an AC"
assert_contains "$(section "$out" "Out of scope")" "No streaming" "AC-5 (CLI): a '### Out-of-scope' section is read"
g checkout -q -- "$loose/spec.md"
sedi 's/^### Out-of-scope$/## Non-goals/' "$loose/spec.md"
g add -A; g commit -q --amend --no-edit
sedi '/No streaming/d' "$loose/spec.md"
out="$(check --slug loose --base main)"
assert_contains "$(section "$out" "Out of scope")" "No streaming" "AC-5 (CLI): a '## Non-goals' section is read"
g checkout -q -- "$loose/spec.md"
# a spec with no such section at the approval point cannot report none
printf '## Acceptance criteria\n\n**AC-1** (surfaces: CLI): one.\n' > "$loose/spec.md"
g add -A; g commit -q --amend --no-edit
out="$(check --slug loose --base main)"
body="$(section "$out" "Out of scope")"
assert_contains "$body" "UNKNOWN" "AC-4 (CLI): no out-of-scope section at the approval point is UNKNOWN"
assert_not_contains "$body" "none" "AC-4 (CLI): no out-of-scope section must not read as none"

# The AC file first committed after code: edits before that commit are invisible, so say so.
late="$proj/docs/lcd/work/late"
echo early > "$proj/src/export/early.ts"; commit "code before the journal"
mkdir -p "$late"
journal "$late" '- `src/export/`'
printf '\n**AC-1** (surfaces: CLI): one.\n' >> "$late/JOURNAL.md"
commit "late journal"
out="$(check --slug late --base main)"
assert_contains "$(section "$out" "ACs since approval")" "note:" "AC-2 (CLI): code committed before the approval point is called out"

# Trunk-based: the work is committed on the default branch itself, so branch-vs-base is empty.
trunk="$tmp/trunk"
mkdir -p "$trunk/.claude/rules" "$trunk/docs/lcd/work/t" "$trunk/src/export" "$trunk/lib"
gt() { git -C "$trunk" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
git -C "$trunk" init -q -b main
printf 'artifact-root: docs/lcd\n' > "$trunk/.claude/rules/lcd-conventions.md"
echo a > "$trunk/src/export/a.ts"; gt add -A; gt commit -q -m base
journal "$trunk/docs/lcd/work/t" '- `src/export/`'
printf '\n**AC-1** (surfaces: CLI): one.\n' >> "$trunk/docs/lcd/work/t/JOURNAL.md"
gt add -A; gt commit -q -m "journal"
echo x > "$trunk/lib/outside.ts"; echo b >> "$trunk/src/export/a.ts"; gt add -A; gt commit -q -m work
out="$(bash "$PLUGIN_BIN/lcd-closeout-check.sh" --slug t --base main "$trunk" 2>/dev/null)"
files="$(section "$out" "outside the EDIT BOUNDARY")"
assert_contains "$files" "- lib/outside.ts" "AC-3 (CLI): work committed on the base branch is compared from the approval point"
assert_not_contains "$files" "src/export/a.ts" "AC-3 (CLI): in-boundary file on the base branch is not listed"
# no approval point and nothing ahead of the base: the committed change set is unknown
mkdir -p "$trunk/docs/lcd/work/u"
journal "$trunk/docs/lcd/work/u" '- `src/export/`'
gt add -A; gt commit -q -m "internal journal"
out="$(bash "$PLUGIN_BIN/lcd-closeout-check.sh" --slug u --base main "$trunk" 2>/dev/null)"
files="$(section "$out" "outside the EDIT BOUNDARY")"
assert_contains "$files" "UNKNOWN" "AC-4 (CLI): on the base branch with no approval point the change set is UNKNOWN"
assert_not_contains "$files" "none" "AC-4 (CLI): on the base branch with no approval point must not read as none"

# A project below the repo root: untracked files outside the project dir are listed too.
mono="$tmp/mono"
mkdir -p "$mono/pkg/.claude/rules" "$mono/pkg/docs/lcd/work/m" "$mono/pkg/src/export"
gm() { git -C "$mono" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
git -C "$mono" init -q -b main
printf 'artifact-root: docs/lcd\n' > "$mono/pkg/.claude/rules/lcd-conventions.md"
echo r > "$mono/root.txt"; gm add -A; gm commit -q -m base
gm checkout -q -b feat/m
journal "$mono/pkg/docs/lcd/work/m" '- `src/export/`'
printf '\n**AC-1** (surfaces: CLI): one.\n' >> "$mono/pkg/docs/lcd/work/m/JOURNAL.md"
gm add -A; gm commit -q -m journal
echo r2 >> "$mono/root.txt"; echo n > "$mono/root2.txt"; echo i > "$mono/pkg/src/export/in.ts"; echo o > "$mono/pkg/out.ts"
out="$(bash "$PLUGIN_BIN/lcd-closeout-check.sh" --slug m --base main "$mono/pkg" 2>/dev/null)"
files="$(section "$out" "outside the EDIT BOUNDARY")"
assert_contains "$files" "- root.txt (outside the project dir)" "AC-3 (CLI): tracked change outside the project dir listed"
assert_contains "$files" "- root2.txt (outside the project dir)" "AC-3 (CLI): untracked file outside the project dir listed"
assert_contains "$files" "- out.ts" "AC-3 (CLI): project-relative path for a file inside the project dir"
assert_not_contains "$files" "in.ts" "AC-3 (CLI): in-boundary file in a nested project not listed"

# ============================================================================
# Instruction-text contracts (surface: none) — AC-6
# ============================================================================
has() { grep -qF -- "$2" "$PLUGIN_ROOT/$1" || fail "$3: '$2' not found in $1"; }
co=skills/triage/references/closeout.md
has "$co" 'lcd-closeout-check.sh --slug' "AC-6: closeout runs the check"
has "$co" 'before any PR suggestion' "AC-6: the report reaches the user before a PR"
has "$co" 'path to the AC file' "AC-6: the evaluator gets a path, not restated ACs"
# the check comes before the evaluator dispatch in the contract text
c_line="$(grep -n -m1 -F 'lcd-closeout-check.sh --slug' "$PLUGIN_ROOT/$co" | cut -d: -f1)"
e_line="$(grep -n -m1 -F 'dispatch the plugin' "$PLUGIN_ROOT/$co" | cut -d: -f1)"
[[ -n "$c_line" && -n "$e_line" && "$c_line" -lt "$e_line" ]] \
  || fail "AC-6: the check must be described before the evaluator dispatch ($c_line vs $e_line)"
# the check, the evaluator dispatch and the spec fold are three bullets in that order, and the
# "show the user before a PR" instruction belongs to the check's bullet
ln() { grep -n -m1 -F -- "$1" "$PLUGIN_ROOT/$co" | cut -d: -f1; }
first="$(ln '**First — every closeout:**')"; before="$(ln '**Before appending')"; after="$(ln '**After appending')"
show="$(ln 'before any PR suggestion')"
[[ -n "$first" && -n "$before" && -n "$after" && -n "$show" && "$first" -lt "$show" && "$show" -lt "$before" && "$before" -lt "$after" ]] \
  || fail "AC-6: closeout order must be check (with its report shown) → evaluator → fold ($first/$show/$before/$after)"
has "$co" 'never report it as clean' "AC-6: UNKNOWN is not reported as clean"
has agents/lcd-evaluator.md 'Read the ACs yourself' "AC-6: evaluator reads ACs from the files"
has agents/lcd-evaluator.md 'the file wins' "AC-6: the file is authoritative over the dispatch prompt"
has agents/lcd-evaluator.md 'Out of scope' "AC-6: evaluator reads the spec's Out of scope"
has commands/audit.md 'lcd-closeout-check.sh' "AC-6: audit's On PASS names the check"

# ============================================================================
# AC-7 (CLI): a vendored install ships the check, permits it and calls its own copy
# ============================================================================
command -v jq >/dev/null 2>&1 || fail "jq is required for the vendor check"
vsrc="$tmp/vsrc"; vproj="$tmp/vproj"
mkdir -p "$vsrc" "$vproj/.claude/rules" "$vproj/docs/lcd"
cp -R "$PLUGIN_ROOT/bin" "$PLUGIN_ROOT/skills" "$PLUGIN_ROOT/commands" "$PLUGIN_ROOT/agents" \
  "$PLUGIN_ROOT/rules" "$PLUGIN_ROOT/templates" "$PLUGIN_ROOT/hooks" "$PLUGIN_ROOT/docs" \
  "$PLUGIN_ROOT/.claude-plugin" "$PLUGIN_ROOT/CHANGELOG.md" "$vsrc/"
printf 'artifact-root: docs/lcd\n' > "$vproj/.claude/rules/lcd-conventions.md"
printf '# Project\n' > "$vproj/CLAUDE.md"
bash "$vsrc/bin/lcd-vendor.sh" install "$vproj" >"$tmp/vendor.out" 2>&1 \
  || fail "AC-7 (CLI): vendor install failed: $(cat "$tmp/vendor.out")"
[[ -x "$vproj/.claude/lcd/bin/lcd-closeout-check.sh" ]] || fail "AC-7 (CLI): lcd-closeout-check.sh not vendored"
jq -e '.permissions.allow | index("Bash(.claude/lcd/bin/lcd-closeout-check.sh:*)")' \
  "$vproj/.claude/settings.json" >/dev/null || fail "AC-7 (CLI): vendored permissions lack lcd-closeout-check.sh"
grep -qF '.claude/lcd/bin/lcd-closeout-check.sh --slug' "$vproj/.claude/skills/lcd-triage/references/closeout.md" \
  || fail "AC-7 (CLI): vendored closeout.md does not call the vendored script"
has skills/onboard/SKILL.md 'Bash(lcd-closeout-check.sh:*)' "AC-7 (CLI): onboard adds the permission"

echo "ok"
