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
# Closeout-evaluator findings: cases where the first version narrowed on a guess
# ============================================================================
commit_all() { git -C "$proj" add -A; git -C "$proj" commit -q -m "$1"; }

# AC-2 (CLI): a rename counts at both ends — the source area must not be dropped
new_repo
git -C "$proj" mv lockfile packages/api/moved.txt; commit_all rename
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-2 (CLI): rename out of an unscoped path narrowed the gate: $out"
new_repo
git -C "$proj" mv packages/web/f.txt packages/api/moved.txt; commit_all rename
out="$(gate)"
assert_contains "$out" "make test-web" "AC-2 (CLI): rename source area selected"
assert_contains "$out" "make test-api" "AC-2 (CLI): rename destination area selected"

# AC-2 (CLI): project dir below the git root — a change outside it is not silently dropped
mono="$tmp/mono"; rm -rf "$mono"; mkdir -p "$mono/sibling"
git -C "$mono" init -q; git -C "$mono" checkout -q -b main
git -C "$mono" config user.email t@example.invalid; git -C "$mono" config user.name t
proj="$mono/proj"; mkdir -p "$proj/packages/api"; zones
echo base > "$proj/packages/api/f.txt"; echo base > "$mono/sibling/f.txt"
git -C "$mono" add -A; git -C "$mono" commit -q -m base; git -C "$mono" checkout -q -b work
echo changed >> "$proj/packages/api/f.txt"; git -C "$mono" add -A; git -C "$mono" commit -q -m c1
out="$(gate)"
[[ "$out" == "make test-api" ]] || fail "AC-2 (CLI): project below the git root not resolved: $out"
echo changed >> "$mono/sibling/f.txt"; git -C "$mono" add -A; git -C "$mono" commit -q -m c2
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-2 (CLI): change outside the project dir was dropped: $out"
proj="$tmp/proj"

# AC-3 (CLI): keys outside the machine block are documentation, not configuration
new_repo
write_block </dev/null
printf '\nExample:\n\n```\ngate[packages/api]: make test-api\ngate[site]: none\n```\n' >> "$proj/.claude/rules/lcd-conventions.md"
commit_all "no zones, prose example"
change site/f.txt
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-3 (CLI): an example outside the machine block was read as a key: $out"

# AC-3 (CLI): the shipped template, placeholders filled and nothing else, declares no area gates
new_repo
sed -E 's/<[A-Z][A-Z_]*>/x/g' "$PLUGIN_ROOT/templates/lcd-conventions.md" > "$proj/.claude/rules/lcd-conventions.md"
commit_all "template conventions"
change site/f.txt
out="$(gate)"
[[ "$out" == "x" ]] || fail "AC-3 (CLI): the filled-in template selects something other than its full gate: $out"

# AC-4 (CLI): an empty area value never narrows to nothing
new_repo
write_block <<'BLOCK'
gate[packages/api]:
BLOCK
commit_all "empty value"; change packages/api/f.txt
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): empty area value narrowed the gate: $out"

# AC-4 (CLI): no machine block markers (unreadable block) → full gate
new_repo
printf 'gate: make test-all\ngate[packages/api]: make test-api\n' > "$proj/.claude/rules/lcd-conventions.md"
commit_all "no markers"; change packages/api/f.txt
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): keys without a machine block were trusted: $out"

# AC-4 (CLI): CRLF conventions file — commands come out clean, `none` still means none
new_repo
zones; sedi $'s/$/\r/' "$proj/.claude/rules/lcd-conventions.md"; commit_all crlf
change packages/api/f.txt
out="$(gate)"
[[ "$out" == "make test-api" ]] || fail "AC-4 (CLI): CRLF leaked into the command: $(printf '%q' "$out")"
new_repo
zones; sedi $'s/$/\r/' "$proj/.claude/rules/lcd-conventions.md"; commit_all crlf
change site/f.txt
out="$(gate)"
[[ -z "$out" ]] || fail "AC-4 (CLI): CRLF turned 'none' into a command: $(printf '%q' "$out")"

# AC-4 (CLI): default comparison base — the remote default branch; none → full gate
new_repo
change packages/api/f.txt
out="$(bash "$PLUGIN_BIN/lcd-gate.sh" "$proj" 2>"$tmp/err")"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): no base and no remote narrowed the gate: $out"
git -C "$proj" update-ref refs/remotes/origin/main main
out="$(bash "$PLUGIN_BIN/lcd-gate.sh" "$proj" 2>"$tmp/err")"
[[ "$out" == "make test-api" ]] || fail "AC-4 (CLI): origin/main not used as the default base: $out"

# AC-6 (CLI): key spelling is normalised — a trailing slash or ./ never drops a dependency
new_repo
write_block <<'BLOCK'
gate[./packages/core/]: make test-core
gate[packages/api]: make test-api
gate-also[packages/core]: packages/api/
BLOCK
commit_all spelling; change packages/core/f.txt
out="$(gate)"
assert_contains "$out" "make test-core" "AC-6 (CLI): area with a decorated key selected"
assert_contains "$out" "make test-api" "AC-6 (CLI): dependency found despite key spelling"

