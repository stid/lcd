# Changelog

All notable changes to this project are documented here. Format loosely follows
[Keep a Changelog](https://keepachangelog.com/); versions follow [SemVer](https://semver.org/).

Development is tracked by decision IDs (`D-NNN`) in the project's internal decision log; entries
cite them for traceability.

## [0.24.0] — 2026-12-09

### Added
- **Evaluator replay instrument (#26).** `evals/replay-evaluator.sh` replays the `lcd-evaluator`
  agent against a frozen set of closeouts under two plugin refs (old vs new prompt), so the code
  under review stays constant and only the prompt varies.
  - **Dataset:** `evals/evaluator-replay/` holds six D-028 closeouts, each truncated at the
    commit its evaluator saw, with the original dispatch prompt and known-defect labels, plus a
    no-test-command case.
  - **What it records per run:** whether the work tree stayed unchanged, suite runs, `mktemp`
    copies, fixed-path deletes, tokens, cost and the verdict.
  - **Failures:** a failed run (usage limit, `is_error`) stops the replay instead of being
    recorded as a result.

### Not changed
- **The evaluator prompt is unchanged.** A prompt that ran the suite and probed every AC with a
  mutant in a throwaway copy was measured on the replay, with the merge bar fixed in advance:
  - It challenged 18 of 18 closeouts (the current prompt: 8 of 18) at 1.40× the tokens.
  - Every finding it made reproduced, and it caught the known checksum survivor 2 of 3 times
    (current prompt: 0 of 3).
  - It missed one challenge the original evaluator had raised: 0 of 3, where the bar needed at
    least 2 of 3. The current prompt also scored 0 of 3 on it.

  Because the bar failed, the prompt was not shipped. Results:
  `evals/results.md` and `evals/quality/2026-11-08-evaluator-replay.md`.
## [0.23.0] — 2026-12-09

### Added
- **Anchor check at closeout (D-036).** The new `lcd-closeout-check.sh --slug <slug>` reports what
  a work-item changed about its own anchor since the spec was approved: ACs changed (old and new
  wording), removed or added; "Out of scope" lines removed; EDIT BOUNDARY entries added. It also
  lists the changed files outside the boundary, including edits made through the shell, which
  the edit hook never sees. The approval point is the commit that added `plan.md`, or the first
  commit whose JOURNAL carries an AC; `--since <ref>` overrides it. Work committed straight to the
  default branch is compared from the approval point. The report is advisory, and a
  section it cannot check prints `UNKNOWN`, never `none`. Every Standard/Deep closeout runs it
  before the evaluator and the closeout line.

### Changed
- **The closeout evaluator reads the ACs from the files.** The dispatch passes the path to the AC
  file instead of restating the ACs, and the evaluator treats the file as authoritative. It also
  reads the spec's "Out of scope" section and checks the diff against it.
- Boundary matching moved into the shared hook library, so the edit hook and the closeout check
  read a boundary the same way. No behaviour change in the hook.

## [0.22.0] — 2026-12-05

### Added
- **Change-scoped gate (D-035).** The conventions block accepts `gate[<path-prefix>]:` keys (and
  `gate-also[<path-prefix>]:` for dependencies between areas). The new `lcd-gate.sh` maps the
  branch's changed files to those keys and prints the commands to run, so the build loop and
  Quick/Standard checks run only the affected areas. It prints the full `gate` whenever a changed
  file is outside every area or the change set can't be determined. Projects without the keys
  behave exactly as before.
- **Onboard infers the areas.** `/lcd:onboard` derives the keys from the MAP zones and the
  toolchain without asking, and reports what it inferred in one line. Re-running it on an onboarded
  project adds the keys and changes nothing else.
- **The grouping corrects itself.** Each Standard/Deep work-item still runs the full gate once at
  closeout. When that run fails outside the scoped selection, `/lcd:audit` records the dependency
  and logs a decision. `lcd:refine` updates the keys when a MAP zone moves. Groupings are only
  widened.
- **Doctor validates the new keys:** a path that no longer exists, a dependency on an area with no
  gate, or a watch-mode command is a FAIL.
- **"When to ask the user" in the methodology rule:** take the best path when there is no real
  option; ask one short question only when the choice is the user's.

## [0.21.1] — 2026-11-08

### Fixed
- **Onboard no longer hides a project's `AGENTS.md` (#25).** Claude Code 2.1.277 and later reads
  `AGENTS.md` only when there is no `CLAUDE.md`, or when `CLAUDE.md` imports it with `@AGENTS.md`.
  Onboard used to create a bare `CLAUDE.md` in projects that had only `AGENTS.md`, which silently
  dropped their instructions from Claude sessions. It now creates `CLAUDE.md` with the import and
  puts the pointer in `AGENTS.md`, so it loads once. When both files exist without the import,
  onboard says so and leaves the choice to you.
- **Doctor checks the pointer Claude actually loads (#25).** The pointer counts in `CLAUDE.md`, in
  an imported `AGENTS.md`, or in `AGENTS.md` when there is no `CLAUDE.md`. A new WARN fires when
  `CLAUDE.md` exists and doesn't import an existing `AGENTS.md` (unless one is a symlink to the
  other). Projects onboarded earlier with
  both files may see this WARN: add `@AGENTS.md` to `CLAUDE.md` if its instructions should apply.
- **Doc claims (#27).** README no longer presents LCD's eval harness as the answer to a field-wide
  gap (other frameworks now publish process evals), and explains how Claude Code picks between
  `CLAUDE.md` and `AGENTS.md`. Onboard's note on instruction-file research now states the measured
  effect (small; developer-written beats LLM-written; both add cost).

### Changed
- **Skill frontmatter (#28):** dropped `user-invocable: true` from five skills. It is the default,
  and the Agent Skills spec's validator rejects fields it doesn't define, so those five now pass it.
  `redgreen-loop` keeps `user-invocable: false`, a Claude Code extension the spec validator still
  rejects: that skill stays Claude Code-specific.

## [0.21.0] — 2026-10-24

### Added
- **`/lcd:vendor [install|update|check]`** freezes LCD into the current project from a plugin
  session, so you no longer have to call `lcd-vendor.sh` by path. It previews with `--dry-run`,
  asks, applies, and runs doctor. On install it offers to set `"enabledPlugins": {"lcd@lcd": false}`
  in the project's `.claude/settings.json` so the plugin and the frozen copy don't both run.
  It calls its own plugin's script by path, because with two LCD copies loaded the name on PATH
  can resolve to another version.
  The frozen copy doesn't carry it (it carries `/lcd-update` instead); a test checks that.

## [0.20.1] — 2026-10-24

### Fixed
- **Edit-boundary hook** checks `NotebookEdit`, whose path arrives as
  `tool_input.notebook_path`. Before this, notebook edits outside the boundary were allowed. It
  also resolves `.` and `..` before matching: `src/x/../../docs/y` is checked as `docs/y`,
  and a newline in the path can't cut the resolution short (#21).
- **The AC convention now actually auto-loads (#22).** Plugins have no rules component, so the
  plugin's `ac-convention` never loaded on its own. Onboard now always writes the project copy
  `.claude/rules/ac-convention.md`. If a copy exists whose `paths:` doesn't cover the artifact
  root, onboard rewrites that one line. Doctor checks the copy at every root: WARN on the
  default root (projects onboarded earlier: re-run `/lcd:onboard`), FAIL on a custom root as
  before. Coverage is judged on the `paths:` globs (`"<root>/**"`), so root `docs` no longer
  passes on the stock `docs/lcd` globs. Docs no longer claim the plugin copy auto-loads.
- **Boundary-hook tests:** the fixture's branch switch-back failed silently in a repo with no
  commits, so every later case ran with no active work-item and passed without testing anything.

## [0.20.0] — 2026-10-24

Vendoring: LCD frozen into a project, so contributors get it by cloning, no plugin install.

### Added
- **`bin/lcd-vendor.sh install|update|check`** writes LCD into a project's own `.claude/`:
  skills, commands and agents as `lcd-<name>`, the engine (scripts, rules, templates) under
  `.claude/lcd/`, hooks and path-based permissions merged into `.claude/settings.json` (other
  keys kept), the CLAUDE.md/AGENTS.md pointer tokens renamed. `.claude/lcd/VERSION` records
  the source version and commit; `.claude/lcd/MANIFEST` the hash of every managed file.
  `update` refuses when a managed file was edited or deleted locally unless `--force`;
  `--dry-run` prints the plan and the CHANGELOG sections in between. Fixture test:
  `tests/test-vendor.sh`.
- **`/lcd-update`** (vendored copies only, `templates/vendor/lcd-update.md`): fetches the
  target release (or uses a local clone), previews with `--dry-run`, asks, applies, runs doctor.

### Notes
- In a vendored copy `ac-convention` sits in `.claude/rules/`, so its `paths:` scope actually
  auto-loads it. Plugins have no rules component, so under the plugin it is read on demand.

## [0.19.0] — 2026-09-04

T1-5.1: the benchmark re-baselined on the current model tier, with quality as an artifact.

### Added
- **`evals/rubric.md`** — the five-dimension, two-lens (inspection + mutation) quality rubric as
  a persisted artifact, and **`evals/quality/`** scoring files: one for the T1-5.1 campaign
  (`claude-fable-5-1`) and one applied retroactively to the verified `claude-fable-5`
  workspaces. Quality claims now point at a file, not a transcript.
- **T1-5.1 campaign conclusion** in `evals/results.md`: bare $1.41 / Standard $3.33 (2.4×,
  evaluator on) / Deep $5.97 (4.2×) on 5.1; quality parity across arms on both tiers (72/72/71
  vs 68/70/68 of 75); the closeout evaluator challenged 3 of 6 plugin closeouts, twice on a
  real cross-surface parity defect.

### Changed
- **Eval fixture enables `closeout-evaluator: on`**, so the opt-in evaluator's cost lands in the
  plugin rows instead of being priced at zero (test asserts the key).
- **`run-eval.sh` default model is `claude-fable-5-1`**; rows before 2026-09-04 ran
  `claude-fable-5` and stay comparable only among themselves (D-015). Dry-run test pins the default.
- README "Self-measuring" quotes the 5.1 numbers.

## [0.18.1] — 2026-09-04

Zero-weight release from the first Fable 5.1 review of the methodology (three-analyst council,
harness D-027): one hook fix and a batch of doc claims brought back in line with their sources.

### Fixed
- **Boundary hook splits `·`- and `;`-separated EDIT BOUNDARY bullets** (`bin/lcd-hooklib.sh`),
  the same class as the v0.15.1 comma fix — a bullet like `` `a.md` · `b.md` `` was matched as
  one literal path and silently denied every file it listed. Fixture case added (#17).

### Changed (docs only)
- Dropped "most work is Quick" (triage SKILL, `docs/why-lcd.md`): the dogfood log reads
  3 Quick / 12 Standard / 3 Deep and trivial work skips triage by design, so the claim was
  neither measured nor measurable. The lanes stand on resumability.
- Dropped "denser tokenizer on newer model tiers" (README, `rules/lcd.md`, `docs/why-lcd.md`):
  the +30% tokenizer arrived with 4.7 and is shared by Fable 5 and 5.1 — not a tier property.
- "~2k tokens to resume" is now stated as a target, not a result (README, `rules/lcd.md`, triage
  SKILL, `docs/why-lcd.md`); it has not been measured.
- The edit-boundary hook's guarantee is scoped honestly (README, `rules/lcd.md`): it sees
  `Edit`/`Write`-family calls only; Bash-tool edits pass it. Deliberately not extended to `Bash`
  (shell parsing either misses cases or over-denies and breaks fail-open).
- README "Self-measuring" now publishes the measured numbers with their caveats: Deep ~4.4× and
  Standard ~2.1× a bare agent at near-parity single-shot quality (n=3, one fixture,
  `claude-fable-5`); the cross-session half is the open measurement (#16).

## [0.18.0] — 2026-08-30

The lean-loop release: a three-reviewer over-engineering audit of the methodology (run from
the dev harness; two independent Opus 5 reviewers plus a Fable fork, cross-examined to
consensus) found the weight concentrated at the loop's finish line and on triage's hot path.
This release removes it, and gives the benchmark the arm the audit said was missing.

### Changed
- **Closeout is ONE scripted action** (`skills/triage/references/closeout.md`): the single
  `lcd-triage-log.sh closeout` append, with the opt-in evaluator dispatch folded in before it
  and the opt-in `lcd:reconcile` fold after it — no longer a numbered multi-step contract.
  `--iters` is now optional (`--lane`/`--audit`/`--reroutes`/`--interventions` stay
  mandatory); both closeout line shapes — with and without `red-green iters` — are valid, and
  existing logs are never rewritten.
- **Triage skill slimmed ~1,930 → ~935 words** on the every-item path: the three lane
  execution bodies moved to `skills/triage/references/lanes.md` (read only for the routed
  lane), the re-routing procedure to `references/rerouting.md`, the worked-examples table
  dropped, and the file-count-soft-proxy rationale deduplicated to a pointer at `rules/lcd.md`.
- **`rules/ac-convention.md` slimmed to the format contract** (~1,040 → ~660 words on the
  auto-load path): the EVAL-coverage / must-not essay now lives in `/lcd:specify` and the
  worked AC examples in `/lcd:test-gen` — each at its point of use.

### Added
- **`evals/run-eval.sh --triage-routed`** — the median-lane benchmark arm the T1 campaign
  lacked: a frozen prompt (`evals/feature-prompt-standard.md`, feature paragraph identical to
  the Deep arm's) that routes through `lcd:triage` instead of mandating the Deep pipeline and
  never names an expected lane; lane-agnostic `EVAL-DONE` finish line. Contradicts
  `--baseline`.
- **Plan `**Test scope:**` declaration** (template + audit): restricts the audit's
  `AC-N (SURFACE)` test grep to the work-item's own test paths.

### Fixed
- **`bin/audit-crosspath.sh`: stale foreign AC literals can no longer produce an OK row**
  when a test-scope is declared — the repo-wide first-match grep (the T1 audit's recorded
  false-positive source) is now scoped, with a declared-but-missing scope counting as a miss,
  never a fallback. Scope-less plans keep the legacy behavior.
- **`bin/lcd-boundary-check.sh`: `{a,b}` boundary entries now match.** `case` patterns never
  brace-expand, so a brace entry could match nothing and silently denied every edit under it
  (open since 0.15.1); entries are now brace-expanded (`lcd_expand_braces` in
  `bin/lcd-hooklib.sh`) at match time, with the original entry kept in the deny reason.

## [0.17.1] — 2026-08-28

Repair of the 0.17.0 isolation contract, found by the independent closeout evaluator
refuting the first baseline campaign: the runs it guarded were not isolated.

### Fixed
- **The plugin-disable flag was schema-invalid and inert.** `--settings '{"enabledPlugins":[]}'`
  passed an array where the CLI expects an object map with an explicit `false` per plugin —
  so user-installed plugins (including lcd itself) still loaded into "baseline" runs. The
  runner now builds the disable map from the operator's real `~/.claude/settings.json`
  (`{"<plugin>": false}` for every enabled plugin), failing closed when the file exists but
  cannot be parsed, or when `jq` is missing.
- **Tests now assert the model call's real argv**, via an argv-recording stub standing in as
  the model CLI: baseline legs must carry no `--plugin-dir` and the schema-valid disable
  map; plugin-arm legs must carry `--plugin-dir` plus the same map. The previous tests only
  checked the runner's printed plan — the exact gap the evaluator named.

## [0.17.0] — 2026-08-22

The benchmark gains its missing comparison: a bare-agent baseline arm, so "context economy
pays" is a measured claim, not an argument (dev-harness decision D-025).

### Added
- **`evals/run-eval.sh --baseline`** — bare-agent arm: no plugin loads, the workspace copy is
  stripped of the fixture's methodology onboarding (strip verified fail-closed), the run is
  driven by a new frozen prompt (`evals/feature-prompt-baseline.md`) whose feature paragraph
  is byte-identical to the LCD prompt's (test-enforced), and the finish line is an `EVAL-DONE`
  marker. `--baseline` + `--plugin-dir` is refused as a contradiction.
- **`evals/grade.sh --baseline`** — grades bare workspaces with the identical row shape
  (`audit: n/a`); fail-closed both ways (residue under `--baseline` refused; bare workspace
  without it still refused). Golden-locked grading criteria unchanged.
- **`tests/test-eval-baseline.sh`** — fixture tests for all of the above.

### Changed
- **Both eval arms now run config-isolated, symmetrically:** `CLAUDE_CONFIG_DIR` points at a
  fresh empty dir and `--settings '{"enabledPlugins":[]}'` is passed, so user-level installed
  plugins and the personal `~/.claude/CLAUDE.md` no longer leak into benchmark runs (they did
  by default; `--plugin-dir` adds to, not replaces, the installed set). The arms differ by
  exactly one flag: `--plugin-dir`. Rows recorded before this isolation are not comparable
  with rows after it.

## [0.16.0] — 2026-08-22

From a full review of the plugin's prompts against Anthropic's current published guidance
(skill authoring, subagents, hooks, instruction framing).

### Added
- **`bin/lcd-triage-log.sh`** — the triage log's write side is now a script, like its read side
  always was. Both line shapes (triage + closeout) were model-formatted while `/lcd:tidy`
  machine-reads them; the script validates every field (lane/hard/risk enums, the audit-result
  vocabulary) and creates the log with its header when missing. Fixture test included.
- **`skills/triage/references/closeout.md`** — the closeout contract (log line, opt-in
  evaluator, living-spec fold) as a single on-demand reference, loaded at the finish line.
- Sample finding lines in the `lcd-evaluator` and `lcd-reviewer` digest contracts — an example
  anchors the output format better than a field description alone.

### Changed
- **The triage SKILL no longer carries the closeout inline.** ~40 lines that fire at a
  different lifecycle point (and were restated verbatim in `/lcd:audit`) moved to the closeout
  reference; triage drops under the ~200-line instruction-file adherence budget and both
  call-sites point at one contract.
- **`/lcd:audit` gives the Standard lane its own path.** The test-presence audit no longer
  threads a Deep-numbered list via exceptions, and its previously unspecified failure branch is
  now explicit: BLOCKED names each uncovered `AC-N (SURFACE)` and writes no closeout line.
  `PASS (test-presence)` joins the documented audit-result vocabulary.
- `doctor`/`tidy` drop the literal `argument-hint: "(no args)"` placeholder.

### Fixed
- **Dead logic in the triage risk-signal definition.** "Irreversibility OR multi-session
  cold-pickup" — but Deep-level irreversibility is already a hard trigger, so it could never
  reach the 4+-signals branch where the risk signal is consulted. The rule now names the one
  operative risk signal (multi-session cold-pickup) in all three places it is stated.
- Cross-file drift: the plan template's Constitution table gains the `commits.md` row the
  command already required; the STUCK header names all three halt reasons; the Quick lane
  records decisions as `D-NNN` blocks (not free-form lines); the `none`/`EVAL` combination
  rule is stated flatly; the hardcoded "~5 min" prompt-cache TTL is dropped (TTLs vary by plan
  and load — the cache-miss argument stands without the dated number); `lcd-recon` notes that
  its Context7 allowlist assumes the server is registered as `context7`.

## [0.15.1] — 2026-08-12

### Fixed
- **The edit-boundary hook now reads a boundary the way people write one.** Entries were matched
  as whole bullet strings, so `- a.md, b.md` (two paths on one line) and `- a.md (kept for
  reference)` (a path with a trailing note) matched nothing, and every edit to those files was
  denied without any hint that the *format* was the problem. Bullets are now split on commas and
  a trailing parenthesised note is dropped. A brace glob (`{src,lib}/**`) keeps its commas —
  there they are pattern, not separator — and a `(group)` path segment is untouched, since a note
  is only recognised after whitespace. Found by dogfooding: the hook denied two legitimate edits
  during a real work-item (D-023).
- **`lcd:doctor` accepts `n/a` as an answer for the test keys.** A project with no test suite
  (docs, prose, a decision-record repo) fills `test-placement` / `test-discovery-glob` with an
  explicit `n/a`; doctor still ran its placement-vs-glob heuristic on those strings and emitted a
  permanent WARN that no edit could clear. `n/a` — with or without a reason after it — is now
  recognised as filled in, and the heuristic is skipped (D-023).

## [0.15.0] — 2026-08-12

### Added
- **`lcd:onboard` now says when nothing reviews the diff.** Step 1 scans the CI config for a job
  that reads the changed code (as opposed to one that runs tests and linters), and the completion
  report states in one line when there isn't one. LCD's own gates cannot cover this by
  construction: the `gate` command runs the suite and the Deep-lane audit checks that every
  acceptance criterion has a test, so a defect in code no criterion describes is invisible to both.
  Measured on a project running the full Deep lane — audit PASS, then a code review of the same
  branch found seven defects, two severe, all outside the ACs. Onboard reports and moves on: it
  does not ask a question and does not scaffold a reviewer, since which one and whether it blocks
  stays the project's call.

## [0.14.1] — 2026-08-05

### Fixed
- **`tests/helpers.sh` `sedi()` silently dropped the executable bit**: the write-temp + `mv`
  pattern replaced the target file with the temp file's default mode, so any fixture test that
  `sedi`-edited an executable stripped its `+x`. Now cat-over (keeps the target's inode and
  mode). Regression-tested in the new `tests/test-helpers.sh`, which covers the shared test
  lib itself. (Found during the 2026-07 publish run; ported from the dev harness.)

## [0.14.0] — 2026-08-05

The 2026-08 industry-review pass: maker ≠ checker lands as an opt-in closeout evaluator, the
fan-out gate gets its evidence-matched wording, and the eval harness moves to the README front
door. All three changes were themselves gated by an adversarial multi-agent pre-merge review.

### Added
- **Opt-in independent closeout evaluator** (`closeout-evaluator: on` in lcd-conventions, off by
  default): at a Standard/Deep work-item's closeout, after the audit gate passes, the new
  read-only `agents/lcd-evaluator.md` runs in a fresh context and tries to REFUTE the green
  suite — degenerate passes (a test a stub would satisfy), untested AC behaviour, suite-blind
  diff hunks, invariant violations — returning `file:line`-grounded findings. Advisory: the
  verdict lands in the JOURNAL LOG and in front of the user before any PR; it doesn't reopen
  the audit result. Rationale: maker ≠ checker is the current verification consensus — an agent
  judging its own work confidently praises it, and test passage alone can't distinguish a
  correct implementation from a degenerate one. The gate stays mechanical; this is the
  independent semantic half, priced as one opt-in subagent call per closeout.
- **README "Self-measuring" section**: documents the eval harness as a first-class property of
  the methodology — golden-locked grader, evidence-in-PR policy, and the A/B arms that decided
  real design questions. Process benchmarks are a named field-wide gap (arXiv 2606.04967);
  LCD publishes its own.

### Changed
- **Fan-out gate sharpened to test-independence.** The Deep-lane fan-out guardrail gated on
  the surfaces being genuinely independent, defined as disjoint boundaries; disjoint file boundaries don't prove
  the *work* is independent. The gate is now literal: fan out only when the committed baseline's
  failing tests partition the work — each surface's `AC-N (SURFACE)` tests passable without
  touching another surface's boundary. Matches the published evidence on when parallel
  implementers work (independent failing tests) vs. degrade (agents re-solving one shared
  problem). `skills/triage/SKILL.md` + `references/fanout.md`; wording only, no mechanics change.

### Fixed
- **README lane table stated the wrong Deep-routing rule.** It read "4+ signals, or architecture /
  parallel surfaces / EVAL / irreversibility", i.e. the pre-risk-gate rule where soft-signal
  accumulation alone reaches Deep. The implementation (`skills/triage/SKILL.md`), `rules/lcd.md`,
  `docs/why-lcd.md` (pillar 5) and `docs/vs-sdd.md` all specify risk-gated routing: any hard
  trigger → Deep, otherwise 4+ → Deep only when a risk signal (irreversibility or multi-session
  cold-pickup) is among them; pure accumulation caps at Standard. The front door was telling
  readers to over-route the exact case LCD exists to keep light.
- **Stale install conditional**: "Once published to a marketplace" → "From the marketplace"
  (LCD is published).

## [0.13.1] — 2026-07-21

Publish-polish: the doc-accuracy pass from the publish-readiness review. No behaviour change.

### Fixed
- **README front door**: opens with plain identity, audience, and a concrete triage example;
  new Requirements section; `reconcile` and `SPEC.md` added to the skills/spine inventories
  (both shipped but were undocumented); quickstart positioned as the entry point.
- **Phantom `verify` verb removed**: the Deep pipeline is six steps everywhere again
  (`rules/lcd.md` verbs list and the triage diagram carried a seventh `verify` step that no
  shipped skill implements); the UI-confirmation point is now a note on the RENDER path via
  the `claude-in-chrome` MCP, and the one-use `build` alias for `redgreen-loop` is gone.
- **Examples accuracy**: onboarding described as it behaves (one interaction, up to three
  questions); "Constitution check" glossed at first use.
- **Uncited numbers softened to plain causal claims**: the `~30%` tokenizer figure,
  "measurably better", and the `80–90%` small-change share.
- **Changelog scrubbed** of references outsiders cannot resolve (private project names, bot
  attributions), with an orientation note for `D-NNN` decision IDs.

### Added
- **`SECURITY.md`** — reporting via GitHub private vulnerability reporting; scope notes for
  the fail-open hook design and the no-model-calls CI.

## [0.13.0] — 2026-07-21

Subtree self-sufficiency (D-020): the plugin tree now carries everything the published repo
needs to accept contributions.

### Added
- **`tests/`** — the fixture-test suite for every `bin/` script moved into the plugin tree,
  with its own `run.sh`; the tree runs its suite standalone.
- **`.github/workflows/ci.yml`** — deterministic CI for the published repo (fixture tests,
  manifest lockstep, `claude plugin validate`); no CI job calls a model API.
- **`.github/workflows/eval.yml`** — maintainer-only manual eval run (`workflow_dispatch`,
  requires the `ANTHROPIC_API_KEY` secret, which fork PRs never receive).
- **`evals/`** — the prompt-regression benchmark (runner, golden-locked grader, frozen
  fixture, variants) now ships with the plugin as local-first tooling; throwaway workspaces
  default to a temp dir. CONTRIBUTING documents the evidence-in-PR eval policy.

## [0.12.1] — 2026-07-20

Audit-gate hardening. Three findings from an automated review of the gate's first
downstream install (a TypeScript project), fixed at the source so future onboards
vendor the corrected scripts.

### Fixed
- **`bin/audit-crosspath.sh` `test_hit()`**: the repo-wide grep for the literal
  `AC-N (SURFACE)` could match the work-item's own `tasks.md` checklist lines, letting a
  checklist-only AC report OK with no real test. Matches under the LCD artifact tree
  (parent of `LCD_SPECS_DIR`) are now excluded. Regression-tested (decoy `tasks.md`).
- **`bin/audit-crosspath.sh` `registry_hit()`**: plan.md path cells are PR-modifiable
  content but were used unsanitized in the file-exists check and grep; cells starting
  with `/` or containing `..` are now rejected. Regression-tested.
- **`templates/ci/lcd-audit.yml`**: the unquoted `for slug in $slugs` loop word-split a
  slug containing a space into fragments that each skipped as "not Deep-lane" — a silent
  audit bypass. Replaced with a newline-safe `while IFS= read -r` loop.

## [0.12.0] — 2026-07-20

Follow-up industry scan (D-019), incremental on 0.11.0's alignment pass: skill-authoring
brought in line with the Agent Skills progressive-disclosure standard, plus a fan-out cost
guardrail. No new skills, commands, or hooks.

### Added
- **Triage fan-out cost guardrail** (D-019): the Deep lane now states when NOT to fan out —
  fan-out must earn its token multiple (genuinely independent surfaces, at least two
  individually substantial); everything else stays in-session.
- **Onboard sizing note** (D-019): always-loaded agent files (CLAUDE.md/AGENTS.md) stay small
  and hand-maintained — append the ~12-line LCD pointer, never auto-generate beyond it.

### Changed
- **Triage fan-out mechanics extracted to a bundled reference** (D-019, progressive
  disclosure): worktree dispatch, Workflow variant, digest contract, and reconcile procedure
  moved verbatim from `skills/triage/SKILL.md` to `skills/triage/references/fanout.md`, read
  at the moment of fan-out. Triage co-loads on every non-trivial work start; the rare
  Deep+fan-out path no longer taxes it. Skill-description audit against
  description-as-trigger guidance: all six already compliant, verified not changed.

## [0.11.1] — 2026-07-08

### Fixed
- **Standard-lane audit path defined** (D-018): triage's Standard lane pointed surface-declaring
  items at `/lcd:audit`, but `audit-crosspath.sh` refuses without Deep's `spec.md`+`plan.md`.
  `commands/audit.md` now defines the Standard exception — the test-presence check (every inline
  `AC-N (SURFACE)` has a passing test carrying that literal token, suite green), no script run,
  result in the JOURNAL LOG, closeout `audit: PASS (test-presence)`. The script stays Deep-only:
  without a plan matrix there is no handler column to check.

## [0.11.0] — 2026-07-08

The industry best-practice alignment pass: a two-agent review (repo map + 2025–mid-2026
industry research, primary sources) confirmed LCD's core bets and closed the gaps it found.
Every closure is a doc line, a template field, a one-cell marker, or a row stamp — no new
skills, commands, or hooks (D-017).

### Added
- **Quick-lane SPEC staleness marker** (D-016, narrows D-014's known boundary): when
  `living-spec: on` and a Quick change alters behaviour already indexed in `SPEC.md`, the
  affected row's Provenance cell gains `· stale: <date>` — a one-cell marker, not a fold
  (folding stays Standard/Deep-only). `reconcile` clears the marker on the next fold of that
  capability; `/lcd:tidy` reports lingering markers. The index flags its own lag instead of
  silently lying where LCD's thesis says most work happens.

### Changed
- **AGENTS.md layering stance made explicit** (D-017, extends D-006): AGENTS.md — now the
  cross-tool standard for agent instructions — carries LCD's shared tool-agnostic layer (onboard
  already appends the pointer there), CLAUDE.md the Claude-specific layer. Onboard and README
  say so; onboard still never creates an AGENTS.md unprompted.
- **In-flight decision capture** (D-017): the DECISIONS template and `rules/lcd.md` now say
  entries are written at the moment of choice (with the alternatives actually weighed), not
  backfilled at closeout.
- **Philosophy docs grounded in primary sources**: `why-lcd.md` and `vs-sdd.md` cite Anthropic's
  context-engineering guidance (attention budget, context rot, progressive disclosure) and Kent
  Beck's spec-first critique (via Martin Fowler) — the sources the pillars independently
  converged with — plus the Spec Kit ecosystem's own drift tooling as confirmation of the
  living-spec problem.

## [0.10.0] — 2026-06-27

### Added
- **Living-spec backfill for existing projects.** 0.9.0's `reconcile` is forward-only (folds at
  closeout), so enabling `living-spec` on a *mature* project produced an empty `SPEC.md` that only
  filled as new work closed — it didn't represent existing behaviour. Adoption now backfills:
  `/lcd:onboard` (retrofit) injects the `spec`/`living-spec` keys into an existing conventions
  block and, on enable, **generates an initial `SPEC.md` from MAP + the actual surfaces** at
  **capability-group altitude** (one row per cluster — a 20-tool MCP server or a 38-route API is a
  few grouped rows, not one-per-item — to honour MAP's "a map, not documentation" discipline).
  Backfilled rows are a lower-confidence tier: `D-NNN (backfill)`, code-derived and **not**
  AC-verified, that **decay into rigor** — `reconcile` supersedes each with a real AC-pinned `D-NNN`
  the next time a work-item touches that capability. Rationale in D-014; first applied to
  a downstream TypeScript project.

## [0.9.0] — 2026-06-27

### Added
- **Living current-state spec (`SPEC.md`) + `lcd:reconcile` compaction.** LCD inherited
  spec-driven development's living-spec limitation: change was tracked as a chain of frozen
  per-work-item specs plus append-only logs, with no single document for "what the system does
  now" — you reconstructed it by replaying the chain. New optional third truth tier: `work/<slug>/
  spec.md` (frozen delta) · `DECISIONS.md` (append-only history) · **`SPEC.md`** (living
  current-state capability index, current-only). The `reconcile` skill folds a closed work-item's
  ACs into `SPEC.md` at closeout (audit PASS / Standard done), reusing `parse-acs.sh` unchanged.
  **Opt-in** (`living-spec: off` by default) — Quick lane and existing projects behave exactly as
  before. `triage` reads the relevant `SPEC.md` surface section when scoping Standard/Deep work;
  `onboard` offers to enable it; `lcd-doctor.sh` warns when it's on but `SPEC.md` is missing.
  Deliberately **not** bidirectional and **not** a CI drift-gate. Rationale in D-012; the
  living-spec problem and LCD's answer are written up in `docs/vs-sdd.md`. Template is
  `templates/living-spec.md` (named to dodge a case-insensitive-FS collision with the work-item
  `templates/spec.md`).

## [0.8.0] — 2026-06-19

### Changed
- **EVAL surface gains must-not guidance** (`rules/ac-convention.md`, `templates/spec.md`): for
  paths whose output can be silently wrong (LLM output, scorers, rankers), authors are now asked to
  pin an explicit **must-not / forbidden behavior** alongside the positive criterion — the failure
  that embarrasses you is usually the presence of a bad trait, not the absence of a good one, and a
  purely positive Given/When/Then can pass while the output is still unacceptable. Expressed through
  the existing AC format (negative AC body or a companion negative-bodied AC) — deliberately **not**
  a new `must-not:` field, so `parse-acs.sh`/`test-gen`/`audit` are unchanged. Prompted by the
  "evals not PRDs" article's `fail_criteria` pattern; rationale in D-011.

## [0.7.0] — 2026-06-11

The improvement-queue pass: close the outcome-measurement loop, cover the compaction reset,
make prompt quality measurable — then use the measurement.

### Changed
- **Deep-lane phase commands de-prescribed** (`specify.md`, `plan.md`, `tasks.md`): numbered
  step enumeration replaced by goal + constraints ("order your own steps; the gates and
  constraints are the contract"). Gates, artifact contracts, the AC format, JOURNAL sync, and
  "What NOT to do" phase boundaries are unchanged; `test-gen`/`audit`/`redgreen-loop` stay
  step-wise (machine contracts). Decided by the planned A/B (D-009): 3 runs/arm on the frozen
  benchmark — exact quality parity (6/6 audit PASS first try, 6/6 suite green), arm-B mean
  tokens ~3% lower (within noise). The step scaffolding was not load-bearing for quality.

### Added
- **Outcome telemetry (closeout lines).** The triage log recorded which lane an item *got*;
  nothing recorded whether the lane was *right*. Standard/Deep work-items now append a one-line
  **closeout** to `<artifact-root>/triage-log.md` at their finish line
  (`date · work · closeout · lane · audit · re-routes · red-green iters · interventions`):
  the audit command writes it on PASS, the red-green loop records its iteration count in the
  JOURNAL LOG to feed it, and `/lcd:tidy` reads triage + closeout lines against each other
  to flag **under-routing** (escalated items) and **over-routing** (Deep items that sailed
  through first try) plus closeout coverage. Quick lane stays closeout-free — its triage line
  is its whole trace. Lane thresholds become data-tuned instead of asserted.
- **Prompt eval harness (dev repo).** The skills are prompts — quality is model-behavioral, and
  until now a rewording could silently degrade Deep-lane output with no regression signal.
  `evals/` (dev level, not shipped) adds a one-command benchmark: a frozen pre-onboarded
  sandbox fixture + a frozen 2-surface scripted feature, one non-interactive Deep-lane run per
  invocation against a chosen `--plugin-dir` variant, graded mechanically (audit gate, suite,
  commit counts, tokens) and golden-locked (`evals/golden/`). A/B experiments (e.g. the
  de-prescription experiment) are now repeated invocations + a read of `evals/results.md`.
  Prereq for safely accepting post-publish PRs that reword skills. Both planned experiments
  ran the same day: specify/plan/tasks de-prescription adopted (D-009, corrected by D-010 to
  "cost parity, quality parity"); the `test-gen` follow-up **rejected** by the same harness
  (quality parity but ~11–14% cost regression — D-010), demonstrating the benchmark can say
  no. Grader metric v2: `modelUsage` volume (subagent-inclusive, scheduling-invariant) + cash
  cost.
- **Compaction-reset coverage.** LCD guarded fresh sessions (SessionStart) and the finish line
  (Stop) but not **compaction** — the most common in-session reset. `lcd-session-context.sh`
  now reads the SessionStart payload's `source`: on `"compact"` it injects a richer resume
  spine (trust-the-JOURNAL note + each active work-item's EDIT BOUNDARY on top of lane/next
  action), because the compaction summary isn't guaranteed to carry it. PreCompact itself has
  no context-injection channel (output contract is block/allow only), so the post-compaction
  SessionStart is the structural injection point — D-008. Fail-open as always; fixture-tested.
- **/loop recipes (docs only — harness feature, never a dependency).** Fan-out monitoring
  (generous-interval digest checks while background implementers run) in the `triage` SKILL,
  and a maintenance cadence in `/lcd:tidy`. Both note: prefer event-driven signals;
  `/loop` fills the gaps between events.

## [0.6.0] — 2026-06-11

Fable 5 leverage pass + publish-prep hardening (follow-up to the open-source-readiness audit).

### Added
- **Onboard appends the LCD pointer to an existing `AGENTS.md`** (the cross-tool agent
  instructions file read by Cursor and others) so non-Claude agents on a team get the artifact
  map and lane discipline too. It never creates the file — only extends one the project already
  uses.
- **`scripts/prep-publish.sh` hardened (dev repo):** the identity scrub (plugin.json author,
  marketplace.json owner, LICENSE copyright holder) and the README repo-slug stamp are now
  automated in `--apply`; the subtree-split publish flow (D-007) is encoded in the header and
  checklist; fixture test `tests/test-prep-publish.sh` covers dry-run purity, dirty-tree
  refusal, and the full apply path.

### Changed
- **Fable 5 leverage pass.** Every skill/command/agent description now leads with its trigger
  condition (the newest model tier under-reaches for capabilities whose descriptions only say
  *what*, not *when*). Deep-lane fan-out guidance is now **async**: worktree-isolated
  implementers run in the background while the orchestrator preps reconciliation and intervenes
  on off-track digests (worktree isolation and merge-based reconciliation unchanged).
  Conservative de-prescription sweep over shouty imperatives; load-bearing guards (fail-open
  hooks, edit boundaries, no-public-push gate) kept intact. Premise docs note that a ~30%
  denser tokenizer raises the cash value of context economy and that LCD's durable artifacts
  double as the memory surface / cold-start payload newer models are documented to benefit
  from. Structural de-prescription of the Deep pipeline is **deferred** to a defined A/B
  experiment (`docs/lcd/work/fable5-leverage/experiment-deprescription.md`).

## [0.5.0] — 2026-06-10

Make the guarantees structural, the adoption frictionless, and the plugin itself tested.

### Added
- **Hooks (`hooks/hooks.json`) — all fail-open.** PreToolUse `lcd-boundary-check.sh` denies edits
  outside an active work-item's EDIT BOUNDARY (the single-agent counterpart of worktree isolation);
  SessionStart `lcd-session-context.sh` injects artifact-root + active work-items with next actions
  (automatic cold pickup); Stop `lcd-staleness-check.sh` blocks finishing once when the resume
  anchor predates the last commit.
- **Named agents (`agents/`).** `lcd-recon` (read-only research, digest contract baked in),
  `lcd-implementer` (boundary + change-manifest contract), `lcd-reviewer` (cross-surface review).
  The recon/triage skills now dispatch them by name instead of re-prompting the roles.
- **`/lcd:doctor`** (`lcd-doctor.sh`): executable health check of the conventions machine
  block — placeholders, watch-mode commands, artifact presence, CLAUDE.md pointer, placement vs
  discovery glob, ac-convention override. Onboard runs it as its quality gate.
- **CI audit gate (opt-in at onboarding):** `templates/ci/lcd-audit.yml` + vendored audit scripts
  under `<root>/ci/` — the cross-path audit blocks PRs for every contributor.
- **Monorepo support:** zone-scoped machine-block keys (`key[<path-prefix>]:`, longest prefix
  wins) honored by the red-green loop and test-gen; `docs/monorepos.md`.
- **`examples/brownfield.md`** — adopting LCD in an existing repo.
- **Test suite for `bin/`** (dev repo): plain-bash fixture tests for parse/audit/doctor and all
  three hooks, plus a CI workflow (tests, manifest sanity, `claude plugin validate`).

### Fixed
- **`ac-convention` never auto-loaded on a non-default artifact root** (its `paths:` only covered
  `docs/lcd`). Onboard now writes a project-local override with globs derived from the chosen
  root; doctor checks for it.
- Doctor's placeholder heuristic no longer flags lowercase substitution tokens (`<slug>`,
  `<surface>`) — only ALL-CAPS template placeholders.

### Changed
- Onboard writes the audit permissions to the **committed** `.claude/settings.json` (team-shared)
  instead of `settings.local.json`; machine-local stays available on request.

## [0.4.0] — 2026-06-06

Make LCD measure itself, and make triage correctable.

### Added
- **Triage telemetry.** Every `triage` now appends one line to `<artifact-root>/triage-log.md`
  (`date · work · n signals · lane · hard · risk`) — the durable trace that lets LCD check its own
  claims (is most work really Quick? is Deep earned?) instead of asserting them. A single shared
  line, not a per-work-item artifact, so Quick lane stays artifact-free. Mirrored in `rules/lcd.md`.
- **Lane-distribution report in `/lcd:tidy`.** Tidy now summarizes the Quick/Standard/Deep split
  from the triage log, and flags **DECISIONS staleness** (commits since `DECISIONS.md` was last
  touched) alongside its existing MAP-drift scan — closing the measurement loop (a log nobody reads
  isn't measurement).
- **Mid-flight lane re-routing.** The `triage` SKILL and `rules/lcd.md` now document how to escalate
  (Quick→Standard→Deep, carrying the work forward) or de-escalate to the lighter lane when the lane
  proves wrong, recording the reason as a `D-NNN`. `refine` fixes steps *within* a lane; re-routing
  fixes the lane itself — triage is no longer a one-shot guess.
- **Explanatory docs** (`docs/why-lcd.md`, `docs/vs-sdd.md`): the idea behind LCD and its
  eight pillars, plus an explicit comparison with spec-driven development tools (GitHub
  Spec Kit). README gains a "Learn more" section linking them.

## [0.3.0] — 2026-05-28

Close the last open triage routing question from the 1M-context repositioning.

### Changed
- **Risk-gated soft-signal accumulation.** Triage Step 2 now distinguishes a *hard trigger*
  (architecture / parallel-surfaces / EVAL / irreversibility) from a *risk signal* (irreversibility
  OR multi-session cold-pickup). A hard trigger still routes to Deep regardless of count; otherwise
  **4+ signals route to Deep only if a risk signal is among them** — pure soft-signal accumulation
  (e.g. "6 small files, local refactor, one-commit revert, may span a session") now **caps at
  Standard** instead of escalating to the full Deep pipeline. Mirrored in `rules/lcd.md`.

### Added
- **Worked-example routing matrix** in the `triage` SKILL — pins the routing edges (incl. the
  previously over-escalated 4-soft-signal case) and serves as the regression anchor for the rule.

## [0.2.0] — 2026-05-28

Leverage Opus 4.8's first-class harness primitives instead of simulating them in prose.

### Changed
- **Native multi-agent fan-out.** Deep-lane parallel surfaces now run each implementer with
  `isolation: "worktree"` — its own branch from the baseline, so a boundary violation is
  *structurally impossible*; the orchestrator reconciles by merging the surface branches. This
  replaces the previous baseline-commit + `git diff --name-only` check (which only *detected*
  violations after the fact).
- **Context-economy premise reframed for the 1M-token window** (`rules/lcd.md`, `README.md`): lanes
  are justified by cost, latency, prompt-cache TTL, attention over long context, and cross-session
  resumability — not "it won't fit."
- **Triage file-count threshold recalibrated** for the 1M era: `3–5 / 6+` → `3–8 / 9+`, with a note
  that file count is a soft cost proxy (never a hard Deep trigger — only architecture, parallel
  surfaces, EVAL, and irreversibility are). No routing downgrade: the Quick line is unchanged.

### Added
- `templates/fanout.workflow.js` — opt-in `Workflow` reference script for large multi-surface
  features: `parallel` worktree-isolated implementers with schema-validated digests, a review stage,
  then the full-suite + audit gate.
- Shared per-surface **change-manifest digest** contract (in `triage` SKILL), schema-validated on the
  Workflow path; `recon` digest gains a schema shape for the same path.
- **Budget-aware** `redgreen-loop` variant when run under a `Workflow` (guards on
  `budget.remaining()`); the in-loop skill keeps the 20-iteration cap + stuck detection unchanged.

## [0.1.0] — 2026-05-26

Initial release as a Claude Code plugin.

### Added
- Three-lane triage front door (`/lcd:triage`) routing work to Quick / Standard / Deep.
- Project onboarding (`/lcd:onboard`): MAP, DECISIONS, conventions, CLAUDE.md pointer.
- Deep-lane pipeline commands: `specify`, `plan`, `tasks`, `test-gen`, `audit`, `resume`, `tidy`.
- Skills: `recon` (current-best-practice grounding), `refine` (autonomous drift correction),
  `redgreen-loop` (autonomous TDD loop).
- Durable artifacts: `MAP.md`, `DECISIONS.md`, per-work-item `JOURNAL.md` with the `lcd-resume:v1`
  cold-start block.
- Cross-path coverage audit (`bin/audit-crosspath.sh`) + AC parser (`bin/parse-acs.sh`).
- Bundled, self-contained rules: `testing`, `no-overengineering`, `no-downgrade`,
  `refinement-protocol`, `versioning`, `commits`, `ac-convention` — overridable per project.
