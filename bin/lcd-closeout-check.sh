#!/usr/bin/env bash
# lcd-closeout-check.sh — report what a work-item changed about its own anchor.
#
# A long session can drift and then edit the spec to match what it built; a reviewer who reads
# only the current ACs sees nothing wrong. This prints, for one work-item:
#
#   ## ACs since approval                     CHANGED (was/now) · REMOVED · ADDED
#   ## "Out of scope" lines removed since approval          (spec.md only)
#   ## EDIT BOUNDARY entries added since approval
#   ## Changed files outside the EDIT BOUNDARY
#
# Approval point: `--since <ref>` when given; else the commit that added the work-item's plan.md
# (the plan is written once the spec is approved); else the first commit whose JOURNAL carries
# an AC line. The working tree is compared, so uncommitted edits count. Nothing before the
# approval point is visible: when commits of this change touch code at or before it, a `note:`
# line says so.
#
# An AC is its `**AC-N**` line (also `**AC-N:**` or a bulleted one) and everything up to the next
# AC, heading, rule or HTML comment. The scope section is `## Out of scope` at any heading level,
# also spelled `Out-of-scope` or `Non-goals`.
#
# Changed files are those differing from the merge base with `--base` (default: the remote
# default branch), plus untracked files; a rename counts at both ends. When the approval point is
# already on the base (work committed straight to the default branch), the comparison starts at
# the approval point instead. Paths under the artifact root, `.claude/` and `CLAUDE.md` are never
# listed. Boundary entries match as in the edit hook.
#
# The report is advisory. A section the script cannot decide prints `UNKNOWN: <reason>` — never
# `none`, which is reserved for "checked, nothing found".
#
# Usage: lcd-closeout-check.sh --slug <slug> [--base <ref>] [--since <ref>] [project-dir]
# Exit: 0 with the report on stdout; 1 when the project is not onboarded or the work-item has
#       no JOURNAL; 2 on a usage error.

set -uo pipefail
source "$(dirname "$0")/lcd-hooklib.sh"

usage() {
  echo "usage: lcd-closeout-check.sh --slug <slug> [--base <ref>] [--since <ref>] [project-dir]" >&2
  exit 2
}

