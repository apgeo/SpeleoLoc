# Ground check

Checks the ground tiles that `lib/services/terrain/convert/` writes against
CesiumJS itself. Run it after any change there, and after a change of the
CesiumJS version: a wrong bounding sphere or horizon point in a tile's header
hides ground without any error.

```sh
cd tool/terrain_viewer/ground_check && npm ci && cd -        # once; Node 24
OUT=$(mktemp -d)

# Invented ground: two areas side by side and one to the north, and finer
# ground for a rectangle that reaches from the first into the second
dart run tool/terrain_viewer/ground_check/convert_areas.dart $OUT 426/384 427/384 426/385 \
  426/384:12-4-15-8 427/384:0-4-2-8
node tool/terrain_viewer/ground_check/check.mjs $OUT
node tool/terrain_viewer/ground_check/check.mjs $OUT --self-test
```

`check.mjs` serves the tiles on this machine, reads them with Cesium's
`CesiumTerrainProvider` and compares

- the header's sphere, horizon point and height range with what Cesium computes
  from the same vertices, and whether a camera that sees a vertex would also be
  told to draw the tile;
- every vertex's height and normal, and the surface between them, with the
  invented ground, for which it has its own copy of the formula;
- the triangles: all turned the right way, the tile covered exactly once, the
  edge lists complete;
- neighbours, within an area and across the border of two areas converted
  separately: same heights and normals at shared vertices, cracks far smaller
  than the skirt Cesium hangs over them;
- finer ground with the usual ground beside it: they come from heights of
  different zooms and do differ, but by less than the skirt under the higher one;
- tiles that two areas both hold: the same bytes.

It prints the largest difference of each kind and ends with `all checks passed`
or exit code 1. `--self-test` damages a tile in seven ways, lifts one of finer
ground if there is any, and expects each to be noticed.

## Real heights and measuring

`--mapterhorn <folder>` takes real heights from the open service
`tiles.mapterhorn.com`, four at a time, and keeps them in the folder, so a
second run measures the conversion alone. Keep the folder outside the
repository. Heights and normals are then not compared, the rest is.

```sh
dart run tool/terrain_viewer/ground_check/convert_areas.dart $OUT 582/385 --mapterhorn $OUT/tiles
```

For compiled speed on this machine, `dart compile exe` the same file. On a
device, build `measure_app.dart` in place of the app's main file and read the
lines marked `GROUND` from the log:

```sh
flutter build apk --profile --target-platform android-x64 \
  -t tool/terrain_viewer/ground_check/measure_app.dart
```

With `--dart-define=GROUND_PART=534/388:9-3-14-6` the same app downloads the
finer ground of that rectangle once, through the app's own downloader, and says
what it took. Every run loads the service with the whole rectangle again.
