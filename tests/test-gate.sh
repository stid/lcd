#!/usr/bin/env bash
# Tests for bin/lcd-gate.sh — the change-scoped gate resolver (work-item scoped-gate) — plus
# the doctor checks for the keys it reads and presence assertions for the instruction text
# that depends on it.
set -uo pipefail
source "$(dirname "$0")/helpers.sh"
PLUGIN_ROOT="$(dirname "$PLUGIN_BIN")"

init_tmpdir
proj="$tmp/proj"

write_block() {
  mkdir -p "$proj/.claude/rules"
  {
    echo '<!-- lcd-conventions:v1 -->'
    echo 'artifact-root: docs/lcd'
    echo 'gate: make test-all'
    cat
    echo '<!-- /lcd-conventions -->'
  } > "$proj/.claude/rules/lcd-conventions.md"
}

zones() {
  write_block <<'BLOCK'
gate[packages/api]: make test-api
gate[packages/web]: make test-web BASE={base}
gate[packages/web/admin]: make test-admin
gate[packages/core]: make test-core
gate[site]: none
gate-also[packages/core]: packages/api
BLOCK
}

# Fresh repo on `main` with one commit, then a `work` branch for the change under test.
new_repo() {
  rm -rf "$proj"; mkdir -p "$proj"
  git -C "$proj" init -q
  git -C "$proj" checkout -q -b main
  git -C "$proj" config user.email t@example.invalid
  git -C "$proj" config user.name t
  zones
  mkdir -p "$proj/packages/api" "$proj/packages/web/admin" "$proj/packages/core" \
    "$proj/packages/website" "$proj/site" "$proj/docs/lcd/work/x"
  for d in packages/api packages/web packages/web/admin packages/core packages/website site docs/lcd/work/x; do
    echo base > "$proj/$d/f.txt"
  done
  echo base > "$proj/lockfile"
  git -C "$proj" add -A
  git -C "$proj" commit -q -m base
  git -C "$proj" checkout -q -b work
}

# change <path>… — commit a modification to each path on the work branch
change() {
  local p
  for p in "$@"; do echo changed >> "$proj/$p"; done
  git -C "$proj" add -A
  git -C "$proj" commit -q -m change
}

gate() { bash "$PLUGIN_BIN/lcd-gate.sh" --base main "$@" "$proj" 2>"$tmp/err"; }

# ============================================================================
# AC-1 (CLI): touched areas select exactly their gates
# ============================================================================
new_repo
change packages/api/f.txt packages/web/f.txt
out="$(gate)"; code=$?
assert_exit 0 "$code" "AC-1 (CLI): resolver exits 0"
assert_contains "$out" "make test-api" "AC-1 (CLI): api gate selected"
assert_contains "$out" "make test-web BASE=main" "AC-1 (CLI): web gate selected, {base} substituted"
assert_not_contains "$out" "test-core" "AC-1 (CLI): untouched area not selected"
assert_not_contains "$out" "test-admin" "AC-1 (CLI): untouched nested area not selected"
assert_not_contains "$out" "test-all" "AC-1 (CLI): full gate not selected"
[[ "$(printf '%s\n' "$out" | grep -c .)" -eq 2 ]] || fail "AC-1 (CLI): expected exactly 2 commands, got:
$out"

# Two files in one area → its gate once.
echo more > "$proj/packages/api/g.txt"
out="$(gate)"
[[ "$(printf '%s\n' "$out" | grep -c 'make test-api')" -eq 1 ]] \
  || fail "AC-1 (CLI): gate listed more than once (untracked file in the same area)"

# LCD's own artifacts change in every work-item: they never force the full gate.
new_repo
change packages/api/f.txt docs/lcd/work/x/f.txt
out="$(gate)"
[[ "$out" == "make test-api" ]] || fail "AC-1 (CLI): artifact-root change altered the selection: $out"

# An area declared `none` contributes nothing.
new_repo
change packages/api/f.txt site/f.txt
out="$(gate)"
[[ "$out" == "make test-api" ]] || fail "AC-1 (CLI): none-area changed the selection: $out"
new_repo
change site/f.txt
out="$(gate)"; code=$?
assert_exit 0 "$code" "AC-1 (CLI): none-only change exits 0"
[[ -z "$out" ]] || fail "AC-1 (CLI): none-only change should select nothing, got: $out"
[[ -s "$tmp/err" ]] || fail "AC-1 (CLI): none-only change gives no reason on stderr"

