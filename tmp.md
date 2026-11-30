# Scadretto design and implementation audit

Review date: 2026-12-01. Baseline: `8c3ea92` (v0.1.1), current `origin/main`.
This document is the Step 1 design record. No application code was changed during
the review. Other agents' branches and pull requests were not inspected.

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

The existing performance record is encouraging: plate commit-to-frame p95 was
244 ms, plate and stress orbit p95 were 16.7 ms, and typing while busy had 0.7 ms
p95 main-thread handling on the recorded M4 Max. Those numbers cover small
fixtures and do not establish large-document or cold-start behavior.

## Verification performed

- Fetched `origin` and started this review from current `origin/main`.
- Read the implementation plan, architecture, editing rules, verification
  guide, CI guide, performance record, real-Mac report and distribution record.
- Reviewed the app shell, document lifecycle, preview scheduling, source editor,
  inspector, viewport, shaders, worker transport, source transactions, edit
  planner and their tests.
- Ran `swift test --package-path Packages/ScadrettoKit`: passed, 31 tests in the
  final suite, including the live-worker tests using the checked runtime.
- Built the current app with the shared `Scadretto` scheme: succeeded.
- Inspected the running app's accessibility/layout tree at its default 1120 x
  690 window size. The source pane is 310 pt, the inspector 200 pt, and the
  viewport receives the remainder. The inspector is hidden until selection.
- Reviewed existing UI evidence screenshots. No new trackpad, Retina, VoiceOver
  speech or clean-install test was performed in this review.

## Priority and confidence

- P0: data loss, security or a broken core workflow.
- P1: a common workflow is missing, or a concrete correctness defect exists.
- P2: measurable friction, scalability risk or polish with clear user value.
- P3: larger product bets that need design or compatibility work first.

No new P0 issue was confirmed. A finding's priority is not a claim that every
user will hit it; each entry states its evidence and remaining uncertainty.

## A. Correctness and robustness

### A1. P1: cancellation can be lost during worker startup

Evidence: `WorkerProcess.run` checks `stopReason` only before configuring and
launching the process (`WorkerProcess.swift:92`, `WorkerProcess.swift:120`).
`requestStop` records the reason but returns immediately when `live` is false
(`WorkerProcess.swift:145`). A cancel or supersede arriving after the first
check but before `process.run()` can therefore launch a worker that runs until
its normal timeout instead of stopping promptly.

Impact: rapid typing, closing a window or quitting during the small launch
window can leave avoidable CPU use and delay shutdown. This is a narrow race,
not a reproduced user-facing failure.

Proposal: recheck cancellation immediately before launch and again immediately
after a successful launch; if a stop was requested, terminate and escalate
using the existing path. Keep the stop reason authoritative.

Acceptance: a deterministic startup-handoff regression test proves that a stop
requested before launch prevents execution, and a stress test proves that stops
during launch settle promptly with the requested reason and no orphan process.

### A2. P2: process exit has an unwatched continuation window

Evidence: the termination handler calls `didExit`, which resumes `waiter` only
if one exists (`WorkerProcess.swift:138`, `WorkerProcess.swift:163`). `run`
installs that waiter after `process.run()`. A worker that exits immediately can
in principle finish before the continuation is installed.

Impact: a preview could remain suspended indefinitely. Foundation scheduling
makes the window small, and no failure was reproduced.

Proposal: retain the exit result independently of waiter installation, then
deliver it to a newly installed waiter or resume immediately. Add an
immediate-exit stress test.

Acceptance: repeated launches of a worker that exits at once always settle;
signal status and logs remain correct.

### A3. P2: long-lived descendants can hold the log pipe open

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

### A4. P2: error status does not distinguish stale geometry from no geometry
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

### A5. P2: source size is bounded for workers but not for editor allocations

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

## B. Performance and scalability

### B1. P2: syntax highlighting repaints the entire document on the main actor

Evidence: parsing is asynchronous, but `paint` removes temporary attributes
from the entire buffer and reapplies every syntax range
(`SourceWindowController.swift:555`). This runs after each accepted parse.

Impact: large files can stutter even though parsing itself is off the main
thread. The current benchmark uses the small mounting plate and cannot detect
this.

