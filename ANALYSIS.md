# Scadretto analysis and backlog

Review dates: 2026-11-30 to 2026-12-01. Baselines reviewed: `8c3ea92` (v0.1.1)
and later main revisions; at the first consolidation `origin/main` was
`c4a9ba7`, and at the sixth audit's consolidation it was `b77ff0b`.

This document consolidates the read-only `tmp.md` audits and the implementation
work that followed them. Completed items are summarized once, then removed
from the active backlog. Remaining entries include evidence, impact, a
proposed approach and an acceptance check so an LLM can pick them up directly.
Duplicate findings are merged rather than repeated.

## Completed in these audits

- **Binary STL export.** File > Export STL writes the current accepted
  world-space mesh as deterministic little-endian binary STL. It validates the
  exact float32 coordinates that will be stored, rejects degenerate or invalid
  facets, writes atomically, defaults beside the source and disables itself for
  pending, stale, failed or empty previews. Package tests and a focused UI test
  cover format, precision, source fidelity and menu state. PR #143, merged as
  `ef6b7f4`.
- **macOS app icon.** Added all ten app-icon slots, an editable SVG master, a
  deterministic renderer, orphan/staleness checks, CI bundle assertions and a
  packaging gate. The icon is a mint-and-amber isometric source cube. PR #140,
  merged as `66cf3b2`.
- **Searchable shortcut guide.** Help > Keyboard Shortcuts documents the
  existing commands and gestures, filters as you type and handles no results.
  A focused UI test covers opening, searching and filtering. PR #148, merged as
  `1621f04`.
- **Large-source editing.** Source buffers now build line and display indices
  in one pass, expose line/range lookup without prefix scans, and mirror
  committed edits incrementally instead of diffing the whole editor string.
  Package tests cover the new indexing and edit paths. PR #161, merged as
  `00a905d`.
- **Viewport orientation gizmo and Frame Selection.** A clickable orientation
  gizmo follows the camera and standard views, and Frame Selection fits the
  selected occurrence while preserving projection. PR #150, merged as
  `807cd6d`.
- **Model statistics.** Model > Model Statistics reports bounds, triangle
  count, volume and related accepted-scene measurements. The measures are
  prepared off the main actor with the preview geometry. PR #165, merged as
  `f7f1dd8`; off-main preparation follow-up PR #171, merged as `52dd7ff`.

Implemented by the second audit, open at consolidation (GLM review clean; CI
checks were still queued on the shared runners):

- **Editor display conveniences.** View > Wrap Lines, View > Editor Font
  (11-24 pt) and Edit > Go to Line (Cmd-L) move a zero-length caret to the
  requested line. `SourceBuffer` gained `lineCount` and `lineRange(atLine:)`
  with tests. PR #149.
- **Inspector and disk-viewer correctness.** The property popup now follows the
  same writable flag as the value field, so a stale scene or an active
  composition disables both. The disk-version viewer reports the first invalid
  UTF-8 byte instead of substituting U+FFFD. PR #151.
- **Reveal in Finder and Copy Path.** File menu commands for the current
  document, disabled when there is no file URL. PR #155.
- **Viewport reference grid.** View > Show Grid draws a depth-tested decimal
  grid on the model's base plane. The pure geometry builder is unit-tested.
  PR #160.

Implemented by the third audit and merged after local verification. Repository
checks and GLM reviews passed. The macOS pinned-engine jobs remained queued on
GitHub's shared runners, so the equivalent engine verification was run locally
and the CI limitation is recorded rather than reported as a pass:

- **Inspector cancellation.** Escape restores both the active field editor and
  the accepted property value, ends editing without a source mutation and
  leaves undo depth unchanged. The third-bore keyboard workflow covers two
  consecutive cancellations. PR #138, merged as `24f160e`.
- **Empty viewport states.** First launch, evaluation, valid empty results and
  failures now have a purposeful viewport card. Empty outlines no longer show
  a phantom group row, and Open Example is available directly from the empty
  model. PR #139, merged as `c4a9ba7`.
- **Source/model navigation.** Reveal in Model resolves the module call under
  the caret to its executed occurrence and offers the existing chooser for
  repeated calls. Frame Selection is already available from PR #150. PR #141,
  merged as `91d138e`.
- **Native viewport toolbar.** Frame, standard views, projection, edges, axes,
  constellation and comparison are available in a compact toolbar. Toggle
  state stays synchronized with menu actions and across document windows.
  PR #142, merged as `ddb4ddf`.
- **macOS app and UI-test build repair.** The incremental-editor refactor left
  its separator-normalization helper without a caller-visible declaration.
  The macOS UI suite also called the iOS-only `XCUIElement.pinch` API. PR #167
  restores the helper and uses the existing orbit to move the camera before
  Frame Selection; physical pinch remains a manual check. PR #167, merged as
  `e28adf0`.

Implemented by later independent reviews:

- **Inspector popup writability.** The property popup follows the same
  writable flag as the value field. Overlaps PR #151; consolidate when both
  are open. PR #145.
- **Frame Selection and orientation gizmo.** View > Frame Selection and a
  viewport context item frame the selected occurrence through
  `PreviewGeometry.bounds(of:)`, and a clickable view cube in the viewport
  corner tracks the camera basis and snaps to a standard view. Merged as
  PR #150 (`807cd6d`); the overlapping Frame Selection work in PR #147 should
  be closed or rebased onto it.
- **Multi-range caret placement.** Replace All and multi-selection typing now
  leave the caret after the replacement that starts last, through a pure,
  unit-tested `ScadrettoCore.TextReplacement` helper that counts display line
  separators correctly. Merged as PR #162 (`90716e9`).
- **Incremental syntax parsing.** Tree-sitter reuses an edited old tree, and
  an owning handle releases it on success, failure, cancellation and BOM
  change. Adds regression tests for small edits and a BOM change. PR #152.
- **Appearance-matched canvas.** The clear color follows the view's effective
  appearance, covering the first half of E1. PR #153.
- **Open Recent.** The hand-built File menu now offers recent documents from
  `NSDocumentController`, with Clear Menu. PR #157.

Implemented by the sixth audit (Opus 5.5), open at consolidation. Each PR is
cut from main, has unit or UI tests, and passed GLM review to steady state;
the macOS CI jobs were still queued behind about 20 other runs, so CI is not
reported as passed:

- **Window placement and the UI-test layout.** New document windows cascade
  from the frontmost one instead of opening on one shared frame (two documents
  previously sat at exactly `400,90 1120x722`), start at 1280 x 800 with about
  a third of the split for source, and remember the size and pane widths the
  user leaves. A hidden `ScadrettoFixedWindowLayout` default pins 1120 x 658
  content for UI tests, which under the toolbar restores the 608 x 638
  viewport the projected bore points need (see L1). PR #146.
- **Viewport rendering.** 4x MSAA, a graphite gradient background, key and
  fill lights that follow the camera, a restrained highlight and rim term,
  and face orientation by the exact derivative normal and winding, which
  removes MSAA facing dots. Fixes mirrored ghost operands, which were inside
  out in world space. PR #156. Keeps the viewport dark by design; see E1.
- **Semantic syntax colors.** Built-in and project calls, declarations,
  special variables and modifiers get their own kinds and an Xcode-derived
  light/dark palette; numbers and errors keep the ranges the planner uses.
  PR #158.
- **Editor commands.** Return keeps and deepens indentation, a typed `}`
  dedents, Tab and Shift-Tab indent with the file's own step, and Edit gains
  Shift Right/Left, Comment Selection, Go to Line and Find Next/Previous/Use
  Selection. Pure `EditorCommands` in ScadrettoCore; each command is one undo
  step. PR #163 (Go to Line overlaps PR #149).
- **Number scrubbing.** Command-drag a numeric literal in the source to step
  it (Shift x10, Option x0.1), with the preview following pauses and one
  "Change Number" undo step per drag. PR #168 (implements most of K6).
- **Visible-only syntax painting.** Token conversion moved off the main
  thread and painting limited to the shown lines plus a screen of margin:
  156 ms to 0.6 ms per repaint on a 20,000-line file (Debug, p50). Adds the
  large-source typing benchmark. PR #169 (completes B1).
- **Outline symbols and console colors.** SF Symbols per instance kind, red
  cutters, secondary loop bindings, cell reuse, and severity-colored console
  lines. PR #172 (overlaps J18's `codex/console-severity-colors`).
- **Status bar.** Line and column, selection size, encoding with BOM, line
  endings, and a syntax-error button plus Edit > Next Syntax Error (Cmd-').
  PR #173.
- **Keyboard viewport navigation.** Arrow keys orbit, Shift-arrows pan, `+`
  and `-` zoom, with a pure tested mapping. PR #174 (part of J7).
- **Worker log window.** A per-document, scrollable, copyable log window that
  follows evaluations and says when the worker wrote more than 64 KB. PR #175
  (part of I4).
- **Calm stale indication.** A stale scene still loses handles and picking at
  once but dims only after 300 ms, so quick re-evaluations no longer flash the
  viewport on every keystroke. PR #176.

Overlaps for the merger to resolve: #163 and #149 both add Go to Line (Cmd-L);
#156 keeps the viewport dark while #153 makes the clear color follow the
appearance; #172 and `codex/console-severity-colors` both color the console;
#158 and #169 both edit the old `paint` switch (whichever lands second routes
`syntaxColor(for:)` to `SyntaxTheme`); #163 and #168 make the identical
`changeText(label:)` change so they merge in either order.

A duplicate STL export PR from the third audit was closed after the equivalent
implementation reached main.

On 2026-12-18 every PR listed above as open was merged or closed through one
integration branch. Merged: #135, #145, #146, #149, #151, #152, #155, #156,
#157, #158, #160, #163, #168, #169, #172, #173, #174, #175, #176 and #179.
The overlaps were resolved as follows:

- Go to Line keeps #163's command, which selects the target line as Xcode
  does, and finds the line through #149's `SourceBuffer.lineRange(atLine:)`.
- The visible-only painter from #169 takes its colors from #158's
  `SyntaxTheme`.
- #173's status bar takes its error ranges from #169's off-main conversion,
  including the zero-length ranges of missing tokens.
- #172 keeps main's console colors from #170 and adds its outline symbols,
  cell reuse, link styling and singular diagnostic count.
- #156 keeps Knockouts' exact per-triangle normals, which already removed the
  multisampling facing dots, and adds its camera-following lights, highlight,
  rim, graphite background and mirrored-ghost winding fix.
- #176's 300 ms stale dim and Knockouts' punch hold both have to elapse before
  the scene dims.
- #157 keeps #159's Open Recent and adds its error presentation.
- #145 made the same change as #151.

Closed without merging: #147 (Frame Selection, completed by #150), #178 (a
second icon mechanism; #140 ships the icon and the CI and packaging gates
require `AppIcon.icns`), #153 (a light canvas; see E1) and #128 (a macOS 26
deployment target against the macOS 14 target, and a workspace rewrite that
predates #133, #138, #142, #146, #159 and #163). #128's standard app menu
items and View > Show Toolbar were ported.

