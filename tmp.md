# Scadretto design review

Reviewed `origin/main` at `8c3ea92` (Merge pull request #136). The app is a
native AppKit/Swift document editor for handwritten OpenSCAD with a Metal
viewport and an out-of-process pinned worker. The implementation is unusually
careful: byte-exact source preservation, checked edit transactions, a
validated worker protocol, stale-scene handling, and a real accessibility
pass. This document records what is weak, what is missing, and what is worth
building next.

## How this was reviewed

- Read the plan (`plan/00`–`06`), the app (`App/`), the package
  (`Packages/ScadrettoKit/Sources`), the worker protocol, and the tests.
- Ran `swift test --package-path Packages/ScadrettoKit` on a clean checkout.
- Ran the checked-in large-file benchmark and a phase-isolated copy of it:

  ```
  Tests/Benchmarks/TextKitBenchmark.swift   20,000-line, 388,896-byte file
  TextKit 1 type  p50 42.7 ms  p95 56.8 ms
  TextKit 2 type  p50 38.1 ms  p95 47.6 ms
  ```

  The plan's typing budget is p95 under 16 ms. Isolating the phases shows
  `SourceBuffer.applying` (a full re-parse) at p50 54 ms / p95 90 ms,
  `elementsEqual` at p50 7.8 ms, a full-string `TextDelta` at p50 11.2 ms,
  and TextKit `replaceCharacters` at p50 3.3 ms. The app therefore spends
  roughly 70–80 ms of main-thread time per keystroke in a 20k-line file.

- Did not run the GUI. The machine is shared with other agents that are
  running the app and UI tests, so launching another copy would steal focus
  and corrupt their results. Visual findings below are from the code.

## Bugs

### B1. Replace All leaves the caret in the wrong place

`App/ScadrettoDocument.swift:558-560` computes the post-edit selection from
the first replacement only:

```swift
let insertedLength = replacements[0].normalizedEditorSeparators.utf16.count
let selection = NSRange(location: first.location + insertedLength, length: 0)
```

`shouldChangeTextInRanges` can pass several disjoint ranges (Find and Replace
→ Replace All). The caret then lands after the first match instead of after
the last one, and the undo selection is equally wrong. Fix by computing the
selection from the last edit's final replacement, accounting for the display
normalization of every replacement before it.

### B2. A keystroke with no affected ranges is swallowed silently

`App/ScadrettoDocument.swift:544` returns early when `ranges` is empty, and
`textView(_:shouldChangeTextInRanges:replacementStrings:)` has already told
AppKit not to change the text. The editor therefore keeps its old contents
with no message. The case is rare, but the failure is silent. Either apply a
no-op and report, or forward the change to `super` when the document cannot
handle it.

### B3. `show(_:selecting:)` rebuilds the whole text on every keystroke

`App/SourceWindowController.swift:223-227` compares the full editor string
with the full display text and, on any difference, allocates two UTF-16 arrays
for the whole document to find one changed range. This is correct but O(file)
per keystroke (see the performance section). It is also fragile: any local
editor state that is not in the document snapshot (for example an uncommitted
composition in another window) becomes part of the diff. Passing the exact
edits the document just applied removes both the cost and the fragility.

### B4. Failed evaluations leave the sidebar in a half-current state

`App/PreviewWorkspace.swift:210-224` calls `sidebar.show(result:...)`, which
sets `current = true` and enables the outline, then the `.modelError` branch
sets `result = nil` and disables only the inspector field. The console
heading stays “Evaluation Console” rather than “Out of Date”, and the outline
remains enabled with an empty tree. The plan says a failed outcome must not
replace the scene and must label the old scene stale. The scene is dimmed, so
this is cosmetic, but the state is inconsistent.

### B5. Read-only properties still enable the numeric field

`App/ScadrettoDocument.swift` (`showProperty`) sets `inspection.writable =
!isComposing` regardless of `plan.dragBlocker` or the plan's read-only reason.
The user can type a value and only then be told “The evaluator did not
establish a writable binding.” The plan asks for the reason up front. Keep
the field enabled when a numeric fallback is legal (for example pitch at
iteration zero), and disable it with the reason when it is not.

### B6. Save As to an existing destination reports “changed on disk”

`DiskBaseline.allowsWrite` returns `disk == .missing` when there is no
acknowledged baseline, so `writeSafely` throws `DocumentSaveError.changedOnDisk`
for a plain existing destination. The message tells the user another application
changed the file, which is wrong for a first-time Save As. Use a distinct
“destination exists” error and let AppKit present the normal overwrite flow.

### B7. The syntax status line duplicates the render status

`App/SourceWindowController.swift:588` writes “UTF-8” or “N syntax errors”
into the bottom status field, while `PreviewWorkspace` already owns the render
status. The field is small, secondary-label colored, and easy to miss. It also
does not distinguish “parsing off the main thread” from “no syntax errors”.
A single status area with editor and scene state would be clearer.

## Performance

### P1. Source editing is O(file) per keystroke (important)

Every commit calls `SourceDocument.apply`, which calls
`SourceBuffer.applying`, which builds a brand-new `SourceBuffer` from the
whole byte array. `SourceBuffer.init` validates UTF-8, appends one
`Boundary` per scalar, and appends the display bytes one scalar at a time.
Measured on a 388,896-byte, 20,000-line file: p50 54 ms, p95 90 ms. The
display-byte append alone is ~39 ms and the boundary array ~10 ms.

The fix is to make the rebuild single-pass and sparse:

- Scan the bytes once, validating UTF-8, recording only non-ASCII scalar spans
  and line endings, and appending the runs between separators to one display
  buffer. Decode once at the end.
- Replace the dense `boundaries: [Boundary]` array with the sparse non-ASCII
  spans plus a prefix-sum of the UTF-16/byte delta. `boundary(at:)` then
  computes ASCII positions arithmetically and rejects offsets inside a
  multi-byte scalar. A 389 KB ASCII file needs two spans and no per-scalar
  storage.

A prototype of this design measures p50 11 ms / p95 12 ms on the same file,
with identical `displayText`, `utf16Length`, and byte/UTF-16 boundary
round-trips for ASCII, CRLF, CR, BOM, emoji, U+2028 and invalid UTF-8. The
existing `ScadrettoCoreTests` cover those cases.

### P2. The editor’s text update is O(file) per keystroke (important)

`SourceWindowController.show` does a full `elementsEqual` and a full
`TextDelta.between` (two UTF-16 array copies) on every commit. Measured
p50 7.8 ms and 11.2 ms on the 389 KB file. The document already knows the
exact `SourceEdit`s; passing them to `show` lets it patch `editor.string`
directly. Combined with P1, a 20k-line keystroke should fall from ~76 ms to
roughly 14–15 ms, inside the plan’s 16 ms budget.

### P3. Syntax parsing re-parses the whole file every keystroke

`SyntaxParser.parse` compares the new bytes to the last bytes and, when they
differ, calls `ts_parser_parse_string` with no old tree. Tree-sitter supports
incremental parsing with `ts_parser_parse` and an old tree; the parser actor
already caches the last bytes. This is off the main thread, so it does not
block typing, but it costs CPU and delays highlighting on large files. Keep
the old tree and pass it back.

### P4. `sha256` is recomputed from the whole file

`SourceBuffer.sha256` hashes `bytes` on every call. It is called by
`SourceSnapshot.span(for:)`, `PropertyBinding.authoringSpan`,
`ScalarLiteral.init`, and `EngineRequest.make`. At 389 KB a hash is ~0.2 ms,
so this is minor, but the digest is fixed for the buffer’s lifetime. Store it
once at initialization (or cache it in a box) and reuse it.

### P5. `SourceDocument.isEdited` compares the whole file

`buffer.bytes != savedBytes` is a full `Data` comparison and
`NSDocument.isDocumentEdited` is queried by AppKit frequently. Track a dirty
flag in `SourceDocument` instead, or compare a stored digest.

### P6. Inspector and outline rebuilds are linear in the model

`PropertyChoice.choices` is O(depth × properties²) because `appendArguments`
calls `choices.contains` for every argument. `PreviewSidebar.show` rebuilds
every `Item` and reloads the outline on every accepted evaluation. Both are
fine at the fixture scale and worth revisiting only if a large model makes the
inspector visibly slow.

### P7. BVH construction is off-main but unbounded in practice

`PreviewGeometry.init` builds a `ViewportSurfaceIndex` over the final mesh
and every operand mesh. The index rejects more than 1M triangles, so a large
model falls back to coarse picking, but a 999k-triangle mesh still pays a
multi-hundred-millisecond build before the preview is accepted. The plan
budgets decode/BVH preparation; the measured plate cost is under 1 ms. Watch
this when larger fixtures are added.

## Missing features

### F1. No geometry export

The app evaluates real geometry but can only show it. A CAD editor needs
File → Export STL/OBJ/3MF. The worker already has the final mesh in
`mesh.bin`; the protocol would need an export request or a second output file,
and the app would need a save panel and a license/attribution path for the
exported artifact. This is the largest obvious gap.

### F2. No welcome state

With no document open the app shows an empty menu bar. A welcome window with
the mounting-plate example, recent documents, and the basic shortcuts would
make the app feel finished and would give new users a place to start.

### F3. No model statistics

The status line reports a triangle count, but there is no volume, surface
area, bounding-box dimensions, or operand count. The bounds are already in
`SceneSnapshot`; volume and area are cheap closed-mesh sums over the final
triangle list. A small popover would help users sanity-check a part.

### F4. No persistent measure or dimension readout

The caliper appears only during a handle drag. A click-to-measure tool (pick
two surfaces, show the distance and the delta) would be genuinely useful and
would reuse the existing picker. A prototype branch exists, so coordinate
before building.

### F5. No editor presentation controls

No font-size choice, no line-number toggle, no word-wrap toggle, no minimap.
The editor is a plain `NSTextView` at a fixed 14 pt. These are small, native
preferences that users expect in a code editor.

### F6. No command palette

The app has many menu commands (standard views, projection, snap, constellation,
comparison, diagnostics, reveal). A ⌘⇧P palette over the main menu would make
them discoverable and would be a genuinely macOS-native touch.

### F7. No source diff view

The external-change “Compare” opens a separate read-only text window. A
side-by-side or unified diff with change highlighting would be much easier to
review, and the same view could show what a graphical edit will change before
it is committed.

### F8. No scene bookmarks

Camera, selection and revision are ephemeral. Named bookmarks would let a
user return to a feature after a long editing session.

### F9. No appearance or material preferences

The viewport clear color is hard-coded dark, the mesh is a fixed warm tan, and
the light direction is fixed. A light/dark canvas preference, a neutral CAD
gray material, and a subtle environment would make the app feel more
high-value and would respect increased-contrast settings.

### F10. Document-editing extensions from the plan are still open

Rotate and scale handles, per-occurrence editing, dependency-file editing in
place, imported-mesh topology editing, arbitrary face push/pull, and the 2D
sketcher are all listed as later work in `plan/05-Milestones.md`. They are
not missing by accident; they are the natural next milestones.

## Visual and interface issues

- The window is a three-pane split with a one-line status field. There is no
  toolbar, no window-tab support, and no restored pane widths. It works, but it
  does not look like a polished Mac app yet.
- The inspector stacks small labels and a popup that mixes “Diameter”,
  “Translate X”, “Move X here”, and “Argument d of mounting_hole”. The order is
  deterministic but not grouped by scope; a sectioned inspector would be
  easier to scan.
- The console is an 11 pt monospaced text view at the bottom of the sidebar.
  Links are only indicated by the presence of a file span; there is no
  severity glyph, no timestamp, and no copy button.
- The mesh material and light are fixed. The shader already derives a hemisphere
  ambient from the world Z axis, so a second fill light and a subtle specular
  would add depth without a new pipeline.
- The constellation, caliper and comparison overlays use a brass/mint palette
  that is distinctive but not documented anywhere in the window. A short legend
  in the Help menu or a first-run hint would help.
- The viewport is always dark, even in Light appearance. That is a legitimate
  CAD choice, but it should be a choice.
- The “Compare” button lives in the status row and only appears when a
  comparison exists. A user who does not know the Space shortcut will not
  discover it.
- The window minimum size is 780×390, which is small for a three-pane CAD
  window; the inspector and console become cramped quickly.

## Novel, cool, or quirky ideas

1. **Parameter scrubbing.** Hover a numeric literal in the source, press a
   shortcut, and scroll or use a slider to change it. The constellation shows
   every affected instance live, and releasing commits one verified patch.
2. **Dimension labels.** After a commit, leave a small labeled dimension on the
   model (diameter, length, pitch) that can be toggled and clicked to reselect
   the property.
3. **Explain this value.** A popover that draws the binding chain
   (`d ← hole_d ← 4`) and lists every consumer with its source line, computed
   from the existing trace.
4. **Ghost history.** A timeline of recent revisions; scrubbing shows the mesh
   and source as they were, without touching the undo stack.
5. **Snippets.** A palette of verified OpenSCAD idioms (counterbore, grid of
   holes, filleted box) that insert a statement and immediately expose its
   parameters.
6. **Command palette.** ⌘⇧P over every menu item, plus “reveal source”, “jump
   to diagnostic”, and “select instance”.
7. **Measure between two picks.** Click two surfaces and show the distance,
   the per-axis delta, and the closest points. Reuses `ViewportPicker`.
8. **Export a viewport snapshot.** A PNG of the current view for a README or a
   bug report.
9. **Scene bookmarks.** Save camera, selection, and revision under a name.
10. **A “scratch” pane.** A small REPL that evaluates an expression against the
    current document and prints the value, for trying formulas before writing
    them into the source.
11. **Auto-naming.** When a call has anonymous numeric arguments, suggest a
    name from the formal and offer to introduce a named assignment.
12. **Haptic and sound feedback.** Snap already pulses; a soft click on commit
    would confirm a write without looking at the screen.

## Shovel-ready implementation candidates

Ordered by value and confidence. Each is independent and can be its own branch
and PR.

1. **P1 + P2: large-file typing performance.** Single-pass sparse
   `SourceBuffer`, plus exact-edit text updates in `SourceWindowController`.
   High value, contained, and covered by existing tests. This is the strongest
   candidate.
2. **B1: Replace All caret.** A few lines and a UI test. Low risk.
3. **F3: model statistics popover.** Uses existing bounds and triangle data;
   volume and area are simple sums. Low risk, visible value.
4. **F2: welcome window.** Medium effort, big polish win, but touches AppKit
   lifecycle and window restoration.
5. **F9: appearance/material preferences.** Small shader and preference work;
   makes the app feel more premium.
6. **F6: command palette.** Medium effort, no document-model risk.
7. **P3: incremental syntax parsing.** Medium risk because the parser is an
   actor with a cached tree; needs a correctness pass on stale responses.
8. **F1: geometry export.** High value but requires a worker protocol change
   and packaging attention; not a small PR.

## Validation gaps to remember

- The GUI was not run during this review. Any visual or interaction claim
  should be confirmed on a real Mac before it is treated as verified.
- The large-file benchmark is a CPU benchmark, not the full app path; the
  end-to-end keystroke cost should be re-measured with `Scripts/benchmark-macos`
  after P1 and P2.
- The plan’s performance targets were measured on an M4 Max at 60 Hz with
  other agents loading the machine. New numbers should record the same
  environment details.