# AC-6 (CLI): dependency chains are followed, and an inner area inherits the outer one's
new_repo
write_block <<'BLOCK'
gate[packages/core]: make test-core
gate[packages/api]: make test-api
gate[packages/web]: make test-web
gate[packages/web/admin]: make test-admin
gate-also[packages/core]: packages/api
gate-also[packages/api]: packages/web
BLOCK
commit_all chain; change packages/core/f.txt
out="$(gate)"
assert_contains "$out" "make test-api" "AC-6 (CLI): first hop selected"
assert_contains "$out" "make test-web" "AC-6 (CLI): second hop of a chain selected"
new_repo
write_block <<'BLOCK'
gate[packages/core]: make test-core
gate[packages/web]: make test-web
gate[packages/web/admin]: make test-admin
gate-also[packages/web]: packages/core
BLOCK
commit_all nested; change packages/web/admin/f.txt
out="$(gate)"
assert_contains "$out" "make test-admin" "AC-6 (CLI): inner area selected"
assert_contains "$out" "make test-core" "AC-6 (CLI): outer area's dependency inherited"

# ============================================================================
# Second evaluator pass: block boundaries, duplicate keys, odd values
# ============================================================================
raw_conv() { mkdir -p "$proj/.claude/rules"; cat > "$proj/.claude/rules/lcd-conventions.md"; }

# AC-4 (CLI): a machine block with no end marker is unreadable — its keys are not trusted
new_repo
raw_conv <<'CONV'
<!-- lcd-conventions:v1 -->
artifact-root: docs/lcd
gate: make test-all
gate[packages/api]: make test-api

Example:
gate[site]: none
CONV
commit_all "no end marker"; change site/f.txt
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): unterminated block narrowed the gate: '$out'"

# AC-4 (CLI): the block ends at its first end marker, even when later prose names the start marker
new_repo
raw_conv <<'CONV'
<!-- lcd-conventions:v1 -->
artifact-root: docs/lcd
gate: make test-all
gate[packages/api]: make test-api
<!-- /lcd-conventions -->

The block starts at `<!-- lcd-conventions:v1 -->`. Example:
gate[site]: none
CONV
commit_all "marker in prose"; change site/f.txt
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): prose after the block was read as keys: '$out'"

# AC-4 (CLI): `gate` outside the block still gives the full gate, never nothing
new_repo
raw_conv <<'CONV'
gate: make test-all
<!-- lcd-conventions:v1 -->
gate[packages/api]: make test-api
<!-- /lcd-conventions -->
CONV
commit_all "gate outside block"; change packages/api/f.txt
out="$(gate)"; code=$?
assert_exit 0 "$code" "AC-4 (CLI): gate key outside the block exits 0"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): gate key outside the block did not give the full gate: '$out'"

# AC-4 (CLI): the same area declared twice with different commands is ambiguous → full gate
new_repo
write_block <<'BLOCK'
gate[site]: none
gate[site/]: make test-site
BLOCK
commit_all dup; change site/f.txt
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-4 (CLI): duplicate area key narrowed the gate: '$out'"

# AC-4 (CLI): prefixes are compared as text (1.0 is not 1), and a tab in a command survives
new_repo
mkdir -p "$proj/1"; echo base > "$proj/1/f.txt"
write_block <<BLOCK
gate[1.0]: none
gate[1]: make test-one$(printf '\t')--all
BLOCK
commit_all numeric; change 1/f.txt
out="$(gate)"
[[ "$out" == "make test-one$(printf '\t')--all" ]] || fail "AC-4 (CLI): numeric-looking prefix or tabbed command mishandled: $(printf '%q' "$out")"

# AC-6 (CLI): several gate-also lines for one area all count
new_repo
write_block <<'BLOCK'
gate[packages/core]: make test-core
gate[packages/api]: make test-api
gate[packages/web]: make test-web
gate-also[packages/core]: packages/api
gate-also[packages/core/]: packages/web
BLOCK
commit_all "two also lines"; change packages/core/f.txt
out="$(gate)"
assert_contains "$out" "make test-api" "AC-6 (CLI): first gate-also line applied"
assert_contains "$out" "make test-web" "AC-6 (CLI): second gate-also line for the same area applied"

