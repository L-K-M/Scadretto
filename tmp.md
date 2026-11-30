# Scadretto design review and improvement backlog

Written 2026-11-30 against `origin/main` at `8c3ea92` in the `unusual-puma`
worktree, on macOS 27.2 / Xcode 27.2 / Swift 6.4.2, Apple silicon.

This document is the raw review from Step 1. It is deliberately complete: the
consolidated, deduplicated version lives in `ANALYSIS.md` after implementation.

## Method and scope

Read the full application and package sources (about 19.5k lines of Swift plus
the worker protocol and patches), the implementation plan, the verification
guide, the decision records and the benchmark report. Built the Debug app with
`Scripts/build.sh --debug` (passed) and ran
`swift test --package-path Packages/ScadrettoKit` (passed). Did not run the
native UI test plan or the distribution gate in this pass; those are called out
as unverified where relevant.

The review is grouped by impact. Every finding names the file and line that
carries the evidence. Severity is about user-visible impact, not code churn.

## What is already strong

- The source-edit core is unusually careful: raw-byte preservation, BOM and
  line-ending handling, checked transactions, stale-revision rejection, and
  inverse edits for undo (`ScadrettoCore/SourceBuffer.swift`,
  `ExplicitSourceEdit.swift`, `ScalarLiteral.swift`).
- The worker protocol is versioned, identity-bound, and defensively decoded
  with byte caps, `O_NOFOLLOW`, matrix and bounds validation
  (`EngineResultDecoder.swift`). This is stronger than most native apps.
- The visual-edit planner is honest about what it cannot verify: `dragBlocker`,
  `impactComplete`, `opaqueFrame`, iteration zero, and shared paths all degrade
  to numeric entry with an explanation instead of a wrong drag.
- The constellation, caliper and comparison cut are distinctive, well-instrumented
  instruments, and the comparison cut is a real section view rather than a gimmick.
- Performance work was measured, not guessed: the M4 benchmark report shows the
  plate at p95 244 ms commit-to-frame and 16.7 ms orbit frames on an M4 Max.

## A. Correctness and robustness

### A1. The inspector can re-enable its property popup while editing is disabled
- Evidence: `App/PreviewSidebar.swift:406` sets `choices.isEnabled = true`
  unconditionally in `DiameterInspector.show`, while the field is gated by
  `inspection.writable` at line 419. `disableEditing()` (line ~430) is therefore
  undone on the next `show` even when the scene is stale or the document is
  composing.
- Impact: a user can open the property popup and switch the targeted property
  while the inspector is supposed to be read-only; the field then shows a value
  that may not correspond to the chosen property until the next refresh.
- Fix: set `choices.isEnabled = inspection.writable` (or add an explicit
  `enabled` field to `DiameterInspection`). Low risk.

### A2. Invalid UTF-8 in the disk-version viewer is silently replaced
- Evidence: `App/ScadrettoDocument.swift:1310` falls back to
  `String(decoding: bytes, as: UTF8.self)`, which inserts U+FFFD, after the rest
  of the app refuses invalid UTF-8 and reports the first bad byte.
- Impact: the "Compare" disk viewer can show text that was never in the file,
  which is misleading exactly when the user is deciding whether to overwrite it.
- Fix: show the same first-invalid-byte message the open path uses, or display
  the bytes as hex. Low risk.

### A3. The console link table is rebuilt without a generation guard
- Evidence: `App/PreviewSidebar.swift` `show(result:)` replaces `messages` and
  calls `rebuildConsole`; `textView(_:clickedOnLink:)` indexes `messages` by the
  link's `NSNumber`. If a click is delivered after a newer result has replaced
  `messages`, the index can address a different row or fall outside the array.
- Impact: a stale click can reveal the wrong source span. The guard
  `messages.indices.contains(number.intValue)` prevents a crash, so this is a
  correctness nit rather than a crash.
- Fix: store the file/span in the link's `NSNumber` userInfo or use a click
  typedef that captures the row identity, and re-validate against the current
  result. Low risk.

### A4. `line(of:)` scans the whole prefix on every inspector refresh
- Evidence: `App/ScadrettoDocument.swift:851` counts newlines in
  `bytes.prefix(offset)` each time the inspector shows a binding.
- Impact: selecting features in a large file does O(file) work on the main
  thread per refresh. Small next to the parse, but unnecessary.
- Fix: ask `SourceBuffer` for a line index (it already stores `lineEnds`), or
  cache the line number with the plan. Low risk.

