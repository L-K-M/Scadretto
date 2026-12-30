# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- Command-dragging a number leaves a literal alone when it has more digits
  than can be stepped exactly, about 38.

### Fixed

- Replace All leaves the caret after the last replacement when the
  replacements change the text's length.
- Indenting or shifting several lines in one window keeps the caret and
  selection in place in other windows of the same document.
- Command-dragging a number across zero and then pressing or releasing Shift
  or Option continues from the current value instead of jumping.
- Command-dragging a number steps it exactly, also for very precise decimals
  and very large integers.
- Line comments keep their color in files with Windows line endings.
- Zooming in very close no longer clips away the part of the model you zoom
  in on.
- Revert to Saved asks before it takes another program's version of the file.
  Without an autosave in between, it did so silently.

## [0.3.0] - 2026-12-18

Scadretto now requires macOS 26 or later.

### Added

- Editor commands: Return keeps and deepens indentation, a typed closing
  brace lines up with its block, Tab and Shift-Tab indent with the file's
  own step, and Edit gains Shift Right and Shift Left (Command-] and
  Command-[), Comment Selection (Command-/), Go to Line (Command-L), Find
  Next, Find Previous and Use Selection for Find. Each editing command is one
  undo step.
- Command-drag a number in the source to scrub it by its last decimal place.
  Shift takes steps ten times larger and Option ten times smaller. The preview
  follows, and one Undo restores the number.
- View > Wrap Lines and View > Editor Font.
- A status bar under the source shows line and column, the selection size,
  the encoding and line endings, and a syntax error count. The count and
  Edit > Next Syntax Error (Command-') jump to the next error.
- The arrow keys orbit a focused viewport, Shift-arrow keys pan, and the
  plus and minus keys zoom.
- View > Show Grid draws a reference grid on the model's base plane.
- Model > Show Worker Log opens a scrollable, copyable window that follows
  later evaluations and says when the log was cut short.
- File > Reveal in Finder and File > Copy Path.
- Outline rows show a symbol for each kind of instance, cutters in red and
  loop bindings in secondary text.
- Semantic syntax colors for built-in and project calls, declarations,
  special variables and modifiers, in Xcode's light and dark palettes.
- The app menu has Services, Hide Scadretto (Command-H), Hide Others and
  Show All, and View > Show Toolbar (Option-Command-T) hides the toolbar.
- View > Hide Source (Option-Command-1), Hide Inspector (Option-Command-2)
  and Hide Evaluation Console (Option-Command-3), with matching toolbar
  buttons. New windows open with the panes you last left hidden or shown.
  Find and Go to Line show a hidden source. Control-Tab moves from the
  source to the next pane.
- The console shows itself when an evaluation brings new errors, warnings
  or deprecations, unless the inspector is hidden, and says when there is
  nothing to show.
- An Evaluate Preview toolbar button, and View > Customize Toolbar.
- A spinner beside the preview status once an evaluation takes longer than
  1.5 seconds.
- The inspector names its section Properties and, with nothing selected,
  says how to select something. Open Recent shows the folder of files that
  share a name.

### Changed

- A new app icon, from #178: a brass part with a bored hole on a slate
  engineering grid. Small sizes leave out the bore's ring so the part
  still reads.
- New document windows cascade from the front window, open at 1280 x 800
  where the screen allows, and remember the size and pane widths you leave.
- The viewport has key and fill lights that follow the camera, a soft
  highlight and rim, and a graphite gradient background.
- A stale scene dims only when its evaluation takes longer than 300 ms, so
  quick re-evaluations no longer flash the viewport.
- Syntax colors are painted only on the lines in view, and the source is
  parsed incrementally, which keeps typing fast in large files.
- Model > Retry Preview reads Evaluate Preview unless the last evaluation
  failed or was canceled, and is unavailable while one runs. Frame Model
  needs a model, and the Find commands sit in Edit > Find.

### Fixed

- A ghosted operand placed by a mirroring transform no longer renders
  inside out.
- The inspector's property menu is disabled whenever its value field is,
  so a stale scene cannot retarget an edit.
- The disk version viewer says when it cannot decode a file instead of
  showing replacement characters.
- Opening a recent file that has moved or been deleted reports the error
  instead of doing nothing.
- Undo while typing a value in the inspector steps back through the typing
  instead of undoing the last change to the source, and so does Undo in the
  find bar and the Go to Line sheet. A value being typed survives a new
  frame, and leaving the field without Return shows the evaluated value
  again.

## [0.2.0] - 2026-12-17

### Added

- Knockouts: selecting a feature driven by a subtracted operand lifts the
  cutters it drives out of the part as glass. Drag one to preview the edit.
  Releasing punches them back in, and they rise again once the result is
  proven. Model > Lift All Knockouts (Shift-Command-K) shows every cutter,
  and View > Knockout Sounds turns their sounds off.
- File > Export STL writes the accepted mesh as binary STL. Export is
  unavailable while the preview is pending, stale, failed or empty.
- An orientation gizmo in the viewport corner snaps to standard views, and
  View > Frame Selection (Option-Command-0) frames the selected occurrence.
- A native viewport toolbar for Frame Model, standard views, orthographic
  projection, edges, axes, constellation and comparison.
- Model > Model Statistics reports counts, bounds, surface area, volume,
  instances and operands for the accepted mesh.
- Model > Reveal in Model selects the instance of the module call under the
  caret.
- File > Open Recent.
- Help > Keyboard Shortcuts, a searchable shortcut guide.
- Viewport states for first launch, evaluation, empty results and failures,
  with Open Example offered from the empty viewport.
- The app icon.

### Changed

- Typing in large files is more than twice as fast.
- Console messages are colored by severity.
- Escape cancels an inspector edit and restores the accepted value.
- Model statistics are computed off the main thread.
- The viewport renders with 4x multisampling.

### Fixed

- Replace All and multi-selection typing leave the caret after the last
  replacement.
- Dimension fields refuse hexadecimal entry instead of converting it.
- A viewport click is no longer dropped when a frame is drawn between press
  and release.

## [0.1.1] - 2026-11-28

### Fixed

- `.scad` documents open in Scadretto when another app has registered the
  extension.
- The app bundle reports its release version and build.

## [0.1.0] - 2026-11-28

### Added

- Native macOS OpenSCAD editor direction and architecture: one source document
  driving keyboard and graphical edits, with undo-safe transactions and
  source-byte preservation.
- Pinned, independently verified OpenSCAD engine and worker toolchain, CMake
  dependency build, editor/protocol separation, and mounting-plate fixture
  checks.
- Swift package and document-app implementation covering source editing,
  syntax feedback, worker evaluation, model inspection, shared-source
  relationships, comparison and viewport interaction.
- Distribution packaging design and workflows for verified, notarized macOS
  DMGs, plus CI, engine verification, Dependabot, the GLM/StepFun review
  workflow, and agent instructions.

[Unreleased]: https://github.com/L-K-M/Scadretto/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/L-K-M/Scadretto/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/L-K-M/Scadretto/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/L-K-M/Scadretto/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/L-K-M/Scadretto/releases/tag/v0.1.0