Afterwards the owner allowed macOS 26 and chose #178's icon over #140's.
#183 raised the minimum to macOS 26, #184 moved #178's artwork into the
existing icon pipeline, and #185 and #186 ported #128's pane commands and
inspector editing onto the current window. #128's `NSSplitViewController`
rewrite, larger window, source status footer and Camera toolbar menu were
left out; the PR descriptions give the reasons.

Deferred review suggestions: the final icon reviews suggested a larger
transparent macOS icon margin and clearer wording about local renderer version
sensitivity. Both are minor polish items left for a follow-up after two
consecutive minor-only review rounds.

The original `tmp.md` files remain in Git history as the complete Step 1
records.

## What is already strong

Scadretto is not a thin OpenSCAD wrapper. It has a real byte-preserving source
model, checked edits, worker/source identity checks, dependency watching,
out-of-process evaluation, a Metal viewport, scene picking, occurrence scopes,
constellation visualization, comparison cuts, accessibility announcements,
3D-mouse input, distribution tooling and unusually honest verification records.

The source-first product contract is coherent. Shared edits are explicitly
scoped, formulas can receive local offsets without being folded, and stale
results cannot navigate or write back. The shared-source constellation and
before/after comparison cut are distinctive features worth keeping prominent.

The source-edit core is careful with raw bytes: BOM and line-ending handling,
checked transactions, stale-revision rejection and inverse edits for undo are
all present and tested. The worker protocol is versioned, identity-bound and
defensively decoded with byte caps, `O_NOFOLLOW`, matrix and bounds validation.
The visual-edit planner is honest about what it cannot verify: `dragBlocker`,
`impactComplete`, `opaqueFrame`, iteration zero and shared paths all degrade to
numeric entry with an explanation instead of a wrong drag.

The existing performance record is encouraging: plate commit-to-frame p95 was
244 ms, plate and stress orbit p95 were 16.7 ms, and typing while busy had 0.7 ms
p95 main-thread handling on the recorded M4 Max. Those numbers cover small
fixtures and do not establish large-document or cold-start behavior.

## Verification performed

- Fetched `origin` and started each review from current `origin/main`.
- Read the implementation plan, architecture, editing rules, verification
  guide, CI guide, performance record, real-Mac report and distribution record.
- Reviewed the app shell, document lifecycle, preview scheduling, source editor,
  inspector, viewport, shaders, worker transport, source transactions, edit
  planner and their tests.
- Ran `swift test --package-path Packages/ScadrettoKit`: all discovered tests
  passed, including the live-worker tests using the checked runtime.
- Built the current app with the shared `Scadretto` scheme: succeeded.
- Inspected the running app's accessibility/layout tree at its default 1120 x
  690 window size. The source pane is 310 pt, the inspector 200 pt, and the
  viewport receives the remainder. The inspector is hidden until selection.
- Reviewed existing UI evidence screenshots. No new trackpad, Retina, VoiceOver
  speech or clean-install test was performed in these reviews.

Implementation verification added during the audits:

- `swift test --package-path Packages/ScadrettoKit` passed after the STL
  precision fix, including a regression that fails when double-precision
  vertices collapse into a degenerate float32 facet.
- The focused export UI test passed on the final code: it reparses a binary
  STL, checks 12 triangles, verifies unchanged source bytes and checks that a
  stale preview disables export.
- The shortcut-guide UI test passed for opening, live search, hidden
  nonmatches and the no-results state.
- The icon build produced `AppIcon.icns` and `CFBundleIconFile = AppIcon`.
  `Scripts/render-app-icon --check` passed, and a temporary orphan PNG was
  correctly rejected. Shell syntax and ShellCheck passed for the changed
  scripts.
- `Scripts/verify-engine` passed locally against the pinned worker and
  reference runtime.
- The full package suite passed again on the consolidated baseline, including
  the live-worker matrix and the STL tests added on main.
- Focused native UI tests passed for inspector cancellation, empty-state
  onboarding, source-to-model framing, toolbar/menu synchronization and STL
  export. The final inspector test passed after the last review assertion.
- All four third-audit implementation branches were rebased onto the
  then-current main and rebuilt successfully. Pinned-engine verification was
  rerun locally after consolidation; the plate symmetric difference remained
  `0.000176826853`.
- The final frame-selection UI test passed after replacing the unsupported
  pinch call, and the app/UI-test target built successfully on current main.
- After all third-audit PRs were merged, the full package suite passed again
  on `ddb4ddf`, including 53 viewport tests, 51 live-worker planning tests and
  34 engine-client tests. `Scripts/build.sh --debug` also passed on that exact
  revision.
- The second audit added package tests for `SourceBuffer.lineCount` /
  `lineRange(atLine:)` (plain, trailing-newline, empty, BOM/CRLF and Unicode
  separators) and for the grid geometry builder (coverage, base plane, decimal
  step and degenerate bounds). `Scripts/build.sh --debug` passed for each of
  its four open PRs.

The sixth audit verified each of its PRs locally on an M4 Max with Xcode 27.2:
the full package suite with the live worker linked (nothing skipped), the
Debug app and UI-test bundle builds, focused new UI tests for each feature,
and before/after measurements for #156 (screenshot crops), #169 (the new
large-source benchmark: 155.7 to 0.56 ms p50 per repaint) and #176 (viewport
brightness after keystrokes). CI uses Xcode 16.4, so compile differences can
still surface there.

At consolidation, the PR repository checks and completed GLM reviews had
passed for the merged work. The macOS pinned-engine CI jobs were still queued
when the PRs were written; the equivalent pinned-engine verification passed
locally. A post-merge icon review was also still running.

## Priority and confidence

- P0: data loss, security or a broken core workflow.
- P1: a common workflow is missing, or a concrete correctness defect exists.
- P2: measurable friction, scalability risk or polish with clear user value.
- P3: larger product bets that need design or compatibility work first.

No new P0 issue was confirmed. A finding's priority is not a claim that every
user will hit it; each entry states its evidence and remaining uncertainty.

## A. Correctness and robustness

### A1. P2: long-lived descendants can hold the log pipe open

Evidence: `WorkerLog.read` drains stdout/stderr until EOF, while the timeout
monitor ends when the direct worker exits (`WorkerProcess.swift:58`,
`WorkerProcess.swift:138`). A descendant inheriting the pipe can keep the read
task alive after the worker is gone.

Impact: theoretical preview hang or retained job directory if OpenSCAD or a
future backend starts a child process.

Proposal: decide whether descendants are supported. If not, place the worker
in its own process group and terminate the group, or bound log draining after
the direct child exits. Preserve complete logs for the normal case.

Acceptance: a test worker that spawns a pipe-holding descendant cannot block
evaluation cleanup beyond the configured bound.

### A2. P2: error status does not distinguish stale geometry from no geometry
well enough in every transition

Evidence: `PreviewWorkspace.update` sets `self.result = nil` and
`self.geometry = nil` when entering a pending state (`PreviewWorkspace.swift:224`),
while `hasGeometry` preserves only a Boolean for the status label. The old mesh
remains visible and dimmed, but picking is disabled.

Impact: the behavior is safe, but users see an out-of-date model without a
persistent explanation of which source revision produced it or an obvious way
to inspect that last-good scene read-only.

Proposal: retain last-good scene identity and expose a compact "Showing last
good preview" state with the revision/time and a Retry action. Keep all edits
and write-back disabled.

Acceptance: syntax error, worker crash, cancellation and dependency changes all
leave an explicitly labeled last-good scene; clicking it cannot create a stale
write-back.

### A3. P2: source size is bounded for workers but not for editor allocations

Evidence: `EngineClient.evaluate` rejects source over 16 MB
(`EngineClient.swift:82`), while `SourceBuffer.init` builds a boundary record for
every Unicode scalar and several whole-buffer copies (`SourceBuffer.swift:76`).
There is no corresponding editor admission limit or large-file guidance.

Impact: a very large source file can consume substantial memory and make each
keystroke expensive before the worker explains that it cannot evaluate it.

Proposal: measure realistic 1-16 MB files first. Then either support them with
incremental indexing or reject them at open with an actionable size limit.

Acceptance: documented limits match actual behavior; opening a file over the
limit never crashes or appears to hang.

### A4. P3: line numbers are recomputed from the whole prefix

Evidence: `ScadrettoDocument.line(of:)` counts newlines in
`bytes.prefix(offset)` on every inspector refresh (`ScadrettoDocument.swift:851`).
`SourceBuffer` already stores `lineEnds`, so a binary search is available.

Impact: selecting features in a large file does O(file) work on the main
thread per refresh. Small next to parsing, but free to avoid.

Proposal: expose a `lineNumber(atByteOffset:)` on `SourceBuffer` and use it in
the inspector; the second audit added `lineCount` and `lineRange(atLine:)` in
the same area.

Acceptance: inspector binding line numbers stay exact for BOM, CRLF and
Unicode separators, and the refresh no longer scans the prefix.

### A5. P2: iCloud and File Provider dependencies are never materialized

Evidence: `DependencyWatch` stats paths, reads bytes and compares digests, but
no `ubiquitousItemDownloadingStatusKey`, `startDownloadingUbiquitousItem(at:)`
or generic File Provider materialization exists in the app. A placeholder
include makes the worker read an empty or missing file.

Impact: a document whose include lives in iCloud Drive fails to preview until
the user downloads it elsewhere, although the plan requires automatic
materialization.

Proposal: before evaluation, check each known dependency's download status,
start downloads, bound the wait, name the pending file in the status area and
retry once current. Use a coordinated read that starts materialization for
non-iCloud placeholders.

Acceptance: opening a document with a not-yet-downloaded iCloud include
downloads and evaluates without manual steps; a bounded failure names the file
and offers Retry/Cancel.

### A6. P3: resolved-winner validation and blocked multi-window keystrokes

Evidence: `ResultDecoder` accepts a `LookupRecord.resolvedWinner` that is
absolute without checking that it resolves to `winner`.
`ScadrettoDocument.changeText` drops a keystroke made while another window of
the same document is composing instead of finishing that composition and
replaying the edit.

Impact: low. The watcher independently resolves symlinks and multi-window
composition is rare, but both lose information the plan asks to preserve.

Proposal: enforce the resolved-winner invariant or drop the field; replay the
insertion when its preconditions still hold.

Acceptance: golden protocol tests reject a mismatched resolved winner; a test
drives typing in one window during composition in another and asserts both edits
survive with one undo entry each.

### Investigated and cleared: worker startup and stop races

The initial review suspected three races in `WorkerProcess`: cancellation
between the stop check and `process.run()`, process exit before `run` installs
its continuation, and a stop requested before `live` is set. All are prevented
by actor isolation. `run` executes the launch section synchronously up to its
`withCheckedContinuation` suspension, so `requestStop` cannot interleave before
`live = true`; a stop requested earlier is caught by the top-of-run check, and
one requested after the suspension terminates the process. No extra locking or
redundant stop checks are warranted. Add deterministic regression tests for
cancellation before launch and immediate process exit so future refactors
cannot silently invalidate this actor-isolation argument.

### Investigated and cleared: console link generation

A console link stores the row index in its `NSNumber`. Both the click handler
and `PreviewSidebar.show(result:)` run on the main actor, so a click cannot
observe a newer `messages` array; the index is valid when the click is handled.
No change is needed. If the console is ever updated off the main actor, the
link should carry the file/span directly instead.