### A5. `showProperty` can leave a disabled-looking field enabled
- Evidence: `App/ScadrettoDocument.swift` `showProperty` returns early with
  `inspection.detail = "Waiting for this preview to appear."` before setting
  `inspection.writable`, so the struct default `false` applies. The
  `propertiesOmitted` branch sets `inspection.value` but not `writable`.
- Impact: currently benign because both paths leave the field disabled, but the
  invariant is implicit. A future branch that sets `value` without `writable`
  will show an editable field with no `activeEdit`, and `submitProperty` will
  silently do nothing.
- Fix: set `inspection.writable` explicitly on every branch, or make the
  inspector derive editability from `inspection.value != nil && activeEdit != nil`.
  Low risk.

### A6. Error scenes still populate the instance outline
- Evidence: `App/PreviewWorkspace.swift:181` calls `sidebar.show(result:...)`
  for every outcome, including `.modelError` and `.unsupportedDimension`, then
  sets `self.result = nil` and disables editing. The outline is enabled again by
  `PreviewSidebar.show` (`setCurrent(true)`).
- Impact: after a model error the outline shows instances from a scene that the
  document no longer accepts; selecting one does nothing because
  `refreshInspector` bails on `workspace.result == nil`. The UI appears interactive
  but is inert.
- Fix: for error outcomes, clear the outline or mark it as a pre-error snapshot
  and disable selection. Low risk.

### A7. `WorkerProcess` has a narrow stop-request window
- Evidence: `Packages/.../WorkerProcess.swift` `run` checks `stopReason` at the
  top, then sets `live = true` after `process.run()`. `requestStop` returns
  early when `live` is false, so a stop requested in that window is recorded but
  not acted on until the process exits naturally.
- Impact: a cancellation issued immediately at worker start can be ignored for
  the length of the evaluation. Hard to hit in the app because `requestStop` is
  only called on an active worker, but it is a real race in the type.
- Fix: after `live = true`, re-check `stopReason` and call `requestStop` again.
  Low risk.

### A8. `DependencyWatch.isCurrent()` refreshes watches on every poll
- Evidence: `Packages/.../DependencyWatch.swift` `isCurrent()` calls
  `refreshWatches()`, which stats every path and can start new `dispatch` sources.
  `DocumentPreview.dependencyChanged` calls it after an 80 ms debounce, and
  `begin` calls it once per accepted result.
- Impact: correct but heavier than needed; a large include tree causes repeated
  `stat` and source setup. Not a correctness bug.
- Fix: separate "refresh directory watches" from "verify content"; only refresh
  on a directory notification. Medium value.

## B. Performance and responsiveness

### B1. Ghost meshes are merged on the main thread
- Evidence: `App/PreviewWorkspace.swift:296` `updateGhost` calls
  `geometry?.ghost(for:)`; `DocumentPreview.swift` `PreviewGeometry.ghost` calls
  `ViewportGhost.init`, which copies up to `defaultLimit = 600_000` positions and
  indices. `showGhost` is called from `ScadrettoDocument.showProperty` and from
  `PreviewWorkspace.update` on the main actor.
- Impact: selecting a feature shared by many detailed cutters (the documented
  stress case is 100 cutters at `$fn = 64`) can copy tens of megabytes on the main
  thread, producing a visible stall exactly when the user clicks the model.
- Fix: build the ghost mesh off the main actor (the geometry is immutable and
  `Sendable`), or cache ghosts by affected-instance set and triangle budget.
  Medium risk; the fixture and benchmark exist to verify.

### B2. The handle overlay is re-uploaded every frame
- Evidence: `Packages/.../ViewportView.swift:1131` converts the `[ViewportVertex]`
  overlay to a new `MTLBuffer` inside `draw`, every frame, whenever a handle or
  guides are visible. `guideLimit = 256` in `ScadrettoDocument` and each diameter
  guide emits two 32-segment rings plus four lines, so a 256-instance shared
  diameter produces roughly 35k vertices (about 840 KB) allocated per frame.
- Impact: dragging a shared diameter across many instances can stutter even
  though the mesh itself is static. The M4 benchmark used the five-bore plate, so
  this path was not measured.
- Fix: cache the overlay buffer per (handle id, guide set, drag value bucket) or
  build the ring/guide geometry once and only update the dynamic tip. Medium risk.

