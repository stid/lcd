#!/usr/bin/env bash
# lcd-gate.sh — resolve the gate for the current change.
#
# Reads the machine block of .claude/rules/lcd-conventions.md and the files changed since the
# comparison base, and prints the gate commands to run, one per line:
#
#   gate: <full command>                      the fallback (lint + typecheck + whole suite)
#   gate[<path-prefix>]: <command> | none     gate for changes under the prefix
#   gate-also[<path-prefix>]: <prefix>, …     a change under the prefix also selects these
#
# A changed file maps to its longest matching prefix (whole path segments). `{base}` in a
# command is replaced by the comparison ref. Paths under the artifact root and .claude/ are
# ignored — LCD's own artifacts change in every work-item.
#
# Fails SAFE: whenever the selection can't be trusted (no area gates, a changed file outside
# every area, no comparison base, not a git work tree, nothing changed) it prints the bare
# `gate` and says why on stderr. It never narrows on a guess.
#
# Usage: lcd-gate.sh [--base <ref>] [--zones] [project-dir]
#   --base <ref>   comparison ref (default: the remote default branch)
#   --zones        print the selected path prefixes instead of the commands
#                  (nothing when the full gate applies)
# Exit: 0 with the selection on stdout (empty = every changed file is in a `none` area);
#       1 when there is no conventions file or no `gate` key; 2 on a usage error.

set -uo pipefail

usage() { echo "usage: lcd-gate.sh [--base <ref>] [--zones] [project-dir]" >&2; exit 2; }

base=""; zones_only=0; proj=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) [[ $# -ge 2 ]] || usage; base="$2"; shift 2 ;;
    --zones) zones_only=1; shift ;;
    -*) usage ;;
    *) [[ -z "$proj" ]] || usage; proj="$1"; shift ;;
  esac
done
proj="${proj:-${CLAUDE_PROJECT_DIR:-$(pwd)}}"
conv="$proj/.claude/rules/lcd-conventions.md"

[[ -f "$conv" ]] || { echo "lcd-gate: $conv not found — no gate to resolve" >&2; exit 1; }

# zone_val <key> <prefix> — value of `<key>[<prefix>]:` (literal match, so dots and slashes
# in a prefix are never read as a pattern).
zone_val() {
  awk -v k="$1[$2]:" 'index($0, k) == 1 {
    v = substr($0, length(k) + 1); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit
  }' "$conv"
}

full="$(sed -n 's/^gate:[[:space:]]*//p' "$conv" | head -1)"
[[ -n "$full" ]] || { echo "lcd-gate: no 'gate' key in $conv — no gate to resolve" >&2; exit 1; }

full_gate() {
  echo "lcd-gate: full gate — $1" >&2
  [[ $zones_only -eq 1 ]] || printf '%s\n' "$full"
  exit 0
}

prefixes="$(sed -n 's/^gate\[\([^]]*\)\]:.*/\1/p' "$conv")"
[[ -n "$prefixes" ]] || full_gate "no area gates declared"

git -C "$proj" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || full_gate "not a git work tree, so the change set is unknown"

if [[ -z "$base" ]]; then
  base="$(git -C "$proj" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"
  if [[ -z "$base" ]]; then
    for cand in origin/main origin/master; do
      git -C "$proj" rev-parse -q --verify "$cand" >/dev/null 2>&1 && { base="$cand"; break; }
    done
  fi
  [[ -n "$base" ]] || full_gate "no comparison base found (pass --base <ref>)"
fi
mb="$(git -C "$proj" merge-base "$base" HEAD 2>/dev/null)" \
  || full_gate "no merge base with '$base'"

root="$(sed -n 's/^artifact-root:[[:space:]]*//p' "$conv" | head -1)"
root="${root:-docs/lcd}"; root="${root%/}"

# Committed + uncommitted changes to tracked files, plus untracked files.
changed="$( { git -C "$proj" diff --name-only --relative "$mb" 2>/dev/null
              git -C "$proj" ls-files --others --exclude-standard 2>/dev/null; } | sort -u )"

selected=""
add_selected() {
  case $'\n'"$selected"$'\n' in *$'\n'"$1"$'\n'*) ;; *) selected="${selected:+$selected$'\n'}$1" ;; esac
}

seen=0
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  case "$f" in "$root"/*|.claude/*) continue ;; esac
  seen=1
  best=""
  while IFS= read -r p; do
    q="${p%/}"; q="${q#./}"
    if [[ "$f" == "$q" || "$f" == "$q"/* ]] && [[ ${#q} -gt ${#best} ]]; then best="$q"; bestkey="$p"; fi
  done <<< "$prefixes"
  [[ -n "$best" ]] || full_gate "'$f' is outside every declared area"
  add_selected "$bestkey"
done <<< "$changed"
[[ $seen -eq 1 ]] || full_gate "no changed files to scope by"

# Recorded dependencies, applied once (not transitively).
direct="$selected"
while IFS= read -r p; do
  also="$(zone_val gate-also "$p")"
  [[ -n "$also" ]] || continue
  IFS=',' read -r -a targets <<< "$also"
  for t in "${targets[@]}"; do
    t="$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<< "$t")"
    [[ -n "$t" ]] || continue
    grep -qxF -- "$t" <<< "$prefixes" \
      || full_gate "gate-also[$p] names '$t', which has no gate (run lcd-doctor.sh)"
    add_selected "$t"
  done
done <<< "$direct"

if [[ $zones_only -eq 1 ]]; then
  printf '%s\n' "$selected"
  exit 0
fi

cmds=""
while IFS= read -r p; do
  c="$(zone_val gate "$p")"
  [[ -n "$c" && "$c" != "none" ]] || continue
  c="${c//\{base\}/$base}"
  case $'\n'"$cmds"$'\n' in *$'\n'"$c"$'\n'*) ;; *) cmds="${cmds:+$cmds$'\n'}$c" ;; esac
done <<< "$selected"

if [[ -z "$cmds" ]]; then
  echo "lcd-gate: no gate needed — every changed file is in an area declared 'none'" >&2
  exit 0
fi
printf '%s\n' "$cmds"