### Investigated and cleared: error-scene outline

Error manifests may not carry a scene, so `PreviewWorkspace.update` passes an
empty instance array for `.modelError` and `.unsupportedDimension`; the outline
is cleared rather than populated with inert rows. No change is needed.

## B. Performance and scalability

### B1. P2: large-source editing repaints and recompares the whole document

Evidence: parsing is asynchronous, but `paint` removes temporary attributes
from the entire buffer and reapplies every syntax range
(`SourceWindowController.swift:555`). `show(_:)` also compares
`editor.string.utf16` with the snapshot's display text and rebuilds a
`TextDelta` over the whole document on every commit
(`SourceWindowController.swift:223`), and `scheduleSyntax` re-parses the whole
buffer on every commit without an old tree. The current benchmark uses the
small mounting plate and cannot detect this.

Impact: large files can stutter even though parsing itself is off the main
thread. CPU and energy use grow with file size, and the syntax snapshot the
planner depends on may lag on a large file.

Proposal: track the text delta and repaint only affected syntax ranges,
including ranges that crossed the edit boundary; skip the text update when the
revision is unchanged; use Tree-sitter's incremental parse with an edited old
tree. Preserve a full repaint for initial load and wholesale replacement, and
keep the planner's stale-snapshot rejection. Add a large-source benchmark.

Status: PR #152 implements incremental parsing with an owning cached tree,
and PR #161 replaces whole-string edit mirroring with incremental source
updates. PR #169 converts runs off the main thread and paints only the shown
lines, measured at 156 ms to 0.6 ms per repaint on a 20,000-line file, and
adds `testBenchmarkTypingInALargeSource` to the benchmark set. With #169 merged
this entry is complete.

Acceptance: editing in a 1 MB source keeps main-thread syntax painting within
the typing budget, and multiline comments/strings retain correct colors after
edits at their boundaries.

### B2. P2: mesh upload and picking preparation rebuild all CPU structures

Evidence: `ViewportMeshUpload.init` allocates float positions, normals and clean
indices for the entire mesh (`ViewportMeshUpload.swift:45`).
`ViewportSurfaceIndex` builds a full BVH up to one million triangles
(`ViewportSurfaceIndex.swift:57`). `PreviewGeometry` also converts every operand
mesh and builds a picker (`DocumentPreview.swift:20`).

Impact: the recorded sub-millisecond preparation applies to small scenes. A
large valid model can cause a long utility-thread preparation phase and high
peak memory. Preparation is off the main actor, which is the correct first
safeguard.

Proposal: benchmark 100k, 500k and 1M triangle scenes. Reuse unchanged operand
meshes across evaluations where identity proves it safe, and consider a
coarser picking fallback when the BVH budget is exceeded.

Acceptance: publish p50/p95 preparation time and peak memory for large meshes;
typing and camera control remain responsive throughout.

### B3. P2: ghost meshes are merged on the main thread

Evidence: `PreviewWorkspace.updateGhost` calls `PreviewGeometry.ghost(for:)`
on the main actor (`PreviewWorkspace.swift:296`), and `ViewportGhost.init`
copies up to `defaultLimit = 600_000` positions and indices. `showGhost` is
called from `ScadrettoDocument.showProperty` and from `PreviewWorkspace.update`.

Impact: selecting a feature shared by many detailed cutters (the documented
stress case is 100 cutters at `$fn = 64`) can copy tens of megabytes on the main
thread, producing a visible stall exactly when the user clicks the model.

Proposal: build the ghost mesh off the main actor (the geometry is immutable and
`Sendable`), or cache ghosts by affected-instance set and triangle budget.

Acceptance: selecting a shared feature in the stress fixture never blocks the
main thread long enough to drop camera frames; the ghost still matches the
affected set.

### B4. P2: the handle overlay is re-uploaded every frame

Evidence: `ViewportRenderer.draw` converts the `[ViewportVertex]` overlay to a
new `MTLBuffer` every frame while a handle or guides are visible
(`ViewportView.swift:1131`). `ScadrettoDocument.guideLimit` is 256 and each
diameter guide emits two 32-segment rings plus four lines, so a 256-instance
shared diameter produces roughly 35k vertices (about 840 KB) per frame.

Impact: dragging a shared diameter across many instances can stutter even though
the mesh itself is static. The M4 benchmark used the five-bore plate, so this
path was not measured.

Proposal: cache the overlay buffer per (handle id, guide set, drag value
bucket) or build the ring/guide geometry once and update only the dynamic tip.

Acceptance: a drag across the 100-cutter fixture with a shared diameter keeps
presented-frame p95 at or below 33 ms.

### B5. P2: the instance outline is rebuilt and eagerly expanded

Evidence: every accepted result reconstructs the complete outline and expands
roots and loop nodes (`PreviewSidebar.swift:135`). Selection is then cleared.

Impact: large procedural scenes can overwhelm the sidebar, lose the user's
place and make selection reconciliation expensive.

Proposal: preserve expansion and scroll position by stable selection path,
virtualize very large outlines if needed, and collapse deep repetition by
default with an explicit "show all occurrences" control.

Acceptance: reevaluation preserves the user's expansion/scroll context when
the scene still contains the selected path; a 10k-instance fixture remains
usable.

### B6. P3: no persistent geometry cache or incremental worker protocol

Evidence: each request launches a fresh worker and evaluates the complete
snapshot (`EngineClient.swift:155`). The performance record explicitly says no
caching or instancing was needed for the measured workloads.

Impact: large projects with long evaluations will always pay full startup and
evaluation cost.

Proposal: do not add a cache speculatively. First measure cold start and large
models, then evaluate worker reuse with explicit cache invalidation and crash
isolation.

Acceptance: a measured workload shows a meaningful win without stale geometry,
memory growth or weakened process isolation.

## C. Missing workflows

### C1. P2: no line-level editing commands

Evidence: the Edit menu has Undo/Redo, Cut/Copy/Paste, Select All and Find, but
no Duplicate Line, Delete Line, Move Line Up/Down or Indent/Unindent.

Impact: common editor operations are missing; users must select and edit
manually.

Proposal: add the standard line commands through the `NSTextView` delegate path,
keeping one undo entry per command.

Status: PR #163 adds Shift Right/Left (Cmd-] / Cmd-[) and Comment Selection
(Cmd-/) as pure `EditorCommands` functions. Duplicate, Delete and Move Line
remain; they fit the same `EditorChange` shape.

Acceptance: each command is one undo entry and preserves bytes outside the
edited range.

### C2. P2: no image or viewport snapshot export

Evidence: there is no snapshot/export menu action or renderer readback API.

Impact: sharing a design explanation, bug report or drawing review requires a
manual screenshot that may omit the intended framing or include desktop UI.

Proposal: add Export Viewport Image… at 1x/2x, transparent or viewport-background
output, and an optional overlay-inclusive mode.

Acceptance: exported pixels match the presented camera and Retina scale;
failed or stale scenes are clearly marked or rejected.

### C3. P2: no mesh or project import beyond source

Evidence: the document type registry declares only the OpenSCAD source type
(`App/Info.plist`). The editing plan explicitly defers imported mesh topology.

Impact: visual users cannot bring an existing STL/3MF into the app as a first
class asset, and there is no project/assembly container for multi-file designs.

Proposal: first add read-only mesh import with explicit asset provenance and a
separate export policy. Treat assemblies and mesh topology editing as larger
follow-on projects.

Acceptance: imported assets remain byte-identical, are visible in the scene,
and cannot be silently rewritten by source edits.

### C4. P2: only translations have spatial editing

Evidence: the planner support table marks rotate, scale and computed vectors
inspect-only (`SupportTable.md`). This is an intentional release boundary, not
an implementation accident.

Impact: common CAD operations still require source editing.

Proposal: add rotate handles next, with a displayed pivot, axis frame, snap,
formula-safe offsets and transformed-parent tests. Scale needs a separate
nonuniform/singular-transform design.

Acceptance: every gesture previews the exact evaluated pose, one gesture is one
undo entry, and transformed or negative-scale parents behave correctly.

### C5. P2: dependency files are opened for navigation but not edited as a coordinated unit

Evidence: diagnostics can open includes, but the transaction API is scoped to
one `SourceDocument`. The plan lists coordinated multi-file editing as later
work.

Impact: library-heavy models require manual switching and can show a preview
that intentionally differs from unsaved dependency text.

Proposal: introduce a project document owning multiple source documents, with a
coordinated transaction and one undo group, before enabling cross-file visual
edits.

Acceptance: changing a library parameter previews every affected open document
and undo restores all affected source files coherently.

### C6. P3: no project/assembly model, constraints or sketches

Evidence: the architecture is deliberately single-source-document centered;
the plan lists assemblies, an interactive 2D sketcher and arbitrary face
editing as extensions.

Impact: Scadretto is excellent at editing one procedural part but is not yet a
complete mechanical-design environment.

Proposal: keep the source-first model. Add assemblies through a project file
that references parts and placements, and introduce sketches only when their
source representation and undo semantics are designed.

Acceptance: projects open offline, preserve part source bytes and support part
replacement without hidden generated files.

### C7. P3: no Quick Look thumbnail or Finder preview

Evidence: the app declares a source document type but no Quick Look extension;
the file named `DocumentPreview.swift` implements evaluation preview, not a
Quick Look provider.

Impact: `.scad` files remain opaque in Finder, reducing discoverability.

Proposal: add a sandboxed Quick Look extension using the same pinned worker or
a safe reduced preview path, with strict timeout and resource limits.

Acceptance: Finder previews a valid source offline, handles invalid source
without hanging, and cannot modify user files.

### C8. P2: no source symbol navigator

Evidence: the sidebar outline is built from executed instances, not source
declarations. Tree-sitter already collects `moduleNames` and calls
(`SyntaxParser`).

Impact: in a long file the user cannot jump to a module or function definition;
the executed outline answers a different question.

Proposal: add a source symbol navigator (modules, functions, assignments) using
the existing syntax snapshot, with a jump action that selects the declaration.

Acceptance: every module and function in the plate is listed and jumps to the
correct line; the navigator updates after an edit.

### C9. P2: no auto-indent or bracket closing

Evidence: `textView(shouldChangeTextInRanges:replacementStrings:)` forwards the
replacement to the document without adjusting indentation.

Impact: writing nested `for`/`if`/`module` blocks is slower and error-prone.

Proposal: on a newline, copy the previous line's indentation; optionally close
`{}`, `[]`, `()`. Must not fight the verified-edit planner or byte preservation.

Status: PR #163 implements indentation (Return deepens after an opener and
splits a bracket pair; a typed `}` dedents; the step follows the file).
Automatic bracket closing remains.

Acceptance: indentation and closing brackets are one undo entry and never
alter bytes outside the inserted range.

### C10. P2: no command palette

Evidence: commands are reachable only through menus and a few key equivalents.

Impact: keyboard-first users must memorize menus; a Cmd-Shift-P palette is now
table stakes for a high-value macOS app.

Proposal: add a palette over `NSApp.mainMenu` actions with a filter field.

