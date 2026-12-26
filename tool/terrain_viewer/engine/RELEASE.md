# SilexGIS 3D engine 1.0.0

- **Source commit:** `ffc88276ec6d0b67ab2d20f9fc2531fca822c742` (SilexGIS, `client/src/`)
- **Tested with CesiumJS:** 1.146.0 (@cesium/engine 26.4.0), 1.148.1 (@cesium/engine 26.7.0)
- **Files:** 12, under `src/`, unchanged from that commit. Check them with `sha256sum -c SHA256SUMS`.
- **Private field `widget` of the scene:** `private readonly widget: CesiumWidget;`. First release.

## Changes since the last release

First release. Compared with SilexGIS commit `67a6c747c`, which SpeleoLoc's terrain trial used:

- **Added `setGroundDetail({ maximumScreenSpaceError, tileCacheSize })`**: how coarse the ground may be drawn and how
  many ground tiles are held. A member left out, or `undefined` for the whole, is the scene's own setting (2 and 100, as
  CesiumJS has them). The cache never drops tiles the view needs, and tiles over the number go when others are next
  loaded. A scene rebuilt after a lost graphics context starts at its own settings, so set it again.
- **Added `getGraphics()`**: `{ webglVersion, renderer }`. It answers `undefined` when the context was lost, or the scene
  closed, before anyone asked. Ask once after the scene opens; the answer is then kept.
- **Added `bounds` on an XYZ picture layer** (`addImageryLayer`, `replaceImageryLayer`): west, south, east, north in
  degrees. No tile wholly outside it is asked for. The lowest layer of the stack still colours the rest of the globe,
  with the pixels along its own edge drawn out.
- **`reportContextRecovered`, comment only:** not to be called for a rebuild during which a second loss was reported as
  `lost`. A dead scene answers `true` to `isSettled()`, so a host that waits for that has to check for a `lost` too.

The two new members are in a group of their own, `Scene3DMachine`. No member was removed or changed, and the list of
files is the trial's.
