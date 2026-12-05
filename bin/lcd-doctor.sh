#!/usr/bin/env bash
# lcd-doctor.sh — validate a project's LCD conventions (the executable form of the
# "sanity checks before trusting this file" checklist in the lcd-conventions template).
#
# Checks the machine block of .claude/rules/lcd-conventions.md plus the artifacts it
# points at. Read-only. Output: one `OK|WARN|FAIL — <check>: <detail>` line per check.
# Exit: 0 when no FAIL (WARNs allowed); 1 otherwise.
#
# Usage: lcd-doctor.sh [project-dir]   (default: $CLAUDE_PROJECT_DIR, else pwd)

set -uo pipefail

proj="${1:-${CLAUDE_PROJECT_DIR:-$(pwd)}}"
conv="$proj/.claude/rules/lcd-conventions.md"
fails=0
warns=0

ok()   { printf 'OK   — %s\n' "$1"; }
warn() { printf 'WARN — %s\n' "$1"; warns=$((warns+1)); }
fail() { printf 'FAIL — %s\n' "$1"; fails=$((fails+1)); }

get_key() { sed -n "s/^$1:[[:space:]]*//p" "$conv" | head -1; }

# Unfilled template placeholders are ALL-CAPS (`<SCOPED_CMD>`); lowercase angle tokens
# (`<slug>`, `<surface>`, `<name>`) are legitimate per-test substitution markers.
is_placeholder() { grep -qE '<[A-Z][A-Z_]*>' <<< "$1"; }

# A key answered with `n/a` (optionally followed by a reason) is FILLED IN, not missing —
# a docs-only project has no test suite, and saying so is the correct answer.
is_na() { grep -qiE '^n/?a\b' <<< "$1"; }

# --- the conventions file itself --------------------------------------------
if [[ ! -f "$conv" ]]; then
  fail "conventions: $conv not found — project is not onboarded (run /lcd:onboard)"
  echo "----"
  echo "doctor: 1 FAIL"
  exit 1
fi
if grep -q '<!-- lcd-conventions:v1 -->' "$conv"; then
  ok "conventions: machine block marker present"
else
  fail "conventions: missing '<!-- lcd-conventions:v1 -->' marker — the suite can't find the machine block"
fi

# --- keys present and placeholder-free ---------------------------------------
required_keys=(artifact-root scoped-test bail single-test gate)
recommended_keys=(test-placement test-discovery-glob eval maintenance-bundle)
for k in "${required_keys[@]}"; do
  v="$(get_key "$k")"
  if [[ -z "$v" ]]; then
    fail "key '$k': missing — the red-green loop / Deep pipeline can't run without it"
  elif is_placeholder "$v"; then
    fail "key '$k': still a placeholder ('$v') — onboarding never filled it in"
  else
    ok "key '$k': $v"
  fi
done
for k in "${recommended_keys[@]}"; do
  v="$(get_key "$k")"
  if [[ -z "$v" ]] || is_placeholder "$v"; then
    warn "key '$k': missing or placeholder — fill it so the suite doesn't have to guess"
  else
    ok "key '$k': $v"
  fi
done

# --- watch-mode commands hang the autonomous loop -----------------------------
for k in scoped-test bail single-test; do
  v="$(get_key "$k")"
  [[ -n "$v" ]] && ! is_placeholder "$v" || continue
  if [[ "$v" == *vitest* && "$v" != *"vitest run"* ]]; then
    fail "key '$k': '$v' — bare vitest enters watch mode; use 'vitest run …'"
  elif [[ "$v" == *jest* && "$v" != *--watchAll=false* && "$v" != *--ci* ]]; then
    fail "key '$k': '$v' — jest watches by default; add '--watchAll=false' (or --ci)"
  fi
done

# --- area gates (change-scoped gate, read by lcd-gate.sh) ----------------------
# Optional `gate[<path-prefix>]:` / `gate-also[<path-prefix>]:` keys, read from the machine
# block only (the template's examples sit outside it). A project without them gets no output
# here and keeps the full gate.
zsep=$'\037'
zone_block="$(tr -d '\r' < "$conv" | awk '
  !s && index($0, "<!-- lcd-conventions:v1 -->") { s = 1; next }
  s && index($0, "<!-- /lcd-conventions -->") { e = 1; exit }
  s { buf = buf $0 "\n" }
  END { if (e) printf "%s", buf }')"