Acceptance: every menu command is searchable and runnable from the palette;
the palette is keyboard-only accessible.

### C11. P3: no multi-cursor, code folding or minimap

Evidence: the editor is a plain `NSTextView` adapter.

Impact: expected in a modern editor, but each is a substantial project.

Proposal: treat as backlog; a minimap is the most visible and can be built from
the existing layout manager.

Acceptance: folding and multi-cursor preserve the transaction and undo model.

### C12. P3: no Open Recent menu

Evidence: the app builds its File menu in code, so `NSDocumentController`’s
recent-document list is never surfaced.

Impact: a familiar way to return to recent work is missing; the user must
remember paths or use Finder.

Proposal: populate a submenu from `recentDocumentURLs` when the File menu
opens, open through `openDocument(withContentsOf:display:)`, and offer Clear
Menu.

Status: PR #157 implements this and is open.

Acceptance: opening a recent file creates the usual document with independent
state; the empty state is visible and Clear Menu empties the list.

## D. Interaction, information architecture and accessibility

### D1. P2: the default three-pane layout is cramped on common laptop widths

Evidence: minimum pane widths total 750 pt plus dividers
(`SourceWindowController.swift:15`), and the default window is 1120 pt wide.
At that width the inspector is only 200 pt, leaving 184 pt of content after
insets. Long scope descriptions and property names truncate.

Impact: the signature visual workflow competes with source and console space.

Proposal: use a wider default window bounded by the display's visible frame,
provide a focus mode that temporarily hides source or inspector, and move the
console into a collapsible bottom drawer or separate window.

Acceptance: the example is usable at 1280 x 800 and on a 13-inch display; pane
state persists per window without overlapping controls.

Status: PR #146 opens new windows at 1280 x 800 where the screen allows, with
36% of the split for source, cascades them and remembers size and pane widths.
The focus mode and the console drawer remain.

### D5. P2: no diff review for visual edits

Evidence: visual edits update source and show a short old-token/new-token
message (`ScadrettoDocument.swift:963`), but there is no dedicated source diff
view for a gesture or undo item.

Impact: the product promises reviewable minimal changes, yet users must infer
the result from the editor and inspector.

Proposal: add an expandable "Review source change" row showing the exact
before/after source slice, affected instances and undo action after each
committed visual edit.

Acceptance: review shows byte-accurate source changes for scalar, offset and
prefix edits, and never substitutes normalized formatting.

### D6. P2: diagnostics need a richer navigation surface

Evidence: diagnostics are exposed through one popup menu with a 75-character
one-line summary (`PreviewSidebar.swift:237`).

Impact: many warnings are hard to scan, compare or dismiss; long messages and
source context are hidden.

Proposal: add a filterable issue list with severity, file, line, message and
jump action, while retaining the compact status summary.

Acceptance: every diagnostic remains reachable by keyboard and announces its
file and location; large warning sets do not make the menu unwieldy.

### D7. P3: the status line is thin

Evidence: the preview status shows triangle count and a warning, and the source
status shows "UTF-8" or a syntax-error count. Bounds, part count, evaluation
time, snap and projection are not shown.

Impact: the user must open the worker log or infer scale from the grid; the
bounding box is the number every CAD user wants first.

Proposal: add a readable status readout with bounds, triangles, evaluation
time, snap and projection mode.

Acceptance: the readout updates with each accepted scene and never truncates
the dependency notice.

Status: PR #173 replaces the source status with line and column, selection
size, encoding, line endings and a clickable syntax-error count. Bounds,
evaluation time, snap and projection in a status readout remain; Model
Statistics (PR #165) already shows bounds in a panel.

### D8. P3: accessibility coverage is promising but not fully human-verified

Evidence: the real-Mac report explicitly lists VoiceOver speech/navigation,
trackpad behavior, Retina picking and macOS 14 as unverified.

Impact: automated accessibility-tree checks do not prove a comfortable
assistive experience.

Proposal: run a focused human VoiceOver pass and add reduced-motion, high
contrast and full-keyboard viewport editing checks.

Acceptance: a VoiceOver user can select an occurrence, inspect and edit a
property, compare revisions and recover from an error without the mouse.

## E. Visual design and macOS fit

### E1. P2: the viewport does not follow the system appearance

Evidence: `ViewportView` hard-codes a dark clear color
(`ViewportView.swift:209`), `ViewportRenderer.draw` hard-codes the warm base
color, and the overlay colors are hard-coded dark plates in
`ConstellationOverlay.swift`, `ComparisonCutOverlay.swift` and
`CaliperOverlay.swift`. The editor and sidebar use system colors, so in Light
Mode the window is split between a light chrome and a dark viewport.

Impact: the app looks unfinished in Light Mode and ignores the user's
appearance setting.

Proposal: add an appearance setting (Automatic / Dark / Light) or observe
`NSApp.effectiveAppearance`; drive the clear color, base color, grid and
overlay plates from it. Consolidate the repeated brass/mint/ink literals into
one semantic palette.

Status: PR #153 observes `viewDidChangeEffectiveAppearance` for the clear
color only; base color, grid and overlay palettes remain hard-coded. PR #156
deliberately keeps a dark graphite gradient in both appearances: the handle
guides are light cyan (`ViewportDiameterHandle.swift`, `ViewportLinearHandle.swift`)
and the caliper, comparison and constellation plates are light ink on dark
plates, so a light canvas needs those palettes first. Decision on
2026-12-18: the viewport stays dark. PR #156 is merged and PR #153 is closed;
revisit a light canvas together with light handle and plate palettes.

Acceptance: all states meet contrast requirements in light and dark
appearance; selection remains visible without relying on color alone.

### E2. P2: viewport shading is functional but visually flat

Evidence: the fragment shader uses one directional light and a Z-up hemisphere
fill (`ScadrettoShaders.metal:45`). There are no shadows, ambient occlusion,
material cues or rim highlights.

Impact: intersecting features and deep bores can be harder to read, and the
viewport feels less premium than the interaction design.

Proposal: add a restrained studio-light rig with a soft key, cool fill and
subtle rim or specular. Evaluate SSAO only after profiling; do not trade frame
pacing for decoration.

Acceptance: mounting-plate depth is easier to read in blind comparison, and
stress-orbit p95 remains at or below 33 ms on the reference machine.

Status: PR #156 adds 4x MSAA, camera-relative key and fill lights, a Blinn
highlight and rim term and a gradient background. Shadows and ambient
occlusion remain, and stress-orbit frame pacing was not re-measured.

### E4. P2: typography and color are inherited rather than art-directed

Evidence: syntax colors use system blue/purple/brown and the rest relies on
default AppKit styles (`SourceWindowController.swift:580`). There is no theme
layer or visual hierarchy for selection, scope and evaluation state.

Impact: the app is native and accessible, but lacks a memorable identity and
uses the same visual weight for routine status and important scope warnings.

Proposal: define a small semantic style palette for code, selection, scope,
warning and stale states. Respect system accent/contrast settings and offer a
high-contrast option.

Status: PR #158 adds semantic token kinds and `App/SyntaxTheme.swift` with
Xcode-derived light and dark colors; PR #172 colors console severities. The
palette for selection, scope and stale states remains.

Acceptance: all states meet contrast requirements in light and dark
appearance; selection remains visible without relying on color alone.

### E5. P3: motion and delight are underused outside editing

Evidence: comparison reveal has a short ease-out animation
(`ViewportView.swift:421`), but scene replacement, framing and selection are
otherwise immediate.

Impact: spatial continuity can be improved without adding visual noise.

Proposal: add subtle camera framing transitions and cross-fades only when they
do not delay interaction. Respect Reduce Motion and suppress animation during
drag and rapid typing.

Acceptance: Reduce Motion produces immediate equivalent states, and animations
never block input or make stale geometry look current.

## F. Novel or quirky ideas worth exploring

### F1. P2: "source constellation" should become a general relationship lens

The existing Option/drag constellation is the best idea in the product. Extend
it from shared edits to include dependencies: show which file and expression
feeds the selected feature, with unsaved-file warnings on the connecting line.
Keep it optional and quiet by default.

Acceptance: it explains one selected feature in under five seconds and never
draws attention during ordinary typing.

### F2. P2: printable confidence check

Before STL export, offer an optional nonblocking checklist: watertight result
from OpenSCAD, nonzero volume, model bounds, thin-wall warning based on a
user-selected nozzle/process, and triangle count. Present findings as
information, not as an unsupported claim that the part is printable.

Acceptance: checks are derived from the actual exported mesh, explain their
limits and never block export without an explicit user choice.

### F3. P2: parameter playground and overview

The worker already traces named parameters and module arguments. Generate a
small gallery of safe numeric variations for one selected parameter, evaluate
them in parallel within the worker budget, and let the user promote a variant
to the real source. A read-only parameter overview panel (name, evaluated
value, affected instance count) is the first slice and needs no evaluation.

Acceptance: each tile shows its exact source edit, evaluation time and
geometry; closing the playground leaves the document untouched unless a tile
is promoted.

A Customizer-style first slice: list top-level numeric assignments, reading
OpenSCAD's `// [min:step:max]` comments for slider ranges, and write each
change back as a literal replacement through `changeText` with one undo step
per gesture (Enter, stepper click or slider release). The planner already
supports active-file named parameters, and PR #168's gesture undo group can be
reused for slider drags.

### F4. P3: reversible "what changed?" timeline

Use the existing checked transactions and scene comparison to build a visual
timeline of parameter edits. Each entry can restore source and camera together.
This is more useful than a generic undo stack because it preserves design
intent. The app currently keeps only one last-good result, so this needs a
small history of accepted results.

Acceptance: timeline restore is one undoable transaction and preserves
untouched source bytes.

### F5. P2: measurement tool

The picker already returns a world-space hit point. A click-click measure mode
that shows a caliper and the distance (and optionally the vector) between two
surfaces would be genuinely useful and matches the existing instrument
language.

Acceptance: click two points on the plate, see a dimension line and a value;
Escape cancels and no source bytes change.

### F6. P2: camera bookmarks

`ViewportCamera` is a value type; saving and restoring a handful of poses is
trivial. The 3D mouse already has a Menu button that returns to the opening
view, which is a one-slot version of this.

Acceptance: bookmark the current view, orbit away, restore from the menu.

### F7. P2: binding trace and "explain this value"

The engine's `chain` and `inputs` are already decoded. A read-only tree that
shows how the selected value was produced (`d ← hole_d ← argument ← literal`),
with a plain-language sentence, would make the "why can't I drag this?" cases
legible instead of a one-line message.

Acceptance: select a computed value and see every step with its source span;
the sentence names the controlling parameter and the line.

### F8. P2: hover dimension readout

Hovering a surface could show its diameter or the local point in a tooltip,
using the existing picker. This is a small delight that fits the caliper theme.

Acceptance: the readout appears only while hovering a pickable surface and
does not interfere with camera or handle gestures.

### F9. P3: blueprint mode

A viewport mode that draws the mesh as edges over a grid with a paper-like
background and hides the ghost. Cheap once the grid and appearance work exist,
and it makes the app feel like a real drafting tool.

Acceptance: the mode is a toggle, respects Reduce Motion and does not change
the shaded model's geometry.

### F10. P3: snap tick marks

Drag snap already performs `NSHapticFeedbackManager.alignment`. A visible tick
mark on the caliper at each snapped value would make the snap legible.

Acceptance: ticks appear only while dragging with a nonzero snap increment.

### F11. P3: quick library insertion

A palette of common OpenSCAD modules and snippets (`difference()`,
`linear_extrude()`, `minkowski()`) that inserts at the cursor. Requires care
with the byte-preservation and undo model.

Acceptance: insertion is one undo entry and preserves surrounding bytes.

### F12. P3: sound design

A subtle click on snap and a soft confirmation on commit, off by default. The
app already uses haptics; audio is the natural companion.

Acceptance: sound respects the setting and never plays during rapid typing.

## G. Test and release gaps

### G1. P2: expand the performance matrix

The current benchmark is a strong baseline but covers only the small plate,
100 cutters, warm workers and a 1x 60 Hz display. Add cold launch, first text
render, large source editing, large mesh preparation, Retina/120 Hz frame
pacing, many-open-document scheduling and low-memory behavior.

Acceptance: publish raw logs, machine/toolchain details and percentiles for
each workload; do not infer large-scene performance from the existing plate
numbers.

Status: PR #169 adds large-source typing (`typing-large.jsonl`, a `syntaxPaint`
timing record and a report section). The other workloads remain.

