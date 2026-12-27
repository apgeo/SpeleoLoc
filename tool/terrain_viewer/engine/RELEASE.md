# SilexGIS 3D engine 1.1.0

- **Source commit:** `94f84b4e4a2b71f57346fab9d80e46cf14f2db61` (SilexGIS, `client/src/`)
- **Tested with CesiumJS:** 1.146.0, 1.148.1
- **Files:** 12, under `src/`, unchanged from that commit. Check them with `sha256sum -c SHA256SUMS`.
- **Private field `widget` of the scene:** `private readonly widget: CesiumWidget;`. Unchanged since 1.0.0.

## Changes since 1.0.0

Asked for by SpeleoLoc. No member was removed or changed, and the list of files is the same.

- **Added `setLight('sun' | 'camera')`** (group `Scene3DMachine`). `sun` is what the scene has always had, and stays the
  default. `camera` is a light at the viewer's eye, as strong as the sun, that does not depend on the hour. It lights models
  and tiles without colours of their own; the ground and its pictures are not lit. Nothing is in shadow with it, so walls
  facing the viewer look flatter. A scene rebuilt after a lost graphics context starts with the sun, so set it again.
- **Added `groundHeightIfDrawn(longitude, latitude)`**: the height of the ground drawn there, or `undefined` while no ground
  is drawn there yet, or only ground too coarse to be believed. `groundHeight` still answers 0 then.
- **Fixed: a point exactly on the edge of a ground tile.** CesiumJS can say there is no ground there although it is drawn.
  Both members now look about a metre to the side before giving up.

Known and not in this release: on graphics that cannot really cut the ground (seen on Android emulators), `cutawayAvailable`
is still true, and "Cut away" then hides the cave.