### B3. Every commit re-compares the whole document text
- Evidence: `App/SourceWindowController.swift:223` calls
  `editor.string.utf16.elementsEqual(snapshot.buffer.displayText.utf16)` and then
  `TextDelta.between`, both O(n) in UTF-16 code units, on every committed
  keystroke. `paint` (line 555) then walks every syntax range and removes or adds
  temporary attributes over the whole character range.
- Impact: for small files this is negligible (the M4 typing benchmark measured
  p95 0.7 ms on the plate). For a multi-megabyte handwritten file it is a
  per-keystroke O(n) scan and attribute pass on the main thread, which is the
  classic source of typing stutter.
- Fix: compare revisions and skip the text update when the revision is unchanged;
  make `TextDelta.between` early-out on the common case; consider incremental
  temporary-attribute updates. Higher risk, needs a large-file benchmark.

### B4. Syntax parsing is whole-document on every commit
- Evidence: `App/SourceWindowController.swift` `scheduleSyntax` cancels and
  re-parses the entire buffer with Tree-sitter on every commit. The parser is
  reused, but `ts_parser_parse_string` is called with the full string and no
  old tree.
- Impact: off the main thread, so typing is not blocked, but CPU and energy use
  grow with file size, and the syntax snapshot that the planner depends on may
  lag on a large file.
- Fix: use Tree-sitter's incremental parse with an edited old tree, or debounce
  parsing during fast typing. Medium risk; the planner's correctness depends on
  the snapshot revision, so any change must preserve the stale-rejection rule.

### B5. The status line is computed from the whole prefix per refresh
- Evidence: see A4.
- Impact: minor.

## C. Editor and macOS integration

### C1. No toolbar
- Evidence: `App/ScadrettoApp.swift:75` builds only a menu; `SourceWindowController`
  creates a plain `NSWindow` with no `NSToolbar`.
- Impact: a high-value macOS document app normally exposes Save, New, Open, the
  preview state, and the view toggles in a toolbar. Their absence makes the window
  feel like a sample and costs a trip to the menu for the most common commands.
- Fix: add an `NSToolbar` with New/Open/Save, a flexible space, the preview status,
  and the Show Edges/Axes/Orthographic/Grid toggles. Validate items through the
  responder chain. Medium risk (toolbar + NSDocument + multiple windows).

### C2. No line wrapping, go-to-line, or font size control
- Evidence: `App/SourceWindowController.swift` `configureEditor` fixes a
  monospaced 14 pt font and horizontal scrolling; the View menu
  (`App/ScadrettoApp.swift:126`) has no editor display commands.
- Impact: long `.scad` lines force horizontal scrolling; navigating a large file
  is menu-and-mouse only; users cannot match the editor to their display or
  preference.
- Fix: add View → Wrap Lines, Edit → Go to Line (⌘L), and a Settings editor
  font-size row. Low to medium risk.

### C3. No Reveal in Finder or Copy Path
- Evidence: the File menu (`App/ScadrettoApp.swift:86`) has New, Open, New Window,
  Close, Save, Save As, Revert.
- Impact: a document editor should let the user find the file it is editing.
- Fix: add File → Reveal in Finder and File → Copy Path, enabled only when
  `fileURL != nil`. Trivial.

### C4. No line-level editing commands
- Evidence: the Edit menu has Undo/Redo, Cut/Copy/Paste, Select All, Find. There
  is no Duplicate Line, Delete Line, Move Line Up/Down, or Indent/Unindent.
- Impact: common editor operations are missing; users must select and edit
  manually.
- Fix: add the standard line commands to the `NSTextView` delegate path. Medium
  risk because `changeText` must keep one undo entry per command.

### C5. No auto-indent or bracket closing
- Evidence: `textView(shouldChangeTextInRanges:replacementStrings:)` forwards the
  replacement to the document without adjusting indentation.
- Impact: writing nested `for`/`if`/`module` blocks is slower and error-prone.
- Fix: on a newline, copy the previous line's indentation; optionally close
  `{}`, `[]`, `()`. Medium risk; must not fight the verified-edit planner.

### C6. No source symbol navigator
- Evidence: the sidebar outline (`PreviewSidebar`) is built from executed
  instances, not from source declarations. Tree-sitter already collects
  `moduleNames` and calls (`SyntaxParser`).
- Impact: in a long file the user cannot jump to a module or function
  definition; the executed outline answers a different question.
- Fix: add a source symbol navigator (modules, functions, assignments) using the
  existing syntax snapshot. Medium value, medium risk.

### C7. No multi-cursor, code folding, or minimap
- Evidence: the editor is a plain `NSTextView` adapter.
- Impact: expected in a modern editor, but each is a substantial project. Listed
  as backlog, not as a near-term entry.