### G2. P2: test the distribution experience, not only the package

The release checklist still has an open notarization/Gatekeeper/clean-install
gate. Also verify the custom icon, export file type association, offline worker
resources and first-run example on a clean account.

Acceptance: the final DMG passes the documented distribution gate with
checksums and a recorded clean-Mac result.

### G3. P3: establish visual regression coverage

UI tests assert behavior and take screenshots, but there is no stable visual
baseline for the viewport, inspector or empty state.

Proposal: capture deterministic reference images for representative states
and compare structural regions rather than fragile whole-screen pixels.

Acceptance: unintended layout or shading changes fail CI, while font
rendering, display scale and theme differences are handled explicitly.

### G4. P2: cover the new editor commands with UI tests

The second audit's editor commands (wrap, font size, go to line), menu items
(Reveal, Copy Path, Show Grid) and inspector state were verified by package
tests and a Debug build, but not by the native UI test plan.

Proposal: add focused UI tests for menu state, wrap behavior, go-to-line
selection and the disabled inspector popup.

Acceptance: the UI suite passes on the merged revision and fails when the
behavior regresses.

## I. Additional consolidated backlog

These entries preserve the unique findings from the third audit. Findings
already covered above are referenced instead of duplicated.

### I1. P1: queue conflict presentation instead of dropping it

Evidence: `ScadrettoDocument.present` returns early when a sheet is already
attached or no window is available. Activation triggers a disk check but does
not guarantee that an already-known conflict is presented again.

Impact: a conflict discovered during another sheet can remain internally
pending without a visible decision, which is risky for an autosaving editor.
The exact race still needs a controlled reproduction.

Proposal: separate conflict state from sheet presentation. Keep one pending
presentation per window and show it after the current sheet closes, on
activation or when a new window opens. Bind overwrite approval to the
reviewed bytes as today.

Acceptance: a conflict raised during a modal sheet appears exactly once after
dismissal; closing and reopening a window never hides it; a second external
write requires a fresh decision.

### I2. P1: add OpenSCAD and document-symbol completion

Evidence: the editor has syntax coloring and find/replace but no completion.
Users must remember builtin signatures, module arguments and special
variables. C8 covers source navigation; this entry covers inline completion.

Proposal: add a native completion path with builtin signatures, document
variables/modules and dependency symbols. Preserve plain-text storage, IME
composition and CRLF behavior. Completion must never replace a larger source
span than the token being completed.

Acceptance: accepting a completion is one undoable edit; dismissing it leaves
bytes unchanged; composition and byte-fidelity fixtures still pass.

### I3. P2: add a conservative formatting and lint action

Evidence: there is no formatter or lint command. C9 covers auto-indent; this
entry covers an explicit whole-document action.

Proposal: add a whitespace-only formatter and a separate structural linter.
Always show a diff and require confirmation. Never format implicitly on save.

Acceptance: Cancel changes no bytes; comments, strings and line endings
survive accepted formatting; lint remains clearly separate from evaluator
diagnostics.

### I4. P2: complete the diagnostic and worker-failure experience

Evidence: diagnostics live in a one-line popup, and worker logs are shown in
a raw modal alert truncated to 4,096 characters. This extends D6.

Proposal: add severity markers in the source ruler, previous/next diagnostic
shortcuts and a compact banner. Add a structured worker-failure view with a
plain-language summary, likely cause, Retry, Copy Log and Settings actions.

Status: PR #175 moves the log to a scrollable, copyable window that follows
evaluations and reports truncation; PR #173 adds Next Syntax Error (Cmd-') for
Tree-sitter errors. Ruler markers, worker-diagnostic navigation and the
structured failure view remain. A healthy worker writes nothing to its log,
since messages travel in the result, so the failure view matters more than the
raw log.

Acceptance: every diagnostic is keyboard reachable with file and location;
stale diagnostics are labeled; a worker failure never blocks source editing
and its raw log remains secondary.

### I5. P3: add explicit unit-aware property entry

Evidence: property fields accept bare model-unit numbers, while makers commonly
think in millimetres or inches.

Proposal: keep model units canonical. If units are introduced, make the
document convention and conversion explicit and continue writing plain
model-unit literals unless the user chooses otherwise.

Acceptance: no hidden conversion changes existing files; the inspector always
names the unit; comma-decimal input remains correct.

### I6. P2: make the sidebar adaptive and fix editor scrolling

Evidence: the right sidebar permanently splits Instances and Console, with the
empty console taking substantial space. The source pane also shows a horizontal
scroller for short files because its document width is unbounded. This extends
D1 rather than creating a second layout backlog.

Proposal: use contextual Inspector, Instances and Console tabs or collapsible
sections with remembered heights. Add the focus mode described in D1. Use an
overlay horizontal scroller and size the text container to the visible width
until a long line requires scrolling.

Acceptance: the plate remains usable at 1280 x 800 and at the 780-point
minimum window width; short files show no horizontal scroller; long lines
scroll correctly; pane state survives reopen.

### I7. P2: add dependency and asset navigation, and explain 2D results

Evidence: diagnostics can open dependencies, but there is no project file
table. A valid top-level 2D result receives an unsupported diagnostic without
a useful viewport explanation.

Proposal: show resolved includes, imports, fonts and unresolved paths in a
Files section with kind, location and state, reusing the evaluation file
table. Give unsupported 2D a purposeful state card with its source range and
a clear statement that 3D write-back is unavailable.

Acceptance: dependency replacement updates the list and preview; unresolved
paths name the searched roots; 2D source stays editable and never gains a 3D
handle.

### I8. P3: extend the product's distinctive instruments

Evidence: the caliper, constellation and comparison cut already provide a
strong interaction identity. F1, F4 and F7 cover the relationship lens,
revision timeline and binding trace.

Proposal: explore four bounded additions: a Recipe Lens card that explains
one selected feature's source chain; a one-line impact preview before shared
edits; a curated example gallery where each file teaches one interaction; and
session-only measurement receipts that expire when their binding disappears.

Acceptance: each instrument explains one feature in under five seconds, stays
quiet by default, is keyboard accessible and never introduces hidden saved
document state.

### I9. P2: split user documentation from contributor documentation

Evidence: the README still calls the app a developer app and directs users
into the implementation plan, while the repository now contains a polished
packaged release.

Proposal: write a user guide covering gestures, editing scopes, units,
dependencies, export and recovery. Keep architecture, worker protocol and
release checks in the contributor documentation.

Acceptance: a new user can complete the example workflow without reading the
implementation plan; contributor commands remain discoverable.

## Third-audit consolidation map

The third audit's original `tmp.md` remains in Git history. This table accounts
for every finding without duplicating active entries.

| Original IDs | Disposition |
|---|---|
| A1 | Existing A2, last-good preview state. |
| A2, A3, A5, A6, D3 | Reveal in Model merged in PR #141; inspector and empty states merged in PRs #138 and #139. Frame Selection merged in PR #150. |
| A4 | New I1; reproduce the sheet race before changing conflict state. |
| B1 | PR #161 completed incremental source mirroring and indexing; PR #152 completed incremental parsing. Changed-range repaint remains in B1. |
| B2 | Existing B1 and B5, syntax and outline work. |
| B3, B4, B5 | Existing G1, B6 and B2, measurement before caching or reuse. |
| C1 | New I2, completion. |
| C2 | Existing C8, source symbols. |
| C3 | New I3, explicit formatting. |
| C4 | Existing D6 and new I4, diagnostic navigation. |
| C5 | New I5, explicit units. |
| C6 | Existing F3, parameter overview and playground. |
| D1 | PR #142, merged as `ddb4ddf`. |
| D2, D9 | Existing D1 and new I6, adaptive layout and focus mode. |
| D4 | Completed app-icon work recorded above. |
| D5, D6, D8 | Existing E2, E3 and E4, shading, gizmo and typography. |
| D7 | New I6, horizontal editor scrolling. |
| E1 | Completed STL export recorded above; duplicate PR closed. |
| E2 | Existing C7, Quick Look. |
| E3, E5 | New I7, dependency navigation and 2D explanation. |
| E4 | Existing B5, large-outline navigation. |
| E6 | Existing C5, coordinated dependency editing. |
| E7 | Existing F4, revision timeline. |
| F1 | Existing F1, F7 and new I8, relationship and Recipe Lens. |
| F2, F3, F4, F5 | New I8 and existing F4, impact preview, gallery, receipts and timeline. |
| G1 | Existing D8 and G2, native hardware gates. |
| G2 | Existing G3, visual regression coverage. |
| G3 | New I4, worker-failure user experience. |
| G4 | New I9, documentation split. |

Review suggestions not carried into the backlog: the screenshot-only framing
assertion was strengthened but remains supplemental to camera math tests; the
non-main-file navigation comment was rejected because dependency files open
as their own document and are the main file of that evaluation.

## J. Fourth audit additions (2026-11-30)

Two concurrent fourth audits of the same `8c3ea92` baseline were completed
after the three audits above. They confirm A-I and add the findings below,
which were not already recorded. Overlaps are named rather than repeated.
J1-J10 come from the first audit; J11-J18 come from the second (worktree
`unusual-puma`).

### J1. P2: a viewport pick with no editable property steals keyboard focus

Evidence: `selectFeature` calls `refreshInspector(highlight: true)`. When the
occurrence has no usable property, `refreshInspector` reaches
`App/ScadrettoDocument.swift:750` and calls `reveal`, which ends in
`SourceWindowController.reveal` making the editor first responder. The plan
requires a viewport pick to highlight without taking focus unless Reveal in
Source was invoked.

Impact: clicking a surface with no numeric property moves focus to the text
view, breaking the viewport keyboard path (Space compare, constellation arrow
keys) until the user clicks the viewport again.

Proposal: use `highlightSource` for the no-property path and leave focus alone.