Proposal: track the text delta and repaint only affected syntax ranges,
including ranges that crossed the edit boundary. Preserve a full repaint for
initial load and wholesale replacement. Add a large-source benchmark.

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

### B3. P2: the instance outline is rebuilt and eagerly expanded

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

### B4. P3: no persistent geometry cache or incremental worker protocol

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

### C1. P1: no STL export

Evidence: the File menu offers New, Open, New Window, Close, Save, Save As and
Revert only (`ScadrettoApp.swift:90`). There is no export action anywhere in
the app or package.

Impact: Scadretto can author a printable model but cannot directly deliver the
most common CAD interchange artifact. Users must reopen the source in another
OpenSCAD tool, which breaks the promise of a self-contained visual workflow.

Proposal: add File > Export STL… for the current accepted mesh. Encode binary
STL from the world-space float64 positions, with little-endian headers and
facet normals. Disable the command for pending, failed, stale, empty and 2D
results. Write atomically and report errors. Default the filename from the
document name and preserve the source file untouched.

Acceptance: unit tests verify the binary layout, triangle count, normals,
winding, empty/invalid input and large coordinates. A UI test exports a cube
and reparses it, confirms 12 triangles and verifies the `.scad` bytes did not
change. No stale preview can be exported.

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

### D2. P2: important view commands are menu-only

Evidence: frame, standard views, projection, edges, axes and snap live in
menus (`ScadrettoApp.swift:126`). The viewport context menu contains only a
subset.

Impact: discovery and mouse efficiency are poor for a visual application.

Proposal: add a compact viewport toolbar or floating HUD with frame, standard
views, projection, edges/axes and snap. Keep menus and keyboard shortcuts as
the accessible canonical commands.

Acceptance: every view command is reachable by pointer, keyboard and VoiceOver;
the HUD does not obscure the model at the minimum window size.

### D3. P2: no visible keyboard-shortcut help

Evidence: standard views use Command-1 through Command-6, but there is no Help
menu shortcut list or in-app discoverability for gestures, Space compare,
Option constellation or Escape cancellation.

Impact: the app's best features are easy to miss.

Proposal: add a searchable keyboard shortcuts window and a concise first-run
gesture guide. Include trackpad mappings and accessibility alternatives.

Acceptance: a new user can complete selection, dimension editing, compare and
cancel using only documented controls.

### D4. P2: the empty state has no guidance

Evidence: a new document opens with an empty editor, an empty model status and
an empty outline. The example is available only under Help > Open Example.

Impact: first-run users do not know what Scadretto is good at or where to begin.

Proposal: show a lightweight welcome/empty state with Open Example, New File,
Open File and a one-sentence explanation of click-to-edit behavior.

Acceptance: the empty state never blocks typing, disappears on first edit and
remains keyboard accessible.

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

### D7. P3: accessibility coverage is promising but not fully human-verified

Evidence: the real-Mac report explicitly lists VoiceOver speech/navigation,
trackpad behavior, Retina picking and macOS 14 as unverified.

Impact: automated accessibility-tree checks do not prove a comfortable
assistive experience.

Proposal: run a focused human VoiceOver pass and add reduced-motion, high
contrast and full-keyboard viewport editing checks.

Acceptance: a VoiceOver user can select an occurrence, inspect and edit a
property, compare revisions and recover from an error without the mouse.

## E. Visual design and macOS fit

### E1. P1: the app icon setting points at a missing asset catalog

Evidence: both build configurations set `ASSETCATALOG_COMPILER_APPICON_NAME =
AppIcon` (`project.pbxproj:371`, `project.pbxproj:518`), but the repository has
no asset catalog or `AppIcon.appiconset` resource.

Impact: the app uses a generic icon in Finder, the Dock, Launchpad and switcher,
which undermines an otherwise polished product.

Proposal: add a complete macOS app-icon set with a distinctive, simple mark
that reads at 16 px. Include editable vector source and a packaging check that
fails if the icon is absent.

Acceptance: all required sizes are present; the built bundle contains the
icon; it remains legible in light and dark appearances and at 16 px.

### E2. P2: viewport shading is functional but visually flat

Evidence: the fragment shader uses one directional light and a Z-up
hemisphere fill (`ScadrettoShaders.metal:45`). There are no shadows, ambient
occlusion, material cues or rim highlights.

