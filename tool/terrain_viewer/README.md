# The 3D terrain page

The page the app shows in a WebView to draw downloaded ground with a cave in
it: the SilexGIS 3D engine, CesiumJS and a little of our own around them. The
app serves it from the phone; it can reach nothing else.

| Where | What |
|---|---|
| `engine/` | A release of the SilexGIS 3D engine, unchanged (AGPL-3.0-or-later). `refresh_engine.sh` copies a newer one |
| `src/` | The page. `protocol.ts` lists the messages, `scene.ts` holds what was asked for and draws it |
| `build.mjs` | Builds `assets/terrain_viewer/<engine release>/`, which is committed |
| `serve.dart`, `page_check.mjs` | The page in desktop browsers, served by the app's own server |
| `ground_check/` | Checks the ground tiles, not the page; it has its own README |
| `lib/services/terrain_scene/`, `lib/widgets/terrain_view/` | The app's side |

```sh
cd tool/terrain_viewer                      # Node 24
npm ci --ignore-scripts && node node_modules/esbuild/install.js     # once
npx tsc -p .                                # types
node build.mjs                              # writes the assets
node build.mjs --check                      # or says whether they are up to date
node page_check.mjs                         # Chromium and WebKit, about ten minutes
node page_check.mjs webkit secondLoss       # one browser, one check
```

`page_check.mjs` needs Playwright with both browsers; `PLAYWRIGHT_NODE_MODULES`
says where. Everything it draws is invented, so its pictures in `shots/` may be
looked at. On a device: `integration_test/terrain_view_test.dart`.

## Rules the page lives by

- Only public members of the engine. What it lacks is asked for at its source.
- Some drivers do not cut the ground, the Android emulators' among them. The
  engine tries it once and then says `cutawayAvailable: false`; the check
  `uncut` holds it to that.
- No WebGL surface is made after the scene's. In the WebView of the Android 14
  emulator any second one leaves the scene's empty until it changes size. The
  engine tries its cut before it makes the scene; the check `blank` holds it
  and the page to that.
- The engine keeps ground, pictures and models whose address is unchanged, so
  whatever changes the content is in the address.
- It never asks again for a picture it was refused, so a map laid on the ground
  gets a new address each time, also when it is the same map.
- The page forgets everything when it is opened anew. It then says `ready`, and
  the app answers with the whole scene.
- A scene whose graphics were lost for good also looks settled. Whoever waits
  for a scene checks afterwards that it is still the same one.
- Nothing newer than Chrome 90 and Safari 15 can do. The build rewrites syntax
  only; what CesiumJS calls beyond that is in `src/older_webviews.ts`.