Acceptance: a UI test clicks a non-editable surface and asserts the viewport is
still first responder.

### J2. P2: `reveal` drops non-source dependency kinds

Evidence: `ScadrettoDocument.reveal(file:span:in:)`
(`App/ScadrettoDocument.swift:1468`) opens only `.include` and `.use` files.
Diagnostics and console links into `.import`, `.surface`, `.dxf` or `.font`
files are silently dropped. The third audit rejected the broader version of
this comment because include and use files open as their own document; the
asset kinds remain unhandled.

Impact: a diagnostic in an imported asset cannot be navigated to at all.

Proposal: open the asset in a read-only viewer or explain that Scadretto cannot
edit it; never silently do nothing.

Acceptance: every diagnostic with a file ID offers a visible action and a
reason when it cannot open the file.

### J3. P2: error manifests must still carry exactly one main file

Evidence: `EngineResultDecoder.decodeTables` always requires `mainFiles == 1`
(`EngineResultDecoder.swift:330`). The golden error manifest includes the main
file, so this holds today, but a worker that fails before describing the main
file would have its `modelError` turned into a decode failure.

Impact: a legitimate model error could surface as a protocol or decode error.

Proposal: apply the main-file identity check only for `status == .ok`; for an
error manifest, validate the main file when it is present. Add a golden error
job without a main file.

Acceptance: a worker error before the main file is described still reaches the
user as a model error, not a decoder failure.

### J4. P2: untitled worker workspaces accumulate

Evidence: `WorkerJobStore.makeUntitledWorkspace` (`WorkerRuntime.swift:108`)
creates `untitled-<documentID>` and never removes it. The session directory is
removed on deinit, so this is bounded by the session, but a long-lived app with
many untitled documents leaves directories under
`Caches/ch.lkmc.Scadretto/sessions`.

Impact: unbounded cache growth in the worst case; no functional defect.

Proposal: remove the workspace when the document closes, or cap and prune old
untitled directories at session start.

Acceptance: opening and closing many untitled documents does not grow the cache
without bound.

### J5. P2: undo and redo do not update AppKit's change count

Evidence: `ScadrettoDocument.commit` calls `record(.changeDone)` only when
neither undoing nor redoing (`ScadrettoDocument.swift:602`). The document
overrides `isDocumentEdited` and `hasUnautosavedChanges`, so close, quit and
autosave behave, but AppKit's own change count and any menu item relying on
`super.validateUserInterfaceItem` can disagree.

Impact: saved and edited state can be reported inconsistently to AppKit.

Proposal: record the change on undo and redo too, or assert that every consumer
uses the overrides, and add a UI test for the Save menu state after undo.

Acceptance: the Save menu and the window edited indicator agree after undo and
redo.

### J6. P2: inspector choices and plans are rebuilt on every preview update

Evidence: `refreshInspector` calls `PropertyChoice.choices(on:among:)` and
`showProperty` re-plans the edit on every accepted result
(`ScadrettoDocument.swift:834`). The result is small for typical scenes, but a
large scene with many instances makes the choice walk and the affected-set scan
O(n) per update.

Impact: inspector refresh cost grows with scene size even when the selection is
unchanged.

Proposal: cache the choice list per (selection path, scene identity) and
invalidate it on selection or scene change.

Acceptance: reevaluating a 10k-instance scene with an unchanged selection keeps
inspector refresh within the typing budget.

### J7. P2: pane visibility toggles, local axes and keyboard zoom/pan

Evidence: the View menu has no editor/inspector/outline toggles, the viewport
draws only world axes, and there are no keyboard zoom or pan commands.

Impact: the three-pane layout cannot be adapted to a small screen or a focused
task; the selected occurrence's own frame is never shown; a keyboard-only user
cannot zoom or pan without a gesture.

Proposal: add pane visibility commands that persist per window, a local-axes
toggle for the selected occurrence, and zoom in/out plus pan commands. I6 covers
the adaptive sidebar; this adds the commands it needs.

Acceptance: pane state persists without overlapping controls; local axes and
the zoom/pan commands are reachable by keyboard and hide in 2D or empty views.

Status: PR #174 adds keyboard orbit, pan and zoom for a focused viewport. Pane
toggles and local axes remain.

### J8. P2: no document Duplicate command or inspector stepper

Evidence: File has Save As but no Duplicate, and `DiameterInspector` commits
only on Return.

Impact: common document and numeric-entry workflows need extra steps.

Proposal: add File > Duplicate (`NSDocument.duplicate()`) and a small stepper
with an arrow-key nudge bound to the snap increment.

Acceptance: Duplicate creates an independent document with its own undo stack;
stepper changes are one undo entry and respect the property constraint.

### J9. P3: the ruler is fixed-width and the status has no cursor position

Evidence: `LineRuler.ruleThickness` is a fixed 54 pt
(`SourceWindowController.swift:708`), and the source status alternates between
the encoding and a syntax-error count (`SourceWindowController.swift:607`).

Impact: five-digit line numbers can clip, and there is no line/column readout.

Proposal: size the ruler to the largest visible line, and add `Ln X, Col Y` to
the status. This complements D7's richer readout and I4's gutter markers.

Acceptance: cursor position updates on caret movement; large line numbers stay
inside the ruler.

Status: PR #173 adds `Ln X, Col Y` (columns in characters). The ruler width
remains.

### J10. P3: disabled inspector controls do not explain themselves

Evidence: every disabled property already has a reason string in
`DiameterInspection.detail`, but the control itself carries no tooltip or
symbol indicating that a reason exists.

Impact: users discover the reason only by reading the detail line, and the
`dragBlocker` explanations are easy to miss.

Proposal: add a small info button or tooltip to a disabled field that reveals
the reason, and pair color with a glyph.

Acceptance: VoiceOver reads the reason for a disabled control without leaving
the inspector.

### J11. P1: hexadecimal text in a dimension field is silently accepted

Evidence: `PropertyEntry.value(of:)` used Swift's `Double`, which parses
`0x10` as `16`. A user typing a hex literal into a diameter field would commit
`16` without a warning, the same class of silent guess the plan forbids for
grouped input.

Impact: silent source change and a surprising evaluated value.

Proposal: refuse `0x` forms before parsing. Implemented in PR #166, merged
as `df54c91`.

Acceptance: `0x10`, `-0x10` and `0x1.8p0` are refused; decimal, exponent and
locale decimal separators still parse.

### J12. P2: File > Open Recent is missing

Evidence: the File menu had New, Open, New Window, Close, Save, Save As and
Revert. `NSDocumentController` maintains a recent-document list, but no menu
exposed it.

Impact: recent files are unreachable, a basic macOS document-app affordance.

Proposal: add an Open Recent submenu populated on open from
`recentDocumentURLs`, with the standard Clear Menu item. Implemented in
PR #159, merged as `0de27ca`.

Acceptance: opening a file makes it appear in Open Recent; Clear Menu empties
it; the list updates without a restart.

### J13. P3: ComparisonCutOverlay hit-testing converts an already-local point

Evidence: `ComparisonCutOverlay.hitTest` does `convert(point, from: superview)`,
but AppKit passes `hitTest(_:)` a point in the receiver's local coordinates.
It works today only because the overlay's frame always equals its superview's
bounds.

Impact: latent. Any future inset would shift the divider and pin hit areas.

Proposal: use the point directly, or add a test that pins the framework
contract before changing it.

Acceptance: a hit test on the divider's edge returns the overlay even when the
overlay is inset from its superview.

### J14. P3: the engine pending queue limit is global

Evidence: `EngineClient.pendingLimit = 32` counts requests across all open
documents (`EngineClient.swift`).

Impact: a burst of more than 32 rapid edits across documents can fail with
"queue is full" until a worker frees. The per-document debounce makes this
unlikely in normal use.

Proposal: measure a realistic multi-document burst, then use a per-document
bound or a larger global bound.

Acceptance: 33 rapid edits across documents do not fail with a full queue.

### J15. P3: SourceBuffer display text is lossy for U+2028/U+2029

Evidence: `SourceBuffer.displayText` maps those separators to LF. The byte
table keeps edits correct, but `TextDelta.between` compares display strings.

Impact: typed separators are normalized by `normalizedEditorSeparators` and
covered by tests; the residual risk is a marked-text commit containing
U+2028/U+2029 from the input system.

Proposal: document the normalization boundary; add a composition fixture if
the input system can produce one.

Acceptance: no typed, pasted or dropped U+2028/U+2029 reaches the source.

### J16. P3: picking tolerance is scene-scale dependent

Evidence: `ViewportPicker` uses `sceneDiagonal * 1e-8`, clamped to
`[1e-9, 1e-5]` (`ViewportPicking.swift`).

Impact: very small parts may miss or falsely match; very large scenes may merge
close walls.

Proposal: add a tiny-part fixture and a close-parallel-wall fixture; record the
tolerance in the worker protocol.

Acceptance: a 1e-4-scale part picks its own wall; two walls 4e-9 apart remain
distinct at the plate scale.

### J17. P3: constellation markers recompute every drag frame

Evidence: `SourceWindowController.updateConstellation` is triggered by
`onOverlayGeometryChange` on every handle-drag frame. The marker set depends on
the scene and baseline, not the drag value.

Impact: wasted main-thread work on large scenes during a drag.

Proposal: cache markers per (scene, selection, baseline) and reproject only the
selected marker while dragging.

Acceptance: dragging a shared diameter on the 100-cutter fixture does not
rebuild the marker set per frame.

### J18. P3: console messages have no severity color

Evidence: `PreviewSidebar.rebuildConsole` draws every row in `labelColor`.

Impact: warnings and errors are hard to scan in a long console.

Proposal: map error, warning, deprecated, echo and trace groups to system
colors, keeping the text and filter unchanged. Branch
`codex/console-severity-colors`; PR #172 implements the same mapping and keeps
linked lines in their severity color with an underline.

Acceptance: severity is distinguishable without relying on text alone.

## Fourth-audit consolidation maps

The two concurrent fourth audits produced separate `tmp.md` records. Each table
accounts for one without duplicating active entries.

### Fourth audit A (baseline `8c3ea92`)