# AC-2 (CLI): diff.relative in the repo config does not hide a change outside the project dir
mono="$tmp/mono2"; rm -rf "$mono"; mkdir -p "$mono/other"
git -C "$mono" init -q; git -C "$mono" checkout -q -b main
git -C "$mono" config user.email t@example.invalid; git -C "$mono" config user.name t
git -C "$mono" config diff.relative true
proj="$mono/proj"; mkdir -p "$proj/packages/api"; zones
echo base > "$proj/packages/api/f.txt"; echo base > "$mono/other/f.txt"
git -C "$mono" add -A; git -C "$mono" commit -q -m base; git -C "$mono" checkout -q -b work
echo changed >> "$mono/other/f.txt"; git -C "$mono" add -A; git -C "$mono" commit -q -m c
echo new > "$proj/packages/api/new.txt"
out="$(gate)"
[[ "$out" == "make test-all" ]] || fail "AC-2 (CLI): diff.relative hid a change outside the project dir: '$out'"
proj="$tmp/proj"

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

doctor_block <<'BLOCK'
gate[packages/api]: pnpm --filter @acme/jest-utils test
gate[./packages/web/]: vitest --run packages/web
gate-also[packages/web]: packages/api/
BLOCK
out="$(doctor)"; code=$?
assert_exit 0 "$code" "AC-7 (CLI): a package named like a runner, --run, and decorated keys all pass
$out"

doctor_block <<'BLOCK'
gate[packages/api]: vitest run packages/api
gate-also[packages/gone]: packages/api
BLOCK
out="$(doctor)"; code=$?
assert_exit 1 "$code" "AC-7 (CLI): gate-also for a missing path fails"

doctor_block <<'BLOCK'
gate[packages/api]:
BLOCK
out="$(doctor)"; code=$?
assert_exit 1 "$code" "AC-7 (CLI): empty area gate fails"

doctor_block <<'BLOCK'
gate[packages/api]: none
gate[packages/api/]: vitest run packages/api
BLOCK
out="$(doctor)"; code=$?
assert_exit 1 "$code" "AC-7 (CLI): an area declared twice fails"
assert_contains "$out" "declared more than once" "AC-7 (CLI): names the duplicate area"

doctor_block <<'BLOCK'
gate[packages/api]: vitest run packages/api
BLOCK
sedi '/<!-- \/lcd-conventions -->/d' "$dproj/.claude/rules/lcd-conventions.md"
out="$(doctor)"; code=$?
assert_exit 1 "$code" "AC-7 (CLI): area gates in an unterminated block fail"
assert_contains "$out" "end marker" "AC-7 (CLI): explains the unterminated block"

# The shipped template's examples sit outside the machine block: no area-gate output at all.
doctor_block </dev/null
sed -E 's/<[A-Z][A-Z_]*>/vitest run/g' "$PLUGIN_ROOT/templates/lcd-conventions.md" > "$dproj/.claude/rules/lcd-conventions.md"
out="$(doctor)"
assert_not_contains "$out" "key 'gate[" "AC-7 (CLI): template examples are not read as area gates"
assert_not_contains "$out" "key 'gate-also[" "AC-7 (CLI): template examples are not read as dependencies"

# ============================================================================
# Instruction-text contracts (surface: none) — the wording other phases rely on
# ============================================================================
has() { grep -qF -- "$2" "$PLUGIN_ROOT/$1" || fail "$3: '$2' not found in $1"; }

# AC-8: onboarding infers area gates and writes them without asking the user
has skills/onboard/SKILL.md 'gate[' "AC-8: onboard writes area gates"
has skills/onboard/SKILL.md 'without asking the user' "AC-8: onboard does not ask"
has skills/onboard/SKILL.md 'changed-since mode' "AC-8: onboard prefers the toolchain's own affected mode"
has skills/onboard/SKILL.md 'write no `gate[...]` keys' "AC-8: no clean split writes nothing"
has skills/onboard/SKILL.md 'Say in one line' "AC-8: onboard reports what it inferred"
has skills/onboard/SKILL.md 'change no other key' "AC-8: re-run adds keys only"
has templates/lcd-conventions.md 'gate-also[' "AC-8: template documents the keys"

# AC-9: loop and final task run the resolved gate; the audit keeps one full run
has skills/redgreen-loop/SKILL.md 'lcd-gate.sh' "AC-9: build loop uses the resolver"
has skills/triage/references/lanes.md 'lcd-gate.sh' "AC-9: Quick/Standard checks use the resolver"
has commands/tasks.md 'full `gate`' "AC-9: final task keeps the one full run"
has commands/audit.md 'full gate' "AC-9: audit keeps the full run"

# AC-10: an out-of-selection failure widens the grouping, is logged, never narrows
has commands/audit.md 'gate-also[' "AC-10: audit records the dependency"
has commands/audit.md 'never narrowed' "AC-10: grouping is never narrowed automatically"
has commands/audit.md 'Log a `D-NNN`' "AC-10: the correction is logged as a decision"
has commands/tasks.md 'When the full gate fails' "AC-10: the Deep final task reaches the widening step"

# AC-11: a map change updates the matching area gates
has skills/refine/SKILL.md 'gate-also[' "AC-11: refine keeps area gates in step with the map"

# AC-12: the rule states the interaction principle
has rules/lcd.md 'no real option' "AC-12: rule states the interaction principle"

echo "all gate tests passed"
