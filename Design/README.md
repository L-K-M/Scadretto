# App icon

`AppIcon.swift` is the editable master, from PR #178. It draws a brass part
with a bored hole, seen across its bored face, on a slate engineering grid. A
mint ring marks the bore.

Regenerate the checked-in PNGs after editing the master:

```sh
Scripts/render-app-icon
```

The script compiles the master and draws it twice at 1024 pixels. The detailed
drawing, with the mint ring and a glow behind the part, fills the slots of
256 pixels and up. The compact drawing leaves both out and uses lighter faces,
so the part still reads at 16 to 128 pixels. `sips` scales each drawing into
the ten macOS slots in `App/Assets.xcassets`. Keep the generated PNGs in the
repository so a normal Xcode build does not need to render the master.

`Scripts/verify` and the CI app build run `Scripts/render-app-icon --check`,
which renders into a temporary directory and fails if any checked-in PNG
differs from the master. CI builds the app only when started by hand.
The comparison is byte-exact against a fresh Core Graphics/`sips` render, so a
macOS update on the CI runner can make it fail with no change in the repo. If
that happens, re-render the icons on the matching macOS version and commit the
new PNGs. CI uses the pinned `macos-26` runner image.

To inspect the compiled icon, draw `AppIcon.icns` with AppKit, for example
through `NSImage`. `iconutil -c iconset` decodes the 16-pixel entry of this
full-bleed icon with a wrong bottom row that the system never draws.