Impact: intersecting features and deep bores can be harder to read, and the
viewport feels less premium than the interaction design.

Proposal: add a restrained studio-light rig with a soft key, cool fill and
subtle rim. Evaluate SSAO only after profiling; do not trade frame pacing for
decoration.

Acceptance: mounting-plate depth is easier to read in blind comparison, and
stress-orbit p95 remains at or below 33 ms on the reference machine.

### E3. P2: no ground grid or orientation gizmo

Evidence: axes are three lines at the world origin, controlled by Show Axes;
there is no ground plane, adaptive grid or view-direction cube.

Impact: users lose spatial context when orbiting and cannot quickly recover a
known view or understand scale.

Proposal: add an adaptive ground grid with a unit setting and a clickable
orientation gizmo tied to the existing standard views.

Acceptance: the grid remains stable under pan/zoom, respects model units and
does not z-fight; the gizmo is keyboard accessible and hides in 2D/empty views
when not useful.

### E4. P2: typography and color are inherited rather than art-directed

Evidence: syntax colors use system blue/purple/brown and the rest relies on
default AppKit styles (`SourceWindowController.swift:580`). There is no theme
layer or visual hierarchy for selection, scope and evaluation state.

Impact: the app is native and accessible, but lacks a memorable identity and
uses the same visual weight for routine status and important scope warnings.

Proposal: define a small semantic style palette for code, selection, scope,
warning and stale states. Respect system accent/contrast settings and offer a
high-contrast option.

Acceptance: all states meet contrast requirements in light and dark appearance;
selection remains visible without relying on color alone.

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

### F3. P3: parameter playground

Generate a small gallery of safe numeric variations for one selected parameter,
evaluate them in parallel within the worker budget, and let the user promote a
variant to the real source. This would make the worker's procedural nature
visible without introducing an AI chatbot.

Acceptance: each tile shows its exact source edit, evaluation time and geometry;
closing the playground leaves the document untouched unless a tile is promoted.

### F4. P3: reversible "what changed?" timeline

Use the existing checked transactions and scene comparison to build a visual
timeline of parameter edits. Each entry can restore source and camera together.
This is more useful than a generic undo stack because it preserves design
intent.

Acceptance: timeline restore is one undoable transaction and preserves
untouched source bytes.

## G. Test and release gaps

### G1. P2: expand the performance matrix

The current benchmark is a strong baseline but covers only the small plate,
100 cutters, warm workers and a 1x 60 Hz display. Add cold launch, first text
render, large source editing, large mesh preparation, Retina/120 Hz frame
pacing, many-open-document scheduling and low-memory behavior.

Acceptance: publish raw logs, machine/toolchain details and percentiles for each
workload; do not infer large-scene performance from the existing plate numbers.

### G2. P2: test the distribution experience, not only the package

The release checklist still has an open notarization/Gatekeeper/clean-install
gate. Also verify the custom icon, export file type association, offline worker
resources and first-run example on a clean account.

Acceptance: the final DMG passes the documented distribution gate with
checksums and a recorded clean-Mac result.

### G3. P3: establish visual regression coverage

UI tests assert behavior and take screenshots, but there is no stable visual
baseline for the viewport, inspector or empty state.

Proposal: capture deterministic reference images for representative states and
compare structural regions rather than fragile whole-screen pixels.

Acceptance: unintended layout or shading changes fail CI, while font
rendering, display scale and theme differences are handled explicitly.

## H. Recommended implementation sequence

1. C1/E1: deliver STL export and the missing app icon. These close the largest
   everyday product gaps with bounded risk.
2. A1/A2: harden worker startup and exit handling with focused regression and
   stress coverage.
3. D1/D4/D2: improve the default layout, empty state and view-command
   discoverability.
4. B1/B2/G1: measure and optimize large-source/large-mesh behavior before adding
   caches.
5. E2/E3: improve viewport depth cues and spatial orientation while protecting
   frame pacing.
6. C4/C5/C6 and the remaining P3 ideas: pursue as separately designed projects.

The first two groups are good candidates for independent pull requests. The
larger items should remain in `ANALYSIS.md` with their evidence, acceptance
checks and explicit prerequisites rather than being folded into an
unfocused overhaul.