slug=""; base=""; since=""; proj=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --slug)  [[ $# -ge 2 ]] || usage; slug="$2"; shift 2 ;;
    --base)  [[ $# -ge 2 ]] || usage; base="$2"; shift 2 ;;
    --since) [[ $# -ge 2 ]] || usage; since="$2"; shift 2 ;;
    -*) usage ;;
    *) [[ -z "$proj" ]] || usage; proj="$1"; shift ;;
  esac
done
[[ -n "$slug" && "$slug" != */* ]] || usage
proj="${proj:-${CLAUDE_PROJECT_DIR:-$(pwd)}}"

CLAUDE_PROJECT_DIR="$proj" lcd_resolve_project \
  || { echo "lcd-closeout-check: $proj is not LCD-onboarded (no .claude/rules/lcd-conventions.md)" >&2; exit 1; }
work="$LCD_ROOT/work/$slug"
journal="$proj/$work/JOURNAL.md"
[[ -f "$journal" ]] || { echo "lcd-closeout-check: no JOURNAL at $work/JOURNAL.md" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
g() { git -C "$proj" -c core.quotePath=off "$@"; }

# One pattern decides what an AC line is, for the approval-point search and the extraction alike.
# (Bracket classes only, no backslashes: the pattern is passed to awk with -v, which would eat them.)
ac_re='^([-*][[:space:]]+)?[*][*]AC-[0-9]+'

# extract_acs — stdin: a spec or JOURNAL; stdout: `AC-N<TAB>text`, one line per AC. The text is
# everything after the AC marker (surfaces included) up to the next AC, heading, rule or HTML
# comment, whitespace collapsed. A blank line does not end an AC: a criterion written as a lead
# sentence plus a list is one criterion.
extract_acs() {
  awk -v re="$ac_re" '
    function flush() {
      if (id != "") { gsub(/[ \t]+/, " ", buf); sub(/^ /, "", buf); sub(/ $/, "", buf); print id "\t" buf }
      id = ""; buf = ""
    }
    { sub(/\r$/, "") }
    $0 ~ re {
      flush(); match($0, re); rest = substr($0, RLENGTH + 1)
      head = substr($0, 1, RLENGTH); match(head, /AC-[0-9]+/); id = substr(head, RSTART, RLENGTH)
      sub(/^:?\*\*:?/, "", rest); buf = rest; next
    }
    id != "" && (/^#/ || /^<!--/ || /^(---+|\*\*\*+|___+)[ \t]*$/) { flush(); next }
    id != "" { buf = buf " " $0 }
    END { flush() }'
}

# out_of_scope — stdin: a spec; stdout: `section` on the first line when the spec has an
# out-of-scope section, then that section's non-empty lines. No output = no such section.
out_of_scope() {
  awk '
    { sub(/\r$/, "") }
    /^#+[ \t]/ {
      h = tolower($0); sub(/^#+[ \t]+/, "", h)
      f = (h ~ /^out[ -]of[ -]scope/ || h ~ /^non-?goals/)
      if (f && !said) { print "section"; said = 1 }
      next
    }
    f && NF { gsub(/[ \t]+/, " "); sub(/^ /, ""); sub(/ $/, ""); print }'
}

# only_in <a> <b> — lines of file a that are not lines of file b, in a's order.
only_in() { awk 'FILENAME == ARGV[1] { seen[$0] = 1; next } !($0 in seen)' "$2" "$1"; }

if [[ -f "$proj/$work/spec.md" ]]; then acfile="$work/spec.md"; else acfile="$work/JOURNAL.md"; fi

is_git=0
g rev-parse --is-inside-work-tree >/dev/null 2>&1 && is_git=1

# --- approval point --------------------------------------------------------------
anchor=""; anchor_why=""
if [[ $is_git -eq 0 ]]; then
  anchor_why="not a git work tree, so there is no approval point to compare with"
elif [[ -n "$since" ]]; then
  anchor="$(g rev-parse -q --verify "$since^{commit}" 2>/dev/null)" \
    || { anchor=""; anchor_why="--since '$since' is not a commit"; }
elif [[ -f "$proj/$work/plan.md" ]]; then
  anchor="$(g log --diff-filter=A --format=%H -- "$work/plan.md" 2>/dev/null | tail -1)"
  [[ -n "$anchor" ]] || anchor_why="plan.md is not committed yet, so there is no approval point (pass --since <ref>)"
else
  while IFS= read -r c; do
    [[ -n "$c" ]] || continue
    if g show "$c:./$acfile" 2>/dev/null | tr -d '\r' | grep -qE "$ac_re"; then anchor="$c"; break; fi
  done < <(g log --reverse --format=%H -- "$acfile" 2>/dev/null)
  [[ -n "$anchor" ]] || anchor_why="the ACs are not committed yet, so there is no approval point (pass --since <ref>)"
fi
at_anchor() { g show "$anchor:./$1" 2>/dev/null; }

# --- comparison start for the change set ---------------------------------------------
# from: the commit the working tree is diffed against; from_label: how the heading names it.
from=""; from_label=""; files_unknown=""
if [[ $is_git -eq 0 ]]; then
  files_unknown="not a git work tree, so the change set is unknown"
else
  if [[ -z "$base" ]]; then
    base="$(g symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"
    if [[ -z "$base" ]]; then
      for cand in origin/main origin/master; do
        g rev-parse -q --verify "$cand^{commit}" >/dev/null 2>&1 && { base="$cand"; break; }
      done
    fi
    [[ -n "$base" ]] || files_unknown="no comparison base found (pass --base <ref>)"
  fi
  if [[ -z "$files_unknown" ]] && ! g rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1; then
    files_unknown="base '$base' is not a commit"
  fi
  if [[ -z "$files_unknown" ]]; then
    from="$(g merge-base "$base" HEAD 2>/dev/null)" || from=""
    [[ -n "$from" ]] || from="$(g rev-parse "$base^{commit}")"
    from_label="$base"
    head_sha="$(g rev-parse -q --verify HEAD 2>/dev/null)"
    if [[ -n "$anchor" ]] && g merge-base --is-ancestor "$anchor" "$from" 2>/dev/null; then
      # The approval point is already on the base: the work was committed straight to it (or
      # partly merged), so base-vs-branch would hide every commit made since. Start at the
      # approval point's parent instead (the empty tree for a root commit).
      from="$(g rev-parse -q --verify "$anchor^" 2>/dev/null)" || from="$(g hash-object -t tree /dev/null)"
      from_label="the approval point $(g rev-parse --short "$anchor"), which is already on $base"
    elif [[ -z "$anchor" && "$from" == "$head_sha" ]]; then
      files_unknown="HEAD is already on $base and there is no approval point to compare from (pass --since <ref>)"
    fi
  fi
fi

echo "# Closeout check — $slug"
echo

# --- ACs --------------------------------------------------------------------------
extract_acs < "$proj/$acfile" > "$tmp/acs.new"
if [[ -n "$anchor" ]]; then
  echo "## ACs since approval ($(g rev-parse --short "$anchor"), $acfile)"
else
  echo "## ACs since approval ($acfile)"
fi
if [[ -z "$anchor" ]]; then
  if [[ -s "$tmp/acs.new" ]]; then echo "UNKNOWN: $anchor_why"; else echo "no ACs declared"; fi
else
  at_anchor "$acfile" | extract_acs > "$tmp/acs.old"
  if [[ ! -s "$tmp/acs.old" && ! -s "$tmp/acs.new" ]]; then
    echo "no ACs declared"
  else
    delta="$(awk -F'\t' '
      FILENAME == ARGV[1] { if (!($1 in old)) oo[++no] = $1; old[$1] = ($1 in old) ? old[$1] " " $2 : $2; next }
      { if (!($1 in new)) on[++nn] = $1; new[$1] = ($1 in new) ? new[$1] " " $2 : $2 }
      END {
        for (i = 1; i <= no; i++) { id = oo[i]
          if (!(id in new)) print "- REMOVED " id ": " old[id]
          else if (new[id] != old[id]) print "- CHANGED " id "\n  was: " old[id] "\n  now: " new[id]
        }
        for (i = 1; i <= nn; i++) { id = on[i]; if (!(id in old)) print "- ADDED " id ": " new[id] }
      }' "$tmp/acs.old" "$tmp/acs.new")"
    if [[ -n "$delta" ]]; then printf '%s\n' "$delta"; else echo "none"; fi
  fi
  # Commits of this change that touch something other than LCD's artifacts at or before the
  # approval point: the anchor was committed after work began, so earlier edits can't be seen.
  if [[ -n "$from" ]]; then
    early="$(g rev-list --count "$from..$anchor" -- . ":(exclude)$LCD_ROOT" ":(exclude).claude" 2>/dev/null)" || early=0
    [[ "${early:-0}" -gt 0 ]] && echo "note: $early commit(s) of this change touch code at or before the approval point; edits to the ACs, scope or boundary made before it are not visible here."
  fi
fi
echo

# --- Out of scope -------------------------------------------------------------------
echo '## "Out of scope" lines removed since approval'
if [[ "$acfile" != "$work/spec.md" ]]; then
  echo "n/a (no spec.md)"
elif [[ -z "$anchor" ]]; then
  echo "UNKNOWN: $anchor_why"
elif ! at_anchor "$acfile" > "$tmp/spec.old"; then
  echo "UNKNOWN: spec.md did not exist at the approval point"
else
  out_of_scope < "$tmp/spec.old" > "$tmp/oos.old"
  out_of_scope < "$proj/$acfile" > "$tmp/oos.new"
  if [[ ! -s "$tmp/oos.old" ]]; then
    echo "UNKNOWN: no out-of-scope section found in spec.md at the approval point"
  else
    gone="$(only_in "$tmp/oos.old" "$tmp/oos.new")"
    if [[ -n "$gone" ]]; then
      printf '%s\n' "$gone" | sed -e 's/^section$/(the whole section)/' -e 's/^- //' -e 's/^/- /'
    else
      echo "none"
    fi
  fi
fi
echo

# --- boundary entries added -----------------------------------------------------------
lcd_journal_boundary "$journal" > "$tmp/b.new"
echo "## EDIT BOUNDARY entries added since approval"
if [[ -z "$anchor" ]]; then
  echo "UNKNOWN: $anchor_why"
elif ! at_anchor "$work/JOURNAL.md" > "$tmp/journal.old"; then
  echo "UNKNOWN: the JOURNAL did not exist at the approval point"
else
  lcd_journal_boundary "$tmp/journal.old" > "$tmp/b.old"
  new_entries="$(only_in "$tmp/b.new" "$tmp/b.old")"
  if [[ -n "$new_entries" ]]; then printf '%s\n' "$new_entries" | sed 's/^/- /'; else echo "none"; fi
fi
echo

# --- changed files outside the boundary -------------------------------------------------
if [[ -z "$files_unknown" && ! -s "$tmp/b.new" ]]; then
  files_unknown="the JOURNAL has no EDIT BOUNDARY entries"
fi
if [[ -z "$files_unknown" ]]; then
  top="$(g rev-parse --show-toplevel 2>/dev/null)"
  prefix="$(g rev-parse --show-prefix 2>/dev/null)"
  # Both lists are relative to the repo root; untracked files are listed from the root so the
  # ones outside a nested project dir are seen too.
  if ! g diff --name-only --no-renames --no-relative "$from" -- > "$tmp/changed" 2>/dev/null \
    || ! git -C "$top" -c core.quotePath=off ls-files --others --exclude-standard >> "$tmp/changed" 2>/dev/null; then
    files_unknown="git could not list the files changed since $from_label"
  fi
fi

if [[ -n "$files_unknown" ]]; then
  echo "## Changed files outside the EDIT BOUNDARY"
  echo "UNKNOWN: $files_unknown"
else
  echo "## Changed files outside the EDIT BOUNDARY (since $from_label)"
  boundary="$(cat "$tmp/b.new")"
  outside=""
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    if [[ -n "$prefix" ]]; then
      case "$f" in
        "$prefix"*) rel="${f#"$prefix"}" ;;
        *) outside="$outside- $f (outside the project dir)"$'\n'; continue ;;
      esac
    else
      rel="$f"
    fi
    # Always allowed, as in the edit hook: LCD's own artifacts and project Claude config.
    case "$rel" in
      "$LCD_ROOT"/*|.claude/*|CLAUDE.md) continue ;;
    esac
    lcd_in_boundary "$rel" "$boundary" || outside="$outside- $rel"$'\n'
  done < <(sort -u "$tmp/changed")
  if [[ -n "$outside" ]]; then printf '%s' "$outside"; else echo "none"; fi
fi
exit 0