| Original IDs | Disposition |
|---|---|
| B1, B3 | Implemented as PR #162, multi-range caret. |
| B2 | New J1, focus steal on a pick without a property. |
| B4 | New J2, asset-kind reveal. |
| B5 | New J3, error-manifest main file. |
| B6 | New J4, untitled workspace leak. |
| B7 | New J5, undo/redo change count. |
| B8 | Existing A4 and B1, line-number and whole-document recompute. |
| P1, P2, P3, P4, P6 | Existing B1, B5, B2, B2, B6. |
| P5 | New J6, inspector choice caching. |
| F1 | Implemented as PR #150, Frame Selection; existing D3. |
| F2, F4 | New J7, pane toggles and local axes. |
| F3 | PR #141, Reveal in Model. |
| F5, F6, F7 | Existing C9, I4, B5. |
| F8 | New J7, keyboard zoom/pan. |
| F9 | New J5, Save menu state. |
| F10, F11, F20 | Done: STL export, empty states (PR #139), grid (PR #160). |
| F12, F13 | New J8, Duplicate and stepper. |
| F14, F15, F16, F17, F18 | Existing F6, F5, F3, C11, C10. |
| F19, F21 | Done: model statistics (PR #165), appearance (E1). |
| V1, V2, V8 | Done: icon (PR #140), toolbar (PR #142), gizmo (PR #150). |
| V3, V5, V6 | Existing E1, E4, I6. |
| V4, V7 | New J9, status cursor and ruler width. |
| V9 | Existing E3. |
| Delight ideas 1-15 | Existing F1-F12, I6-I8, D5 and new J1, J8, J9. |
| I1-I10 candidates | I3 and I5 implemented (PR #150, #162); the rest map to the entries above. |

### Fourth audit B (worktree `unusual-puma`)

| Original IDs | Disposition |
|---|---|
| B1 hex entry | New J11; PR #166, merged as `df54c91`. |
| B2 comparison hitTest | New J13. |
| B3 worker stop race | Cleared under "worker startup and stop races". |
| B4 global pending limit | New J14. |
| B5 picking tolerance | New J16. |
| B6 mesh upload drops bad triangles | Existing B2; decoder already validates. |
| B7 lossy display text | New J15. |
| B8 failed-scene outline | Cleared under "error-scene outline". |
| P1/P2 overlay allocation | Existing B4. |
| P3 constellation recompute | New J17. |
| F1 app icon | Completed app-icon work. |
| F2 Open Recent | New J12; PR #159, merged as `0de27ca`. |
| F3 Frame Selection | Done in PR #150; concurrent PR #164 closed as redundant. |
| F4 toolbar, F5 welcome, F6 help, F7 editor preferences, F8 diagnostic gutter, F9 quick open, F10 menu extras, F11 path display, F12 outline virtualization | Existing D2, D4, I9, editor-conveniences, I4, C10, I6 and B5. |
| V4 axes default, V7 appearance, V8 shading | Existing E1, E2 and E3. |
| V5 gutter and wrapping | Existing I6 and editor-conveniences. |
| V6 console severity color | New J18; PR #170, merged as `20d5012`. |
| U1 hover readout | Existing F8. |
| U3 instrument discoverability | Existing D2. |
| U4 split status | Existing D7. |
| U5 caliper delta, U7 image export, U8 measurement | Existing F5, C2 and F5. |
| D1-D12 novel ideas | Existing F1-F12. |

## K. Fifth audit additions (2026-12-01)

A fifth independent read of the same `8c3ea92` baseline, completed after the
four audits above. It confirms A-J and adds the findings below, which were not
already recorded. Overlaps are named rather than repeated.

### K1. P3: read-only properties still enable the numeric field

Evidence: `ScadrettoDocument.showProperty` sets `inspection.writable =
!isComposing` regardless of `plan.dragBlocker` or the plan's read-only reason.
The user can type a value into a dependency-file or unverified binding and
only then be told the edit is not allowed.

Impact: a confusing dead end for a read-only target; the plan asks for the
reason up front. J10 asks disabled controls to explain themselves; this entry
is the preceding case where the control is wrongly enabled.

Proposal: disable the field and show the plan's reason whenever no numeric
fallback is legal (dependency target, unverified binding, computed vector),
while keeping it enabled for legal numeric fallbacks such as pitch at
iteration zero.

Acceptance: a read-only target shows its reason before typing; a legal numeric
fallback still commits one undoable edit.

### K2. P3: Save As to an existing destination reports a spurious conflict

Evidence: `DiskBaseline.allowsWrite` returns `disk == .missing` when there is
no acknowledged baseline, so `writeSafely` throws
`DocumentSaveError.changedOnDisk` for a plain existing destination.

Impact: the user is told another application changed the file when the real
condition is a first-time Save As to an existing name. AppKit's normal
overwrite flow is bypassed.

Proposal: distinguish "destination exists" from "the file changed on disk" and
let AppKit present the standard overwrite prompt, or add an explicit
overwrite confirmation bound to the destination's current bytes.

Acceptance: Save As to an existing name asks to overwrite or replace without
claiming an external change; a genuine external change during a save still
raises the conflict flow.

### K3. P3: a keystroke with no affected ranges is swallowed silently

Evidence: `ScadrettoDocument.changeText` returns early when `ranges` is empty,
and `textView(_:shouldChangeTextInRanges:replacementStrings:)` has already
told AppKit not to change the text. The editor keeps its old contents with no
message.

Impact: a rare editing action appears to do nothing, with no error to diagnose.

Proposal: apply a no-op and report, or forward the change when the document
cannot represent it, so the editor and the document never disagree silently.

Acceptance: an empty affected-range change either reaches the document or
produces a visible, actionable message; ordinary typing is unaffected.

### K4. P3: `SourceBuffer.sha256` rehashes the whole file on every call

Evidence: `sha256` is a computed property over `bytes`. It is called by
`SourceSnapshot.span(for:)`, `PropertyBinding.authoringSpan`,
`ScalarLiteral.init` and `EngineRequest.make`, so a property refresh or a
request can hash the file more than once.

Impact: small next to the old boundary rebuild, but it is pure repeated work
on large files and the digest is fixed for the buffer's lifetime.

Proposal: store the digest once at initialization, or cache it in a box keyed
by the bytes. Keep `SourceBuffer` equatable on bytes.

Acceptance: repeated digest calls on the same buffer are O(1); the worker's
source digest still matches the exact bytes.

### K5. P3: `SourceDocument.isEdited` compares the whole file

Evidence: `isEdited` compares `buffer.bytes != savedBytes`, a full `Data`
comparison, and `NSDocument.isDocumentEdited` is queried frequently by AppKit.

Impact: a large document pays a full memcmp on each edited-state query.

Proposal: track a dirty flag in `SourceDocument`, set on `apply`/`reload` and
cleared on `acknowledgeSaved`, or compare stored digests.

Acceptance: edited-state queries are O(1); external-change and autosave flows
still see the same edited state.

### K6. P2: parameter scrubbing from the source

Hover a numeric literal, press a shortcut, and scroll or use a small slider to
change it. The constellation shows every affected instance live and releasing
the gesture commits one verified patch. This is the direct, one-parameter form
of F3 and reuses the existing handle, constellation and planning paths.

Acceptance: scrubbing previews the same affected set as a drag; Escape or a
zero delta leaves bytes and undo untouched; the committed value round-trips
through save and reopen.

Status: PR #168 scrubs any numeric literal with Command-drag through the
transaction path, with one undo step and no step for a motionless click (an
empty `NSUndoManager` group still counts as an undo item, so the group opens
lazily). The constellation preview during a scrub and Escape-to-cancel
remain; see L13.

### K7. P3: scratch expression pane

A small pane that evaluates an expression against the current document and
prints the value, so a user can try a formula before writing it into the
source. It must not become a second source of truth.

Acceptance: the pane reads the current bindings, never mutates the document,
and is unavailable while the worker is unavailable without blocking editing.

### K8. P3: auto-name anonymous arguments

When a call has anonymous numeric arguments, suggest a name from the formal
and offer to introduce a named assignment at a verified boundary. This makes
the later visual edit and the inspector scope easier to read.

Acceptance: the inserted assignment is one undoable edit, the call still
evaluates to the same value, and the user can decline without a byte change.

## Fifth-audit consolidation map

The fifth audit's `tmp.md` was a working document; its findings are accounted
for here without duplicating active entries.

| Original IDs | Disposition |
|---|---|
| B1 | Completed by PR #162. |
| B2 | New K3. |
| B3, P1, P2 | Completed by PR #161; the remaining syntax paint and incremental parse stay in B1 and PR #152. |
| B4 | Existing A2 and the error-scene outline note. |
| B5 | New K1; adjacent J10. |
| B6 | New K2. |
| B7 | Existing D7 and J9. |
| P3 | Existing B1 and PR #152. |
| P4 | New K4. |
| P5 | New K5. |
| P6 | Existing J6 and B5. |
| P7 | Existing B2. |
| F1 | Completed by PR #143. |
| F2 | Existing D4. |
| F3 | Completed by PR #165. |
| F4 | Existing F5. |
| F5 | Existing editor conveniences and C11. |
| F6 | Existing C10. |
| F7 | Existing D5. |
| F8 | Existing F6. |
| F9 | Existing E1 and E2. |
| F10 | Existing C4, C5 and C6. |
| Visual findings | Existing D1, D2, D7, J9 and E1-E5. |
| Novel ideas | Existing F1-F12; new K6-K8. |

## L. Sixth audit additions (2026-11-30)

A sixth review of the `8c3ea92` baseline, by Opus 5.5 in a private worktree,
continued against later main revisions while its PRs were written. The entries
below were not already recorded; overlaps are named rather than repeated.

### L1. P1: UI tests that click projected model points fail on main

Evidence: `selectThirdBore` requires a 608 x 638 point viewport
(`plateViewportSize` in `Tests/UITests/ScadrettoUITests.swift`). Since the
toolbar (PR #142), the default 1120 x 690 window leaves 608 x 670, so every
bore-clicking test stops at that precondition. Measured on `b77ff0b` with
`testConstellationFollowsTheSharedPitchWithoutWritingSource`.

Impact: the diameter, pitch, constellation and comparison UI tests, the M3 and
M4 acceptance walkthrough, cannot run on main.

Proposal: merge PR #146, whose fixed test layout (1120 x 658 content points)
restores 608 x 638 (`testViewportDragAndSaveFiveBores` passes with it), or
re-derive the points for 608 x 670 from the plate mesh and camera math. Longer
term, let tests ask the app to project a named instance instead of hard-coding
pixels.

Acceptance: the bore-clicking UI tests pass on main.

Status: PR #146 was merged on 2026-12-18. The bore-clicking UI tests have not
been rerun with its fixed layout yet.

### L2. P2: an inspector refresh can overwrite a value being typed

Evidence: `DiameterInspector.show(_:)` always assigns `field.stringValue` and
`field.isEnabled` (`App/PreviewSidebar.swift`), and `refreshInspector()` runs on
every preview update and presentation change (resize, backing-scale change,
dependency-triggered evaluation).

Impact: a partly typed value can be replaced, or the field disabled mid-edit.

Proposal: while the field editor is active and the selection and property are
unchanged, keep the typed text and refresh only the other labels.

Acceptance: a dependency change while typing in the field keeps the text; Enter
still commits against the current scene.

### L3. P2: a slow model never finishes while the user types

Evidence: the debounce is a fixed 150 ms (`DocumentPreview.swift`), and
`EngineClient.enqueue` stops a document's running worker for every new
request.

Impact: a model that needs two seconds shows no new preview until the user
stops typing for two seconds.

Proposal: adapt the debounce to recent worker times, for example
`clamp(0.5 x last worker time, 150 ms, 1 s)`, or let a nearly finished job
complete when the edit touched only whitespace or comments.

Acceptance: typing in a two-second model shows intermediate previews at
natural pauses; the plate keeps its current commit-to-frame latency.

### L4. P2: one syntax error underlines a whole recovered region

Evidence: `SyntaxParser.collect` records each Tree-sitter ERROR node's full
range. `cylinder(d = d, h = ;` inside a module underlines the module and the
statement after it (same on main and branches).

Impact: the underline hides where the problem is.

Proposal: underline the MISSING node or the first error token and show the
recovered range, if at all, as a faint background.

Acceptance: a missing expression underlines only its position; the error
count, Next Syntax Error (PR #173) and the prefix anchors' rejection of
erroneous statements are unchanged.

### L5. P2: the worker memory budget is fixed at 768 MB

Evidence: `EngineWorkerLimits` defaults to 768 MB. A union of 400 `$fn = 96`
spheres stopped with "The preview exceeded its memory budget at 773 MB" on a
36 GB M4 Max.

Proposal: add the budget to Settings beside the time limit, default to a share
of physical memory, and name the setting in the failure message.

Acceptance: a heavy model previews after raising the budget; the default still
protects small machines.

### L6. P3: the axes draw through the model and far past it

Evidence: the axes use the always-pass depth state and are 1.25 x the scene
radius long (`ViewportView.swift`); on the hundred-cutter plate the Z axis
leaves the viewport and the X axis draws over the plate's edge.

Proposal: depth-test the axes or draw their hidden part faint, and rely on the
orientation gizmo (PR #150) for orientation.

Acceptance: axes read as part of the scene; the gizmo still shows orientation.

### L7. P3: no current-line highlight

Proposal: tint the caret's line subtly and emphasize its number in the ruler,
skipping the tint while text is composed.

Acceptance: the highlight follows the caret in every window of a document and
never changes the text storage.

### L8. P2: export formats beyond binary STL

Evidence: File > Export STL (PR #143) is the only export.

Proposal: add ASCII STL, OBJ, OFF and 3MF (a minimal stored ZIP with
`unit="millimeter"`) behind the same accepted-mesh guard, with pure writers
and round-trip tests.

Acceptance: each format reparses to the accepted triangle count; a stale or
failed preview disables every format.

### L9. P3: show cutters (X-ray)

Proposal: a View toggle that draws every subtracted operand as the
translucent ghost, like OpenSCAD's `#`, reusing `ViewportGhost` (which now
keeps mirrored operands outward, PR #156) and its 600,000-index budget.

Acceptance: the plate shows four bores' cutters; the toggle never changes
source bytes.

### L10. P3: section plane

Proposal: an axis-aligned clipping plane with a capped cut face and a draggable
position, off by default, ignored by picking.

Acceptance: sectioning the plate through a bore shows the bore wall; picking
and handles still use the full mesh.

### L11. P3: compare with disk as a diff

Evidence: Compare in the external-change flow shows the disk version as plain
text (`showDiskVersion`). D5 covers diffs for visual edits; this is the
external-change case.

Proposal: show a colored line diff of the local text against the disk bytes,
with the existing Keep Editing and Reload actions.

Acceptance: a one-line external change shows as one changed line; invalid
UTF-8 on disk is reported as today.

### L12. P3: inline cancel and elapsed time for long evaluations

Proposal: after one second of evaluation, show the elapsed time and a Cancel
button in the viewport status; Model > Cancel Evaluation stays.

Acceptance: a `fib(28)` model shows a running time and cancels from the
status; quick evaluations never show the button.

### L13. P3: scrub refinements

Evidence: PR #168 commits through the transaction path and previews after
pauses, but has no Escape and does not show the constellation while dragging.

Proposal: Escape restores the original literal and leaves no undo step; while
scrubbing a literal the inspector also shows, light the constellation.

Acceptance: Escape mid-scrub leaves bytes and undo untouched; the affected
instances light while scrubbing a shared parameter.

### L14. P3: restore each window's camera

Proposal: encode the camera in window restoration
(`encodeRestorableState`) and restore it only when the document's digest
matches. F6's bookmarks can share the same value type.

Acceptance: relaunching with restoration on returns each window to its view.

### L15. P2: view toggles leak between UI-test runs

Evidence: `ScadrettoResetPreviewSettings` resets library roots, the time
limit and 3D mouse settings (and the window layout with PR #146), but not
`showsEdges`, `showsAxes`, `swapsOrbitAndPan` or `dragSnapIncrement`. During
this audit `showsEdges = 1` was left in the shared `ch.lkmc.Scadretto` domain,
and every later launch drew edges.

Proposal: reset the view defaults in the same path, or run UI tests in an
argument-only defaults domain.

Acceptance: two consecutive UI runs start from the same viewport state whatever
the first one toggled.

### L16. P3: UI tests are fragile on a shared desktop

Evidence: several UI tests failed at different steps on both main and branches
(Close disabled after focus loss, a dropped Command-A, a synthesized Option
hover) while other sessions' windows were on screen, as the xcresult screen
recordings show. Reruns passed.

Proposal: run the UI plan in a dedicated login session or VM, activate the app
before every menu interaction, and prefer XCUITest input over HID-level
`CGEvent` posting.

Acceptance: the UI plan passes three consecutive times in a dedicated session.

### L17. P3: CI rebuilds the pinned engine for every PR

Evidence: every CI run builds the reference and worker from source (the engine
job takes about 27 minutes); with one CI run in progress at a time, about 20
runs were queued for hours during this audit.

Proposal: cache the engine products with `actions/cache` keyed on the
`Scripts/build-engine` fingerprint inputs (locks, patches, scripts and Xcode
version), and keep a scheduled full rebuild.

Acceptance: a PR that touches no engine input finishes CI in minutes; a pin or
patch change still rebuilds and verifies.

### L18. P3: code-quality follow-ups

- Rename `DiameterInspector` and `DiameterInspection`, which now inspect every
  property.
- Split `ScadrettoDocument.swift` (about 1,600 lines of disk conflicts, undo,
  inspector presentation and property editing) into a disk-conflict
  coordinator and an inspector controller.
- Centralize the defaults keys spread over the app (`showsEdges`, `showsAxes`,
  `swapsOrbitAndPan`, `dragSnapIncrement`).
- Fix the `#ImplicitStrongCapture` warning in `ScadrettoDocument.swift`, in
  `relinquishPresentedItem(toWriter:)`'s nested `[weak self]` closure.

Acceptance: behavior unchanged; the build has no warnings in app code.

### L19. P3: the outline still greys on every keystroke

Evidence: PR #176 delays only the viewport dim. `PreviewSidebar.setCurrent(false)`
still disables, and so greys, the outline for every evaluation.

Proposal: keep the logical `current` block but delay the visual disable by the
same 300 ms, or block selection with `outlineView(_:shouldSelectItem:)` instead
of disabling the view.

Acceptance: quick evaluations leave the outline's appearance unchanged, and a
row click on a stale scene still cannot select.

### L20. P3: smaller delights

- An on-brand evaluation indicator: a small cup that fills while the worker
  runs and steams when the preview is ready.
- A turntable presentation mode for screenshots, off under Reduce Motion.
- Friendly explanations for common OpenSCAD warnings (unknown variable,
  undefined operation) with a suggested fix next to the console line.
- Deferred review nit from PR #169: `largeSource(lines:)` in the UI tests emits
  `lines + 1` lines; put the seed assignment on the header line.

## Sixth-audit consolidation map

The sixth audit's `tmp.md` was a working file outside Git; this table accounts
for each of its IDs.

| Original IDs | Disposition |
|---|---|
| B1 windows on one frame, V2 cramped layout | PR #146; existing D1. |
| B2 Open Recent | Existing C12 and J12 (PRs #157, #159). |
| B3 app icon | Completed by PR #140. |
| B4 inspector overwrite | New L2. |
| B5 stale dim per keystroke | PR #176; outline remainder in new L19. |
| B6 worker log alert | PR #175; existing I4. |
| B7 status bar, F8 dimensions | PR #173; existing D7 and J9. |
| B8 dark viewport in light mode | Existing E1; PR #156 keeps it dark, PR #153 differs. |
| B9 axes through the model | New L6. |
| P1 full-document repaint | PR #169; existing B1. |
| P2 per-keystroke whole-text work | Completed by PR #161. |
| P3 ghost on the main thread | Existing B3. |
| P4 slow models while typing | New L3. |
| P5 small hot-path allocations | Outline cell reuse in PR #172; existing B4 and A4. |
| P6 fresh worker per evaluation | Existing B6. |
| F1 export | Binary STL completed by PR #143; other formats new L8. |
| F2 Frame Selection and pane toggles | Completed by PR #150; toggles in existing J7. |
| F3 keyboard navigation | PR #174; existing J7. |
| F4 editor essentials | PR #163; existing C1 and C9. |
| F5 editor font size | PR #149 (open). |
| F6 inline diagnostics | Existing I4. |
| F7 Customizer panel | Existing F3, now with the Customizer slice. |
| F9 smaller gaps | Help links in existing I9; image export C2; X-ray L9; measure F5; section L10; completion I2; disk diff L11; inline cancel L12; camera restore L14; Rename and Move To with J8's Duplicate. |
| V1 toolbar | Completed by PR #142. |
| V3 flat, aliased rendering | PR #156; existing E2. |
| V4 grid and triad | PR #160 (grid, open) and PR #150 (gizmo). |
| V5 outline symbols, V6 console severity | PR #172; existing J18. |
| V7 sidebar organization | Existing I6. |
| V8 syntax colors | PR #158; existing E4. |
| V9 current line | New L7. |
| V10 empty state | Completed by PR #139. |
| V11 camera animation | Existing E5. |
| N1 number scrubbing | PR #168; existing K6, refinements in new L13. |
| N2 espresso indicator, N5 turntable, N6 friendly diagnostics | New L20. |
| N3 revision filmstrip, N4 value tooltips | Existing F4, F7 and F8. |
| G1-G4, G6 code quality | New L18; palette consolidation in existing E1. |
| G5 CI engine cache | New L17. |
| Found while implementing | Bore UI tests on main (L1), memory budget (L5), view-toggle leak (L15), shared-desktop fragility (L16), broad error underline (L4); mirrored ghost winding and MSAA facing dots fixed in PR #156. |

## H. Recommended implementation sequence

0. Rerun the bore-clicking UI tests with PR #146's fixed layout to close L1.
   The sixth audit's open PRs were merged or closed on 2026-12-18 (see
   "Completed in these audits").
1. I1/I2/I4: close conflict presentation, completion and diagnostic/failure
   recovery before adding more surface area.
2. I3/I6/C1/C8/C9/C10: improve formatting, adaptive layout, scrolling and the
   remaining editor commands while preserving byte fidelity and IME behavior.
3. A1/A3/B1/G1: measure and bound large-source behavior, descendant cleanup and
   main-thread syntax painting.
4. B2/B3/B4/B5/G1: profile large meshes, ghosts, overlays and outlines, then
   optimize the measured bottlenecks before adding caches.
5. E1/E2/I7: improve appearance, depth cues and dependency navigation while
   protecting frame pacing.
6. J1/J3/J4/J5/J6: close the fourth audit's correctness and inspector-state
   findings, which are small and self-contained. K1-K5 are small correctness
   and per-refresh wins that can land in the same pass.
7. C4/C5/C6, I5/I8/I9, K6-K8 and the remaining P3 ideas: pursue as separately
   designed projects.

Keep each implementation in a focused pull request with regression coverage.
Do not fold larger items into an unfocused overhaul.
