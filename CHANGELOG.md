# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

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

[Unreleased]: https://github.com/L-K-M/Scadretto/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/L-K-M/Scadretto/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/L-K-M/Scadretto/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/L-K-M/Scadretto/releases/tag/v0.1.0
