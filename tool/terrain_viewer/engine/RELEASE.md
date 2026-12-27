# SilexGIS 3D engine 1.1.2

- **Source commit:** `f11311a9d391db67e486f536649de7846a27cde2` (SilexGIS, `client/src/`)
- **Tested with CesiumJS:** 1.146.0, 1.148.1
- **Files:** 13, under `src/`, unchanged from that commit. Check them with `sha256sum -c SHA256SUMS`.
- **Private field `widget` of the scene:** `private readonly widget: CesiumWidget;`. Unchanged since 1.1.1.

## Changes since 1.1.1

Asked for by SpeleoLoc. No member was added, removed or changed, and the list of files is the same (13).

- **Fixed: the check of the cut could leave the view empty.** In Android WebView 113 any drawing context made after the scene's
  leaves the scene's canvas one flat colour until it is resized, without an error. The check of 1.1.1 made such a context in the
  scene's constructor. It is now made before the scene's own, so the scene's is the last.
- **The check is made once a page, whatever came of it.** An answer of `undefined` used to be asked again by the next scene.
- **A texture the compiler dropped now counts as "does not cut".** Where the shader builds and CesiumJS's code names the texture,
  the answer is `false`; it was `undefined`, which left the cut on offer.
- `groundCutWorks` keeps its name and its signature. A page that calls it before `acquireScene3D` may go on doing so: the scene
  then uses the answer already given. It is not part of the engine's contract; a release that moves or drops it will say so here.

A page that makes a WebGL context of its own beside a living scene still empties the view in that WebView; the engine cannot
prevent that.

Checked in Chromium by putting the WebView's fault in on purpose: 1.1.1 shows an empty view there, 1.1.2 shows the scene. **Not
run in WebView 113 itself, on an emulator or on a phone.**