# ============================================================================
# AC-2 (CLI): a file outside every area selects the full gate, nothing narrower
# ============================================================================
new_repo
change packages/api/f.txt lockfile
out="$(gate)"; code=$?
assert_exit 0 "$code" "AC-2 (CLI): resolver exits 0"
[[ "$out" == "make test-all" ]] || fail "AC-2 (CLI): expected only the full gate, got: $out"
[[ -s "$tmp/err" ]] || fail "AC-2 (CLI): no reason on stderr"

# A prefix matches whole path segments: packages/website is not packages/web.
new_repo
change packages/website/f.txt
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-2 (CLI): partial segment matched an area: $out"

# An uncommitted change outside every area counts too.
new_repo
change packages/api/f.txt
echo dirty >> "$proj/lockfile"
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-2 (CLI): uncommitted unmatched change ignored: $out"

# ============================================================================
# AC-3 (CLI): no area gates → full gate, as before this feature
# ============================================================================
new_repo
write_block </dev/null
git -C "$proj" add -A; git -C "$proj" commit -q -m "no zones"
change packages/api/f.txt
out="$(gate)"; code=$?
assert_exit 0 "$code" "AC-3 (CLI): resolver exits 0"
[[ "$out" == "make test-all" ]] || fail "AC-3 (CLI): expected the full gate, got: $out"

# ============================================================================
# AC-4 (CLI): must-not — an undeterminable or empty change set never narrows
# ============================================================================
new_repo
change packages/api/f.txt
out="$(bash "$PLUGIN_BIN/lcd-gate.sh" --base no-such-ref "$proj" 2>"$tmp/err")"; code=$?
assert_exit 0 "$code" "AC-4 (CLI): unknown base exits 0"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): unknown base narrowed the gate: $out"
[[ -s "$tmp/err" ]] || fail "AC-4 (CLI): unknown base gives no reason"

new_repo                                   # work branch with no change at all
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): empty change set narrowed the gate: $out"
[[ -s "$tmp/err" ]] || fail "AC-4 (CLI): empty change set gives no reason"

rm -rf "$proj"; mkdir -p "$proj"; zones    # not under version control
out="$(gate)"; code=$?
assert_exit 0 "$code" "AC-4 (CLI): non-git project exits 0"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): non-git project narrowed the gate: $out"

rm -rf "$proj"; mkdir -p "$proj"           # no conventions: nothing to return, say so loudly
out="$(gate)"; code=$?
assert_exit 1 "$code" "AC-4 (CLI): missing conventions exits 1"
[[ -z "$out" ]] || fail "AC-4 (CLI): missing conventions printed a command: $out"
[[ -s "$tmp/err" ]] || fail "AC-4 (CLI): missing conventions fails silently"

# ============================================================================
# AC-5 (CLI): most specific area wins
# ============================================================================
new_repo
change packages/web/admin/f.txt
out="$(gate)"
[[ "$out" == "make test-admin" ]] || fail "AC-5 (CLI): expected only the inner area's gate, got: $out"

# ============================================================================
# AC-6 (CLI): a recorded dependency adds the dependent area
# ============================================================================
new_repo
change packages/core/f.txt
out="$(gate)"
assert_contains "$out" "make test-core" "AC-6 (CLI): changed area selected"
assert_contains "$out" "make test-api" "AC-6 (CLI): dependent area selected"
assert_not_contains "$out" "test-web" "AC-6 (CLI): unrelated area not selected"
out="$(gate --zones)"
assert_contains "$out" "packages/core" "AC-6 (CLI): --zones lists the changed area"
assert_contains "$out" "packages/api" "AC-6 (CLI): --zones lists the dependent area"
assert_not_contains "$out" "make" "AC-6 (CLI): --zones prints prefixes, not commands"

