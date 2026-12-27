# SilexGIS 3D engine 1.1.1

- **Source commit:** `767ed8f3417f1b3e26f63c174a14aa529a13e647` (SilexGIS, `client/src/`)
- **Tested with CesiumJS:** 1.146.0, 1.148.1
- **Files:** 13, under `src/`, unchanged from that commit. Check them with `sha256sum -c SHA256SUMS`.
- **Private field `widget` of the scene:** `private readonly widget: CesiumWidget;`. Unchanged since 1.1.0.

## Changes since 1.1.0

Asked for by SpeleoLoc. No member was added, removed or changed. **One file joined the list: `scene3d/cutProbe.ts`** (13 files).

- **Fixed: "Cut away" that does not cut.** Some graphics drivers have WebGL 2 and still remove no ground, without an error; the
  Android emulators' is one. The ground then hid the whole cave while the state said `cutaway`. The scene now tries a small cut
  with CesiumJS's own code, once a page, on a canvas of its own that is let go of at once. Where nothing is cut,
  `cutawayAvailable` is false and the overlay stays.
- A try that cannot be made (no second drawing context, a CesiumJS whose code no longer fits) changes nothing:
  `cutawayAvailable` is then what CesiumJS says, as before.
- It took 50 to 150 ms in software drawing on a busy machine, when the first scene of a page opens.

Checked by putting the emulators' fault into Chromium on purpose: 1.1.0 hides the model there, 1.1.1 keeps it visible. **Not
run on an Android emulator or a phone.**