### C8. No command palette
- Evidence: commands are reachable only through menus and a few key equivalents.
- Impact: keyboard-first users must memorize menus; a ⌘⇧P palette is now table
  stakes for a "high-value" macOS app.
- Fix: add a palette over `NSApp.mainMenu` actions. Medium risk.

### C9. No welcome / open-window state
- Evidence: `applicationOpenUntitledFile` creates an empty document; there is no
  welcome window, recent-example shortcut, or template chooser.
- Impact: first launch is a blank editor. The bundled example is one menu item
  away.
- Fix: a small welcome window or a New Document template picker. Medium value.

### C10. No printing or PDF export of source
- Evidence: no print action in the menu.
- Impact: minor for a CAD tool, but source printout is occasionally useful.

## D. Viewport visual quality

### D1. The viewport does not follow the system appearance
- Evidence: `ViewportView.swift:209` hard-codes a dark clear color
  (0.15, 0.16, 0.19), `ViewportRenderer.draw` hard-codes the warm base color at
  line 1058, and the overlay colors are hard-coded dark plates
  (`ConstellationOverlay.swift:104-107`, `ComparisonCutOverlay.swift:29-31`,
  `CaliperOverlay.swift`). The editor and sidebar use system colors, so in Light
  Mode the window is split between a light chrome and a dark viewport.
- Impact: the app looks unfinished in Light Mode and ignores the user's
  appearance setting.
- Fix: add an appearance setting (Automatic / Dark / Light) or observe
  `NSApp.effectiveAppearance`; drive the clear color, base color, grid and
  overlay plates from it. Medium risk, high visual payoff.

### D2. No ground plane or grid
- Evidence: the renderer draws the mesh, optional axes, ghost and handle overlays;
  there is no grid (`ViewportRenderer.draw`).
- Impact: orientation and scale are hard to judge, especially in orthographic and
  top views. A subtle grid is the single cheapest visual upgrade for a CAD
  viewport.
- Fix: add a `showsGrid` toggle and a grid vertex buffer on the ground plane,
  sized to the scene bounds and drawn with the line pipeline. Low to medium risk.

### D3. No framing or focus for the selected instance
- Evidence: View → Frame Model frames the whole scene; there is no per-instance
  frame command, even though `PreviewGeometry.extents` already computes world
  bounds per instance.
- Impact: after selecting a small feature in a large model the user must orbit and
  zoom by hand.
- Fix: add Model → Focus Selection, using the selected instance's extents. Low
  risk, high daily value.

### D4. The status line is thin
- Evidence: `PreviewWorkspace` shows triangle count and a warning, and
  `SourceWindowController` shows "UTF-8" or a syntax-error count. Bounds, part
  count, evaluation time and camera mode are not shown.
- Impact: the user must open the worker log or infer scale from the grid.
- Fix: add a readable status readout (bounds, triangles, evaluation time, snap,
  projection). Low risk.

### D5. Shading is flat and single-light
- Evidence: `ScadrettoShaders.metal` computes a hemisphere ambient plus one
  diffuse term; there is no specular, no ambient occlusion, no shadow, and no
  face-color support even though OpenSCAD `color()` is evaluated.
- Impact: the model reads as a prototype renderer rather than a polished CAD
  view. This is a deliberate first-release scope choice, but a specular term and
  a second fill light are cheap.
- Fix: add a Blinn-Phong specular term and a dim opposite fill; consider honoring
  per-face color from the worker later. Medium risk.

### D6. No model export
- Evidence: the app can display geometry but has no Save Image, Export PNG, or
  Export STL action; the worker protocol carries meshes but the app never writes
  them out.
- Impact: a user cannot take a picture of the model or hand it to another tool.
- Fix: add Export Image (render the current scene to an offscreen texture) as a
  first step; STL export would need a worker or a mesh writer. Medium risk.

### D7. Overlays are hard-coded to one accent language
- Evidence: brass/mint/ink are repeated as literals in three overlay files.
- Impact: theming (D1) and future modes require touching every file. Consolidate
  the palette into one type. Low risk, good hygiene.

## E. Missing features (shovel-ready)

### E1. Parameter overview panel
The worker already traces named parameters and module arguments, and
`PropertyChoice` can edit them. A panel listing every parameter and argument in
the document, with its evaluated value and the number of affected instances,
would turn the inspector from a one-property tool into a design-review tool.
Acceptance: open the plate, see `hole_d`, `count`, and the bore arguments; edit
one and watch the model and the outline update.

