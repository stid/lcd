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
# Only keys inside the `<!-- lcd-conventions:v1 -->` machine block count; a prefix may be written
# with a leading ./ or a trailing slash. A changed file maps to its longest matching prefix
# (whole path segments); a rename counts at both ends. `gate-also` is followed to a fixpoint, and
# an area inherits the dependencies of the areas that contain it. `{base}` in a command is
# replaced by the comparison ref. Paths under the artifact root and .claude/ are ignored —
# LCD's own artifacts change in every work-item.
#
# Fails SAFE: whenever the selection can't be trusted (no machine block, no area gates, a changed
# file outside every area or outside the project dir, an area with no command, no comparison
# base, not a git work tree, nothing changed) it prints the bare `gate` and says why on stderr.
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

text="$(tr -d '\r' < "$conv")"
block="$(sed -n '/<!-- lcd-conventions:v1 -->/,/<!-- \/lcd-conventions -->/p' <<< "$text")"

full="$(sed -n 's/^gate:[[:space:]]*//p' <<< "${block:-$text}" | head -1)"
[[ -n "$full" ]] || { echo "lcd-gate: no 'gate' key in $conv — no gate to resolve" >&2; exit 1; }

full_gate() {
  echo "lcd-gate: full gate — $1" >&2
  [[ $zones_only -eq 1 ]] || printf '%s\n' "$full"
  exit 0
}

[[ -n "$block" ]] || full_gate "no '<!-- lcd-conventions:v1 -->' machine block, so area keys are not trusted"

# One row per area key: <gate|also> TAB <normalised prefix> TAB <value>.
table="$(awk '
  /^gate(-also)?\[[^]]*\]:/ {
    kind = ($0 ~ /^gate-also\[/) ? "also" : "gate"
    o = index($0, "["); c = index($0, "]:")
    p = substr($0, o + 1, c - o - 1); v = substr($0, c + 2)
    gsub(/^[ \t]+|[ \t]+$/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", p)
    while (sub(/^\.\//, "", p)) {}
    sub(/\/+$/, "", p)
    print kind "\t" p "\t" v
  }' <<< "$block")"
rows() { awk -F'\t' -v k="$1" '$1 == k { print $2 }' <<< "$table"; }
val()  { awk -F'\t' -v k="$1" -v p="$2" '$1 == k && $2 == p { print $3; exit }' <<< "$table"; }

prefixes="$(rows gate)"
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

root="$(sed -n 's/^artifact-root:[[:space:]]*//p' <<< "$block" | head -1)"
root="${root:-docs/lcd}"; root="${root%/}"

# Paths are relative to the git root; `sub` is the project dir's place inside it ("" at the root).
sub="$(git -C "$proj" rev-parse --show-prefix 2>/dev/null)"

# Committed + uncommitted changes to tracked files (a rename listed at both ends), plus
# untracked files anywhere in the work tree.
changed="$( { git -C "$proj" diff --name-only --no-renames "$mb" 2>/dev/null
              git -C "$proj" ls-files --others --exclude-standard --full-name -- ':/' 2>/dev/null; } | sort -u )"

selected=""
add_selected() {
  case $'\n'"$selected"$'\n' in *$'\n'"$1"$'\n'*) ;; *) selected="${selected:+$selected$'\n'}$1" ;; esac
}

seen=0
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  if [[ -n "$sub" ]]; then
    [[ "$f" == "$sub"* ]] || full_gate "'$f' changed outside the project directory"
    f="${f#"$sub"}"
  fi
  case "$f" in "$root"/*|.claude/*) continue ;; esac
  seen=1
  best=""
  while IFS= read -r p; do
    if [[ "$f" == "$p" || "$f" == "$p"/* ]] && [[ ${#p} -gt ${#best} ]]; then best="$p"; fi
  done <<< "$prefixes"
  [[ -n "$best" ]] || full_gate "'$f' is outside every declared area"
  add_selected "$best"
done <<< "$changed"
[[ $seen -eq 1 ]] || full_gate "no changed files to scope by"

# Recorded dependencies, to a fixpoint. A dependency declared on an area also applies to the
# areas nested inside it.
also_keys="$(rows also)"
while [[ -n "$also_keys" ]]; do
  before="$selected"
  while IFS= read -r p; do
    while IFS= read -r k; do
      [[ "$p" == "$k" || "$p" == "$k"/* ]] || continue
      IFS=',' read -r -a targets <<< "$(val also "$k")"
      for t in ${targets[@]+"${targets[@]}"}; do
        t="$(sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s#^(\./)+##; s#/+$##' <<< "$t")"
        [[ -n "$t" ]] || continue
        grep -qxF -- "$t" <<< "$prefixes" \
          || full_gate "gate-also[$k] names '$t', which has no gate (run lcd-doctor.sh)"
        add_selected "$t"
      done
    done <<< "$also_keys"
  done <<< "$before"
  [[ "$selected" != "$before" ]] || break
done

cmds=""
while IFS= read -r p; do
  c="$(val gate "$p")"
  [[ -n "$c" ]] || full_gate "gate[$p] has no command (run lcd-doctor.sh)"
  [[ "$c" != "none" ]] || continue
  c="${c//\{base\}/$base}"
  case $'\n'"$cmds"$'\n' in *$'\n'"$c"$'\n'*) ;; *) cmds="${cmds:+$cmds$'\n'}$c" ;; esac
done <<< "$selected"

if [[ $zones_only -eq 1 ]]; then
  printf '%s\n' "$selected"
  exit 0
fi

if [[ -z "$cmds" ]]; then
  echo "lcd-gate: no gate needed — every changed file is in an area declared 'none'" >&2
  exit 0
fi
printf '%s\n' "$cmds"
