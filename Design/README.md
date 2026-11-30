# App icon

`AppIcon.svg` is the editable master. It is a simple isometric source cube:
mint top and left faces, an amber active face, and a pale feature node.

Regenerate the checked-in PNGs after editing the master:

```sh
Scripts/render-app-icon
```

The script uses AppKit to render the SVG and `sips` to produce the ten macOS
slots in `App/Assets.xcassets`. Keep the generated PNGs in the repository so a
normal Xcode build does not need to render the master.

CI runs `Scripts/render-app-icon --check`, which renders into a temporary
directory and fails if any checked-in PNG differs from the master.
The comparison is byte-exact against a fresh AppKit/`sips` render, so a macOS
update on the CI runner can make it fail with no change in the repo. If that
happens, re-render the icons on the matching macOS version and commit the new
PNGs. CI uses the pinned `macos-15` runner image.