### E2. Measurement tool
The picker already returns a world-space hit point. A click-click measure mode
that shows a caliper and the distance (and optionally the vector) between two
surfaces would be genuinely useful and matches the existing instrument language.
Acceptance: click two points on the plate, see a dimension line and a value;
Escape cancels.

### E3. Camera bookmarks
`ViewportCamera` is a value type; saving and restoring a handful of poses is
trivial. The 3D mouse already has a Menu button that returns to the opening view,
which is a one-slot version of this.
Acceptance: bookmark the current view, orbit away, restore from the menu.

### E4. Binding trace view
The engine's `chain` and `inputs` are already decoded. A read-only tree that shows
how the selected value was produced (`d ← hole_d ← argument ← literal`) would
make the "why can't I drag this?" cases legible instead of a one-line message.
Acceptance: select a computed value and see every step with its source span.

### E5. Hover dimension readout
Hovering a surface could show its diameter or the local point in a tooltip, using
the existing picker. This is a small delight that fits the caliper theme.

### E6. Revision timeline
The comparison cut scrubs one edit. A strip of recent revisions with a scrubber
would generalize it. This is a larger project because the app keeps only one
last-good result; it would need a small history of accepted results.

### E7. Export image
See D6.

### E8. Focus selection
See D3.

### E9. Source symbol navigator
See C6.

### E10. Command palette
See C8.

## F. Delightful / novel ideas

### F1. "Explain this value" panel
Combine E4 with a plain-language sentence: "This bore is 8 mm because `hole_d` is
8, set on line 12, and this instance is iteration 2 of the `for` loop." The data
is already present; the delight is in the prose.

### F2. Blueprint mode
A viewport mode that draws the mesh as edges over a grid with a paper-like
background and hides the ghost. Cheap once D2 and D1 exist, and it makes the app
feel like a real drafting tool.

### F3. Snap readout with haptics
Drag snap already performs `NSHapticFeedbackManager.alignment`. A visible tick
mark on the caliper at each snapped value would make the snap legible.

### F4. Part count and bounding box in the status line
See D4; the bounding box is the number every CAD user wants first.

### F5. "What-if" scratch slider
A temporary slider that previews a parameter without committing it, then commits
on release. This conflicts with the verified-edit model unless the preview is
clearly marked as uncommitted, so it is a follow-on, not a first step.

### F6. Quick library insertion
A palette of common OpenSCAD modules and snippets (`difference()`,
`linear_extrude()`, `minkowski()`) that inserts at the cursor. Requires care
with the byte-preservation and undo model.

### F7. Sound design
A subtle click on snap and a soft confirmation on commit, off by default. The
app already uses haptics; audio is the natural companion.

### F8. Welcome window with the example and recent files
See C9.

## G. Implementation plan

Entries selected for implementation, each on its own branch with a PR:

| ID | Entry | Branch | Risk | Verification |
|---|---|---|---|---|
| I1 | Editor display conveniences: wrap lines, go to line, font size | `feature/editor-display` | low | package tests + app build + manual UI |
| I2 | Viewport grid + appearance follow-system | `feature/viewport-grid-appearance` | medium | package tests + app build + manual UI |
| I3 | Reveal in Finder / Copy Path | `feature/reveal-in-finder` | trivial | app build + manual UI |
| I4 | Focus selection | `feature/focus-selection` | low | package tests + app build + manual UI |
| I5 | Inspector enable-state fix (A1) and disk-viewer UTF-8 fix (A2) | `fix/inspector-and-disk-utf8` | low | package tests + app build |

Deferred to `ANALYSIS.md`: C1 (toolbar), C4-C6, C8-C10, D5-D6, E1-E4, E6, F1-F8,
and the larger performance work B1-B4. The performance items are real but need
benchmarks on a large fixture before touching the render hot path.

## H. Risks and non-goals

- The worker is pinned and patched; nothing in this review proposes changing the
  engine. All entries are app-side.
- The verified-edit contract is the product. Any editor convenience must route
  through `changeText`/transactions so undo, byte preservation and stale rejection
  keep working.
- Light Mode and toolbar work must not regress the existing Dark Mode look, which
  is distinctive and well received.
- UI tests need a logged-in Mac and are not run in every PR. Manual checks are
  recorded as manual, not as automated passes.
- The GLM reviewer can take a long time or time out. PRs that receive no review
  are reported as unreviewed, not as approved.