# ============================================================================
# AC-7 (CLI): doctor validates area gates
# ============================================================================
dproj="$tmp/dproj"
doctor_block() {
  rm -rf "$dproj"; mkdir -p "$dproj/.claude/rules" "$dproj/docs/lcd" "$dproj/packages/api" "$dproj/packages/web"
  touch "$dproj/docs/lcd/MAP.md" "$dproj/docs/lcd/DECISIONS.md"
  printf -- '---\npaths: ["docs/lcd/**/spec.md", "docs/lcd/**/JOURNAL.md"]\n---\n' > "$dproj/.claude/rules/ac-convention.md"
  printf '## LCD\nlcd:triage routes new work.\n' > "$dproj/CLAUDE.md"
  {
    cat <<'BLOCK'
<!-- lcd-conventions:v1 -->
artifact-root: docs/lcd
test-placement: tests/<slug>/<surface>.test.ts
test-discovery-glob: tests/**/*.test.ts
scoped-test: vitest run {path}
bail: vitest run --bail 1 {path}
single-test: vitest run -t '{name}'
gate: vitest run && npx tsc --noEmit
eval: n/a — deterministic project
maintenance-bundle: vitest run; npm outdated
BLOCK
    cat
    echo '<!-- /lcd-conventions -->'
  } > "$dproj/.claude/rules/lcd-conventions.md"
}
doctor() { bash "$PLUGIN_BIN/lcd-doctor.sh" "$dproj" 2>&1; }

doctor_block </dev/null
base_out="$(doctor)"; code=$?
assert_exit 0 "$code" "AC-7 (CLI): project without area gates passes as before"
assert_not_contains "$base_out" "gate[" "AC-7 (CLI): no area-gate output without area gates"

doctor_block <<'BLOCK'
gate[packages/api]: vitest run packages/api
gate[packages/web]: none
gate-also[packages/web]: packages/api
BLOCK
out="$(doctor)"; code=$?
assert_exit 0 "$code" "AC-7 (CLI): valid area gates pass"
assert_contains "$out" "OK   — key 'gate[packages/api]'" "AC-7 (CLI): valid area gate reported OK"

doctor_block <<'BLOCK'
gate[packages/gone]: vitest run packages/gone
BLOCK
out="$(doctor)"; code=$?
assert_exit 1 "$code" "AC-7 (CLI): area gate for a missing path fails"
assert_contains "$out" "FAIL — key 'gate[packages/gone]'" "AC-7 (CLI): names the stale area gate"

doctor_block <<'BLOCK'
gate[packages/api]: vitest run packages/api
gate-also[packages/api]: packages/web
BLOCK
out="$(doctor)"; code=$?
assert_exit 1 "$code" "AC-7 (CLI): gate-also target without its own gate fails"
assert_contains "$out" "FAIL — key 'gate-also[packages/api]'" "AC-7 (CLI): names the dangling dependency"

doctor_block <<'BLOCK'
gate[packages/api]: vitest packages/api
BLOCK
out="$(doctor)"; code=$?
assert_exit 1 "$code" "AC-7 (CLI): watch-mode area gate fails"
assert_contains "$out" "watch" "AC-7 (CLI): explains the watch-mode problem"

# ============================================================================
# Instruction-text contracts (surface: none) — the wording other phases rely on
# ============================================================================
has() { grep -qF -- "$2" "$PLUGIN_ROOT/$1" || fail "$3: '$2' not found in $1"; }

# AC-8: onboarding infers area gates and writes them without asking the user
has skills/onboard/SKILL.md 'gate[' "AC-8: onboard writes area gates"
has skills/onboard/SKILL.md 'without asking the user' "AC-8: onboard does not ask"
has templates/lcd-conventions.md 'gate-also[' "AC-8: template documents the keys"

# AC-9: loop and final task run the resolved gate; the audit keeps one full run
has skills/redgreen-loop/SKILL.md 'lcd-gate.sh' "AC-9: build loop uses the resolver"
has skills/triage/references/lanes.md 'lcd-gate.sh' "AC-9: Quick/Standard checks use the resolver"
has commands/tasks.md 'full `gate`' "AC-9: final task keeps the one full run"
has commands/audit.md 'full gate' "AC-9: audit keeps the full run"

# AC-10: an out-of-selection failure widens the grouping, is logged, never narrows
has commands/audit.md 'gate-also[' "AC-10: audit records the dependency"
has commands/audit.md 'never narrowed' "AC-10: grouping is never narrowed automatically"

# AC-11: a map change updates the matching area gates
has skills/refine/SKILL.md 'gate[' "AC-11: refine keeps area gates in step with the map"

# AC-12: the rule states the interaction principle
has rules/lcd.md 'no real option' "AC-12: rule states the interaction principle"

echo "all gate tests passed"