if grep -q '<!-- lcd-conventions:v1 -->' "$conv" && ! grep -q '<!-- /lcd-conventions -->' "$conv" \
  && grep -qE '^gate(-also)?\[' "$conv"; then
  fail "area gates: the machine block has no end marker ('<!-- /lcd-conventions -->') — lcd-gate.sh ignores its keys and runs the full gate"
fi
zone_table="$(awk -v S="$zsep" '
  /^gate(-also)?\[[^]]*\]:/ {
    kind = ($0 ~ /^gate-also\[/) ? "also" : "gate"
    o = index($0, "["); c = index($0, "]:")
    p = substr($0, o + 1, c - o - 1); v = substr($0, c + 2)
    gsub(/^[ \t]+|[ \t]+$/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", p)
    while (sub(/^\.\//, "", p)) {}
    sub(/\/+$/, "", p)
    print kind S p S v
  }' <<< "$zone_block")"
gate_prefixes="$(awk -F"$zsep" '$1 == "gate" { print $2 }' <<< "$zone_table")"
gate_dups="$(sort <<< "$gate_prefixes" | uniq -d)"
# runs_bare <command> <runner> — the runner is invoked as a command word (not a package name
# that merely contains it).
runs_bare() { grep -qE "(^|[[:space:];&|/])$2([[:space:]]|\$)" <<< "$1"; }
while IFS="$zsep" read -r kind p v; do
  [[ -n "$kind" ]] || continue
  if [[ "$kind" == "gate" ]]; then
    if [[ -n "$gate_dups" ]] && grep -qxF -- "$p" <<< "$gate_dups"; then
      fail "key 'gate[$p]': declared more than once — lcd-gate.sh runs the full gate until one line is removed"
    elif [[ ! -e "$proj/$p" ]]; then
      fail "key 'gate[$p]': path '$p' does not exist — the area moved or was removed (update the key, or re-run /lcd:onboard)"
    elif [[ -z "$v" ]] || is_placeholder "$v"; then
      fail "key 'gate[$p]': empty or placeholder — give a command, or 'none' when nothing needs to run"
    elif runs_bare "$v" vitest && [[ "$v" != *"vitest run"* && "$v" != *--run* ]]; then
      fail "key 'gate[$p]': '$v' — bare vitest enters watch mode; use 'vitest run …'"
    elif runs_bare "$v" jest && [[ "$v" != *--watchAll=false* && "$v" != *--ci* ]]; then
      fail "key 'gate[$p]': '$v' — jest watches by default; add '--watchAll=false' (or --ci)"
    else
      ok "key 'gate[$p]': $v"
    fi
  else
    bad=""
    [[ -e "$proj/$p" ]] || bad="path '$p' does not exist"
    IFS=',' read -r -a also_targets <<< "$v"
    for t in ${also_targets[@]+"${also_targets[@]}"}; do
      t="$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s#^(\./)+##; s#/+$##' <<< "$t")"
      [[ -n "$t" ]] || continue
      grep -qxF -- "$t" <<< "$gate_prefixes" || bad="${bad:+$bad; }'$t' has no gate[$t] key"
    done
    if [[ -n "$bad" ]]; then
      fail "key 'gate-also[$p]': $bad — lcd-gate.sh falls back to the full gate until this is fixed"
    else
      ok "key 'gate-also[$p]': $v"
    fi
  fi
done <<< "$zone_table"

# --- artifacts the block points at --------------------------------------------
root="$(get_key artifact-root)"
if [[ -n "$root" ]] && ! is_placeholder "$root"; then
  root="${root%/}"
  [[ -d "$proj/$root" ]] && ok "artifact-root: $root/ exists" \
    || warn "artifact-root: $proj/$root does not exist yet (created on first use)"
  [[ -f "$proj/$root/MAP.md" ]] && ok "MAP: $root/MAP.md exists" \
    || warn "MAP: $root/MAP.md missing — cold starts lose their guardrails (re-run /lcd:onboard)"
  [[ -f "$proj/$root/DECISIONS.md" ]] && ok "DECISIONS: $root/DECISIONS.md exists" \
    || warn "DECISIONS: $root/DECISIONS.md missing"

  # living-spec is opt-in: when 'on', the SPEC.md it points at must exist for reconcile to fold into.
  if [[ "$(get_key living-spec)" == "on" ]]; then
    specrel="$(get_key spec)"; specrel="${specrel:-$root/SPEC.md}"
    [[ -f "$proj/$specrel" ]] && ok "living-spec: on; $specrel exists" \
      || warn "living-spec: on but $specrel missing — reconcile has nowhere to fold (seed it from the living-spec template, or set living-spec: off)"
  fi

  # B1 invariant: the AC rule auto-loads only from a project copy — plugins have no rules/
  # component. FAIL on a non-default root (as before); WARN on the default root, so projects
  # onboarded before onboard wrote the copy don't start failing the gate.
  # Coverage is judged on the paths: globs alone — a bare substring would let root `docs`
  # pass on the stock `"docs/lcd/**…"` globs, which never match docs/work/<slug>/spec.md.
  acf="$proj/.claude/rules/ac-convention.md"
  if [[ -f "$acf" ]] && grep -m1 '^paths:' "$acf" | grep -qF "\"$root/**"; then
    ok "ac-convention: project copy covers $root"
  elif [[ "$root" != "docs/lcd" ]]; then
    fail "ac-convention: artifact-root is '$root' but no project override at .claude/rules/ac-convention.md covers it — the AC rule will never auto-load (re-run /lcd:onboard)"
  else
    warn "ac-convention: no .claude/rules/ac-convention.md covering $root — the AC rule never auto-loads from the plugin (re-run /lcd:onboard to write it)"
  fi
fi

# --- LCD pointer, judged by what Claude Code actually loads ----------------------
# Claude Code (>= 2.1.277) reads AGENTS.md only when there is no CLAUDE.md, or when
# CLAUDE.md imports it with `@AGENTS.md`. A pointer Claude never loads doesn't count.
claude_md="$proj/CLAUDE.md"
agents_md="$proj/AGENTS.md"
has_pointer() { [[ -f "$1" ]] && grep -q 'lcd:triage' "$1"; }
imports_agents=0
[[ -f "$claude_md" ]] && grep -qE '(^|[[:space:]])@(\./)?AGENTS\.md([[:space:]]|$)' "$claude_md" \
  && imports_agents=1

if has_pointer "$claude_md"; then
  ok "pointer: LCD pointer present in CLAUDE.md"
elif [[ -f "$claude_md" && $imports_agents -eq 1 ]] && has_pointer "$agents_md"; then
  ok "pointer: LCD pointer present in AGENTS.md (imported by CLAUDE.md)"
elif [[ ! -f "$claude_md" ]] && has_pointer "$agents_md"; then
  ok "pointer: LCD pointer present in AGENTS.md (no CLAUDE.md, so Claude Code reads AGENTS.md)"
else
  warn "pointer: no LCD pointer that Claude Code loads — triage won't be suggested on new work (re-run /lcd:onboard)"
fi

# Same file (one symlinked to the other) → Claude loads its content through CLAUDE.md.
if [[ -f "$claude_md" && -f "$agents_md" && $imports_agents -eq 0 ]] \
  && ! [[ "$claude_md" -ef "$agents_md" ]]; then
  warn "AGENTS.md: Claude Code doesn't read it while CLAUDE.md exists — add a line '@AGENTS.md' to CLAUDE.md if its instructions should apply to Claude"
fi

# --- placement vs discovery glob (cheap heuristic) -------------------------------
placement="$(get_key test-placement)"
glob="$(get_key test-discovery-glob)"
if is_na "$placement" || is_na "$glob"; then
  ok "test-placement: n/a — project declares no test suite (glob check skipped)"
elif [[ -n "$placement" && -n "$glob" ]] && ! is_placeholder "$placement" && ! is_placeholder "$glob"; then
  pext="${placement##*.}"
  if [[ "$glob" == *"$pext"* || "$glob" == *"{"* ]]; then
    ok "test-placement: extension .$pext is covered by discovery glob"
  else
    warn "test-placement: '$placement' may not match discovery glob '$glob' — generated tests would be silently ignored by the runner"
  fi
fi

echo "----"
echo "doctor: $fails FAIL, $warns WARN"
[[ $fails -eq 0 ]]
