// Opens the terrain page in headless Chromium and WebKit at a phone's size,
// served by the app's own server and told what to do in the app's own
// messages (serve.dart), and prints a verdict. Everything drawn is invented,
// so the pictures it leaves in shots/ may be looked at.
//
// Usage: node page_check.mjs [chromium|webkit] [check name]     (default: all)
// Exit code: 0 passed, 1 something failed, 2 it could not run here.
import { execFileSync, spawn } from 'node:child_process';
import { existsSync, mkdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const modules = process.env.PLAYWRIGHT_NODE_MODULES
  ?? '/home/devuser1/projects/thide-dankez-full/tests/lochviewer-page/node_modules';
// A machine without the tools cannot run the check, which is not the page
// failing it.
for (const [what, path] of [['npm ci', join(here, 'node_modules/esbuild')], ['Playwright', join(modules, 'playwright')]]) {
  if (existsSync(path)) continue;
  console.log(`not run: ${what} is missing, ${path} is not there`);
  process.exit(2);
}
const playwright = createRequire(join(modules, 'noop.js'))('playwright');
mkdirSync(join(here, 'shots'), { recursive: true });
execFileSync(process.execPath, [join(here, 'build.mjs'), '--check'], { stdio: 'inherit' });

const PHONE = { width: 412, height: 800 };
const SWIFTSHADER = ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'];

// ---- the app's side ----

const server = spawn('dart', ['run', 'tool/terrain_viewer/serve.dart'],
  { cwd: resolve(here, '../..'), stdio: ['pipe', 'pipe', 'inherit'] });
const lines = createInterface({ input: server.stdout })[Symbol.asyncIterator]();
let turn = Promise.resolve();
/** One order at a time: the answers come in the order of the questions. */
function ask(order) {
  const answer = turn.then(async () => {
    server.stdin.write(`${JSON.stringify(order)}\n`);
    return JSON.parse((await lines.next()).value).answer;
  });
  turn = answer.catch(() => {});
  return answer;
}

async function launch(name, args = SWIFTSHADER) {
  return playwright[name].launch(name === 'chromium' ? { args } : {});
}

/** A browser window with the app's side of the page: its channel and its messages. */
async function app(browser, { init, userAgent } = {}) {
  const page = await browser.newPage({ viewport: PHONE, hasTouch: true, ...(userAgent ? { userAgent } : {}) });
  const events = [], outside = [], errors = [], missing = [];
  await page.exposeFunction('terrainMessage', (text) => events.push(JSON.parse(text)));
  await page.addInitScript(() => { window.SpeleoLocTerrain = { postMessage: (text) => window.terrainMessage(text) }; });
  if (init) await page.addInitScript(init);
  let origin, site;
  await page.route((url) => url.protocol.startsWith('http') && url.origin !== origin, (route) => {
    outside.push(route.request().url());
    return route.abort();
  });
  page.on('pageerror', (error) => errors.push(String(error)));
  page.on('console', (message) => {
    if (/Content.Security.Policy/i.test(message.text())) errors.push(message.text().slice(0, 200));
  });
  page.on('response', (response) => {
    if (response.status() >= 400) missing.push(new URL(response.url()).pathname.split('/').slice(2).join('/'));
  });
  const it = {
    page, events, outside, errors, missing,
    async open(terrain) {
      const started = await ask({ do: 'start' });
      site = started.site;
      origin = new URL(started.page).origin;
      await page.goto(started.page);
      if (terrain) await it.say('open', { terrain });
    },
    async say(command, data = {}) {
      const text = await ask({ do: 'message', site, command, ...data });
      await page.evaluate((t) => window.speleolocTerrain.receive(t), text);
    },
    /** The next event of this type since `forget`; a failure ends the wait. */
    async event(type, seconds = 90) {
      for (let i = 0; i < seconds * 10; i++) {
        const found = events.find((e) => e.type === type || e.type === 'failed');
        if (found?.type === type) return found;
        if (found) throw new Error(`waiting for ${type}: failed ${found.code}: ${found.message}`);
        await page.waitForTimeout(100);
      }
      throw new Error(`no ${type} in ${seconds} s`);
    },
    forget() { events.length = 0; },
    settled: () => page.evaluate(async () => {
      const { engine } = window.speleolocTerrain.scene;
      for (let quiet = 0; quiet < 4;) {
        engine.requestRender();
        await new Promise((next) => setTimeout(next, 150));
        quiet = engine.isSettled() ? quiet + 1 : 0;
      }
    }),
    async camera(state) {
      await page.evaluate((c) => window.speleolocTerrain.scene.engine.setCamera(c), state);
      await it.settled();
    },
    shot: (name) => page.screenshot({ path: join(here, 'shots', `${name}.png`) }),
    async stop() { await ask({ do: 'stop', site }); },
  };
  return it;
}

/** Drops the graphics the way a phone does. */
const loseGraphics = () => {
  const canvas = document.querySelector('canvas');
  (canvas.getContext('webgl2') ?? canvas.getContext('webgl')).getExtension('WEBGL_lose_context').loseContext();
};

// ---- the checks ----

/** More, to tell a slow leak from caches filling up: ROUNDS=30. */
const ROUNDS = Number(process.env.ROUNDS ?? 10);

/** Of the pictures: the cell serve.dart converts and one more on each side. */
const [WEST, EAST] = [425, 428].map((column) => (column * 180) / 2 ** 9 - 180);
const LOX = 'test_cave.lox';
/** The invented cave is a few rooms; stretched, its shape can be measured in pixels. */
const BIG = { cave: LOX, scale: 20 };

/** What the scene shows now goes to the end of the page's `pictures`. */
const picture = (view) => view.page.evaluate(async () => {
  const { engine } = window.speleolocTerrain.scene;
  engine.requestRender();
  const picture = await createImageBitmap(await engine.captureImage());
  const canvas = Object.assign(document.createElement('canvas'), { width: picture.width, height: picture.height });
  const context = canvas.getContext('2d');
  context.drawImage(picture, 0, 0);
  (window.pictures ??= []).push(context.getImageData(0, 0, canvas.width, canvas.height));
});

/**
 * Of the ground alone, seen through and then cut: how much of it changed where
 * the cave's walls are due, and how much along the picture's edges, 0 to 1.
 */
async function opening(view, expected, ground) {
  await view.page.evaluate(() => { window.pictures = []; });
  await view.say('setCaveParts', { walls: false, line: false });
  for (const mode of ['overlay', 'cutaway']) {
    await view.say('setSurface', { mode });
    await view.settled();
    await picture(view);
  }
  await view.say('setCaveParts', { walls: true, line: true });
  return view.page.evaluate(({ corners, ground }) => {
    const [whole, cut] = window.pictures, { width, height } = whole;
    const { engine } = window.speleolocTerrain.scene, scale = width / document.querySelector('canvas').clientWidth;
    const changed = (x, y) => {
      const i = (Math.round(y) * width + Math.round(x)) * 4;
      return [0, 1, 2].some((k) => Math.abs(whole.data[i + k] - cut.data[i + k]) > 8);
    };
    const share = (points) => +(points.filter(([x, y]) => changed(x, y)).length / points.length).toFixed(3);
    const edges = [];
    for (let i = 0; i < 100; i++) for (const y of [2, height - 3]) edges.push([(i / 100) * width, y]);
    return {
      overCave: share(corners.map(([longitude, latitude, altitude]) => {
        const { x, y } = engine.positionToScreen({ longitude, latitude, height: altitude + ground });
        return [x * scale, y * scale];
      })),
      aside: share(edges),
    };
  }, { ...expected, ground });
}

/** Mean brightness of the walls as they are on the screen, 0 to 255. */
async function wallBrightness(view) {
  await view.page.evaluate(() => { window.pictures = []; });
  for (const walls of [false, true]) {
    await view.say('setCaveParts', { walls, line: false });
    await view.settled();
    await picture(view);
  }
  return view.page.evaluate(() => {
    const [without, walls] = window.pictures.map((p) => p.data);
    let sum = 0, count = 0;
    for (let i = 0; i < walls.length; i += 4) {
      const rgb = [0, 1, 2].map((k) => walls[i + k]);
      if (rgb.reduce((d, c, k) => d + Math.abs(c - without[i + k]), 0) <= 8) continue;
      sum += (rgb[0] + rgb[1] + rgb[2]) / 3;
      count++;
    }
    return Math.round(sum / count);
  });
}

/**
 * How well the walls on the screen cover the place the app's own arithmetic
 * has for them, 0 to 1, and how many of the line's legs are where it has them.
 */
async function coverage(view, expected, ground) {
  await view.page.evaluate(() => { window.pictures = []; });
  for (const [walls, line] of [[false, false], [true, false], [false, true]]) {
    await view.say('setCaveParts', { walls, line });
    await view.settled();
    await picture(view);
  }
  await view.say('setCaveParts', { walls: true, line: true });
  return view.page.evaluate(({ corners, triangles, legs, ground }) => {
    const { engine } = window.speleolocTerrain.scene;
    const [without, walls, line] = window.pictures;
    const { width, height } = without;
    const scale = width / document.querySelector('canvas').clientWidth;
    const at = ([longitude, latitude, altitude]) => {
      const p = engine.positionToScreen({ longitude, latitude, height: altitude + ground });
      return p ? [p.x * scale, p.y * scale] : [NaN, NaN];
    };
    const differs = (a, b, i) => Math.abs(a.data[i] - b.data[i]) + Math.abs(a.data[i + 1] - b.data[i + 1])
      + Math.abs(a.data[i + 2] - b.data[i + 2]) > 8;
    const canvas = Object.assign(document.createElement('canvas'), { width, height });
    const context = canvas.getContext('2d');
    const screen = corners.map(at);
    for (let i = 0; i < triangles.length; i += 3) {
      context.beginPath();
      for (let k = 0; k < 3; k++) context.lineTo(...screen[triangles[i + k]]);
      context.closePath();
      context.fill();
    }
    const wanted = context.getImageData(0, 0, width, height);
    let both = 0, either = 0;
    for (let i = 0; i < wanted.data.length; i += 4) {
      const drawn = differs(without, walls, i), due = wanted.data[i + 3] > 127;
      if (drawn && due) both++;
      if (drawn || due) either++;
    }
    const onLine = legs.filter(([from, to]) => {
      const a = at(from), b = at(to);
      const x = Math.round((a[0] + b[0]) / 2), y = Math.round((a[1] + b[1]) / 2);
      for (let dy = -2; dy <= 2; dy++) {
        for (let dx = -2; dx <= 2; dx++) if (differs(without, line, ((y + dy) * width + x + dx) * 4)) return true;
      }
      return false;
    }).length;
    return { walls: +(both / either).toFixed(3), wallPixels: either, legs: `${onLine}/${legs.length}` };
  }, { ...expected, ground });
}

/** The page's clock set off by some hours, for whatever the time of day decides. */
const hoursLater = (hours) => `(() => {
  const Real = Date, later = ${hours} * 3600e3;
  window.Date = class extends Real {
    constructor(...at) { super(...(at.length ? at : [Real.now() + later])); }
    static now() { return Real.now() + later; }
  };
})()`;

const checks = {
  /** The walls look the same at every hour, also after the graphics were lost and the scene built again. */
  async light({ browser, name, expect, facts }) {
    const views = [], shown = [];
    for (const hours of [0, 6, 12, 18]) {
      const view = await app(browser, { init: hoursLater(hours) });
      views.push(view);
      await view.open('whole');
      await view.event('groundDrawn');
      await view.say('setCave', { ...BIG, altitude: 1500 });
      await view.say('flyTo', { to: 'cave' });
      await view.event('caveDrawn');
      if (hours === 12) {
        view.forget();
        await view.page.evaluate(loseGraphics);
        await view.event('graphicsRecovered');
      }
      shown.push(await wallBrightness(view));
      await view.shot(`${name}-light-${hours}`);
      if (hours === 18) {
        await view.page.evaluate(() => window.speleolocTerrain.scene.engine.setLight('sun'));
        facts.withSun = await wallBrightness(view);
      }
    }
    facts.brightness = shown;
    expect(Math.min(...shown) > 40, `walls are dark: ${shown.join(', ')}`);
    expect(Math.max(...shown) - Math.min(...shown) < 6, `walls change with the hour: ${shown.join(', ')}`);
    return views;
  },

  /** Everything the screen asks for, on whole ground. */
  async view({ browser, name, expect, facts }) {
    const view = await app(browser);
    await view.open('whole');
    const drawn = await view.event('groundDrawn');
    facts.graphics = `WebGL ${drawn.webglVersion}, ${drawn.renderer}`;
    await view.shot(`${name}-area`);

    await view.say('setCave', { cave: LOX, onGround: true });
    await view.say('setEntrances', { cave: LOX });
    await view.say('flyTo', { to: 'cave' });
    const cave = await view.event('caveDrawn');
    const real = await ask({ do: 'expected', cave: LOX });
    facts.ground = `${cave.groundHeightM.toFixed(1)} m, invented ${real.ground.toFixed(1)} m`;
    expect(cave.walls === 'drawn', `walls ${cave.walls}`);
    expect(Math.abs(cave.groundHeightM - real.ground) < 4, `the cave stands at ${facts.ground}`);
    await view.shot(`${name}-cave`);
    const credits = await view.page.evaluate(() => document.querySelector('.cesium-widget-credits')?.textContent);
    expect(credits?.includes('Invented ground <of no place>'), `credit shown as "${credits}"`);
    const logos = await view.page.evaluate(() => document.querySelectorAll('.cesium-widget-credits img').length);
    expect(logos === 0, 'a logo is shown beside the credits');

    // Tapped where it is drawn.
    const entrance = await view.page.evaluate(([longitude, latitude, height]) =>
      window.speleolocTerrain.scene.engine.positionToScreen({ longitude, latitude, height }), [...real.pivot, cave.groundHeightM]);
    await view.page.touchscreen.tap(entrance.x, entrance.y);
    expect((await view.event('entranceTapped', 10)).id === 'main', 'another entrance was tapped');

    view.forget();
    await view.say('setCave', { cave: LOX, onGround: true, onTileBorder: true });
    const border = await ask({ do: 'expected', cave: LOX, onTileBorder: true });
    const { groundHeightM: onBorder } = await view.event('caveDrawn');
    expect(Math.abs(onBorder - border.ground) < 4, `between two tiles the ground is ${onBorder} m, not ${border.ground} m`);

    // Seen from far off first, a cave is set on finer ground on the way to it.
    view.forget();
    const [east, north] = real.pivot;
    await view.camera({ longitude: east, latitude: north, height: 400_000, heading: 0, pitch: -90, roll: 0 });
    await view.say('setCave', { cave: LOX, onGround: true });
    const far = (await view.event('caveDrawn')).groundHeightM;
    view.forget();
    await view.page.evaluate((c) => window.speleolocTerrain.scene.engine.setCamera(c, { animate: true }),
      { longitude: east, latitude: north, height: 5000, heading: 0, pitch: -90, roll: 0 });
    const near = (await view.event('caveDrawn')).groundHeightM;
    facts.fromFar = `${far.toFixed(1)} m, then ${near.toFixed(1)} m`;
    expect(Math.abs(far - real.ground) > 4 && Math.abs(near - real.ground) < 4, `from far off: ${facts.fromFar}`);

    // Walls and line together, however the cave is turned.
    facts.turned = {};
    for (const turn of [0, 37, 200]) {
      view.forget();
      await view.say('setCave', { ...BIG, turn, onGround: true });
      await view.say('flyTo', { to: 'cave' });
      const { groundHeightM } = await view.event('caveDrawn');
      const found = await coverage(view, await ask({ do: 'expected', ...BIG, turn }), groundHeightM);
      facts.turned[turn] = found;
      expect(found.walls > 0.9, `turned by ${turn}°, the walls are ${found.walls} where they belong`);
      expect(found.legs.split('/')[0] === found.legs.split('/')[1], `turned by ${turn}°, legs drawn in place: ${found.legs}`);
      await view.shot(`${name}-turned-${turn}`);
      if (turn === 37) {
        facts.judgedUnturned = await coverage(view, await ask({ do: 'expected', ...BIG, turn: 0 }), groundHeightM);
        expect(facts.judgedUnturned.walls < 0.5, 'this check would not notice walls left unturned');
      }
    }

    // Moved and turned under the finger, then put there for good.
    view.forget();
    await view.say('setCave', { ...BIG, altitude: 1500 });
    await view.say('flyTo', { to: 'cave' });
    expect((await view.event('caveDrawn')).groundHeightM === undefined, 'a surveyed cave was set on the ground');
    await view.say('setCorrection', { up: 25 });
    facts.lifted = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 1525 }), 0);
    expect(facts.lifted.walls > 0.9 && /^(\d+)\/\1$/.test(facts.lifted.legs), 'moved by hand, line or walls stayed behind');
    await view.say('setCorrection', { turn: 90 });
    await view.say('flyTo', { to: 'cave' });
    await view.page.waitForTimeout(3000);
    facts.byHand = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 1500, turn: 90 }), 0);
    expect(/^(\d+)\/\1$/.test(facts.byHand.legs), `turned by hand, legs in place: ${facts.byHand.legs}`);
    expect(facts.byHand.walls === 0, 'walls left behind by a turn are still drawn');

    // Looking down into the opening, then along the ground, where it closes.
    const [longitude, latitude] = real.pivot;
    view.forget();
    await view.say('setCave', { ...BIG, onGround: true });
    await view.say('flyTo', { to: 'cave' });
    const { groundHeightM: cutAt } = await view.event('caveDrawn');
    facts.opening = await opening(view, await ask({ do: 'expected', ...BIG }), cutAt);
    expect(facts.opening.overCave > 0.95, `cut away, ${facts.opening.overCave} of the ground over the cave is gone`);
    expect(facts.opening.aside < 0.05, `cut away, ${facts.opening.aside} of the ground around the cave changed`);
    facts.cutAway = await coverage(view, await ask({ do: 'expected', ...BIG }), cutAt);
    expect(facts.cutAway.walls > 0.9 && /^(\d+)\/\1$/.test(facts.cutAway.legs), 'cut away, the cave is not seen');
    const last = () => view.events.findLast((e) => e.type === 'surfaceState');
    expect(last()?.effective === 'cutaway', `cut away from above: ${JSON.stringify(last())}`);
    await view.shot(`${name}-cutaway`);
    await view.camera({ longitude, latitude: latitude - 0.05, height: real.ground + 500, heading: 0, pitch: -3, roll: 0 });
    expect(last()?.effective === 'overlay' && last()?.pausedBy === 'angle', `along the ground: ${JSON.stringify(last())}`);
    await view.shot(`${name}-horizon`);
    // A hole in the ground shows the sky, or nothing at all.
    facts.holesBelow = await view.page.evaluate(async () => {
      const picture = await createImageBitmap(await window.speleolocTerrain.scene.engine.captureImage());
      const canvas = Object.assign(document.createElement('canvas'), { width: picture.width, height: picture.height });
      const context = canvas.getContext('2d');
      context.drawImage(picture, 0, 0);
      const top = Math.round(picture.height * 0.6);
      const { data } = context.getImageData(0, top, picture.width, picture.height - top);
      const near = (i, colour) => colour.every((c, k) => Math.abs(data[i + k] - c) < 6);
      let holes = 0;
      for (let i = 0; i < data.length; i += 4) if (near(i, [0, 0, 0]) || near(i, [169, 188, 203])) holes++;
      return holes;
    });
    expect(facts.holesBelow === 0, `${facts.holesBelow} pixels without ground below the horizon`);
    await view.say('setSurface', { mode: 'overlay' });

    const layers = () => view.page.evaluate(() => window.speleolocTerrain.scene.engine.getImageryLayerIds().length);
    await view.say('setPictures', { pictures: 'none' });
    expect(await layers() === 0, 'the shading is still there');
    await view.say('setPictures', { pictures: 'shading' });
    expect(await layers() === 1, 'the shading did not come back');
    await view.say('setQuality', { quality: 'reduced' });
    await view.settled();
    await view.say('setQuality', { quality: 'standard' });
    await view.settled();

    // Nothing is drawn at rest, nor while the app is away.
    const frames = (work) => view.page.evaluate(async (move) => {
      const { engine } = window.speleolocTerrain.scene;
      let drawn = 0;
      const stop = engine.onBeforeRender(() => drawn++);
      if (move) engine.setCamera({ ...engine.getCamera(), heading: 90 });
      engine.requestRender();
      // On a busy machine the picture asked for here can take a while, and it
      // is not one drawn at rest.
      for (let i = 0; !move && drawn === 0 && i < 100; i++) await new Promise((next) => setTimeout(next, 100));
      await new Promise((next) => setTimeout(next, move ? 1000 : 300));
      if (!move) drawn = 0;
      await new Promise((next) => setTimeout(next, 3000));
      stop();
      return drawn;
    }, work);
    facts.framesAtRest = await frames(false);
    await view.say('suspend');
    facts.framesSuspended = await frames(true);
    await view.say('resume');
    await view.settled();
    facts.framesResumed = await frames(true);
    expect(facts.framesAtRest === 0, `${facts.framesAtRest} frames drawn at rest`);
    expect(facts.framesSuspended === 0, `${facts.framesSuspended} frames drawn while suspended`);
    expect(facts.framesResumed > 0, 'nothing drawn after resuming');

    // North up keeps the place.
    await view.say('flyTo', { to: 'north' });
    await view.page.waitForTimeout(3000);
    const heading = await view.page.evaluate(() => window.speleolocTerrain.scene.engine.getCamera().heading);
    expect(Math.min(heading, 360 - heading) < 1, `heading ${heading} after north up`);

    // Lost graphics come back by themselves, cave and all.
    view.forget();
    await view.page.evaluate(loseGraphics);
    await view.event('graphicsLost', 10);
    await view.event('graphicsRecovered');
    expect(view.events.some((e) => e.type === 'caveDrawn' && e.walls === 'drawn'), 'the cave did not come back');
    await view.shot(`${name}-after-loss`);

    view.forget();
    await view.say('setCave', { cave: null });
    await view.settled();
    expect(view.events.every((e) => e.type === 'surfaceState'), `taking the cave away: ${JSON.stringify(view.events)}`);
    // Over the outer edge of the pictures, which is a column of tiles too.
    await view.camera({ longitude: EAST - 0.001, latitude: real.pivot[1], height: 8000, heading: 0, pitch: -90, roll: 0 });
    // Around the area pictures end two zooms earlier, and asking for more is
    // answered 404. Asking beside what the pictures cover is a mistake.
    const pictures = view.missing.filter((path) => path.startsWith('pictures/')).map((path) => path.split('/').slice(2).map(Number));
    const beside = pictures.filter(([z, x]) => x * 360 / 2 ** z - 180 >= EAST || (x + 1) * 360 / 2 ** z - 180 <= WEST);
    facts.missingPictures = pictures.length;
    expect(beside.length === 0, `pictures asked for beside the area: ${beside.slice(0, 5).map((id) => id.join('/')).join(' ')}`);
    return [view];
  },

  /** A map over half of the ground: there it hides the shading, beside it and where it has no picture the shading stays. */
  async map({ browser, name, expect, facts }) {
    const view = await app(browser);
    await view.open('whole');
    await view.event('groundDrawn');
    const [longitude, latitude] = (await ask({ do: 'expected', cave: LOX })).pivot;
    const above = { longitude: longitude - 0.003, latitude, height: 12_000, heading: 0, pitch: -90, roll: 0 };
    /** How red the left and the right of the picture are, 0 to 1. */
    const red = async () => {
      await view.settled();
      await view.page.evaluate(() => { window.pictures = []; });
      await picture(view);
      return view.page.evaluate(() => {
        const { data, width, height } = window.pictures[0], share = [0, 0];
        for (let y = 0; y < height; y += 4) {
          for (let x = 0; x < width; x += 4) {
            const i = (y * width + x) * 4, half = x < width / 2 ? 0 : 1;
            if (Math.abs(x - width / 2) > width / 20 && data[i] > 3 * data[i + 1] && data[i] > 60) share[half]++;
          }
        }
        return share.map((n) => +(n / ((height / 4) * (width / 8) * 0.9)).toFixed(2));
      });
    };
    const west = ([left, right]) => left > 0.95 && right < 0.05;
    const credits = () => view.page.evaluate(() => document.querySelector('.cesium-widget-credits')?.textContent);
    await view.camera(above);
    facts.without = await red();
    expect(facts.without[0] < 0.05, 'the shading passes for the map');
    await view.say('setMap', { map: 'half' });
    facts.with = await red();
    expect(west(facts.with), `with the map, red is ${facts.with}`);
    facts.credits = await credits();
    expect(facts.credits.includes('Invented map <of nobody>') && facts.credits.includes('Invented ground <of no place>'), `credits: ${facts.credits}`);
    await view.say('setEntrances', { cave: LOX });
    await view.settled();
    await view.shot(`${name}-map`);

    // On top still, once the shading or the ground was put there after it.
    await view.say('setPictures', { pictures: 'none' });
    await view.say('setPictures', { pictures: 'shading' });
    facts.shadingAgain = await red();
    expect(west(facts.shadingAgain), `the shading given again, red is ${facts.shadingAgain}`);
    await view.say('open', { terrain: 'holes' });
    await view.camera(above);
    facts.otherGround = await red();
    expect(west(facts.otherGround), `on other ground, red is ${facts.otherGround}`);
    view.forget();
    await view.page.evaluate(loseGraphics);
    await view.event('graphicsRecovered');
    facts.afterLoss = await red();
    expect(west(facts.afterLoss), `after a loss, red is ${facts.afterLoss}`);

    await view.say('setMap', { map: 'refused' });
    facts.refused = await red();
    expect(facts.refused[0] < 0.05, `a map without pictures leaves red ${facts.refused}`);
    await view.shot(`${name}-map-refused`);
    // Refused once, it is asked again when it is given again.
    await view.say('setMap', { map: 'half' });
    expect(west(await red()), 'the map did not come back');
    await view.say('setMap', { map: null });
    facts.gone = await red();
    expect(facts.gone[0] < 0.05, 'the map taken away is still there');
    expect(!(await credits()).includes('Invented map'), 'the map taken away is still credited');
    return [view];
  },

  /** Around a rectangle of finer ground the finest pictures are missing: there the coarser ones stay, as without the rectangle. */
  async finer({ browser, name, expect, facts }) {
    const view = await app(browser);
    await view.open();
    const [, south, east, north] = await ask({ do: 'part' });
    // Its eastern edge down the middle of the screen, from near enough to want the finest pictures.
    const above = { longitude: east, latitude: (south + north) / 2, height: 4500, heading: 0, pitch: -90, roll: 0 };
    await view.page.evaluate(() => { window.pictures = []; });
    const wanted = (z) => view.missing.filter((path) => path.startsWith('pictures/') && path.split('/')[2] === String(z)).length;
    for (const [terrain, pictures] of [['whole', 'none'], ['whole', 'shading'], ['finer', 'shading']]) {
      view.forget();
      await view.say('open', { terrain });
      await view.event('groundDrawn');
      await view.say('setPictures', { pictures });
      await view.camera(above);
      await picture(view);
      facts[`${terrain} ${pictures}`] = `missing of zoom 13 and 14: ${wanted(13)}, ${wanted(14)}`;
      await view.shot(`${name}-finer-${terrain}-${pictures}`);
    }
    expect(wanted(13) + wanted(14) > 0, 'the finest pictures were not wanted beside the rectangle, so this shows nothing');
    /** How far one picture is from another in the left and the right half, 0 to 255. */
    const apart = (a, b) => view.page.evaluate(([a, b]) => {
      const one = window.pictures[a], other = window.pictures[b], { width, height } = one, sum = [0, 0], count = [0, 0];
      for (let y = 0; y < height; y += 2) {
        for (let x = 0; x < width; x += 2) {
          // The credits are in the lowest rows, and the edge is a strip.
          if (Math.abs(x - width / 2) < width / 20 || y > height * 0.9) continue;
          const i = (y * width + x) * 4, half = x < width / 2 ? 0 : 1;
          for (let k = 0; k < 3; k++) sum[half] += Math.abs(one.data[i + k] - other.data[i + k]) / 3;
          count[half]++;
        }
      }
      return sum.map((s, half) => +(s / count[half]).toFixed(2));
    }, [a, b]);
    facts.inside_outside = { shadingOrNone: await apart(0, 1), finerOrNot: await apart(1, 2) };
    const { shadingOrNone, finerOrNot } = facts.inside_outside;
    expect(shadingOrNone[1] > 10, 'the shading cannot be told from bare ground here');
    expect(finerOrNot[1] < shadingOrNone[1] / 10, `beside the rectangle the picture is another by ${finerOrNot[1]}`);
    expect(finerOrNot[0] > finerOrNot[1] * 3, 'inside the rectangle no finer picture is drawn');
    return [view];
  },

  /** Finer ground in the middle of the usual: it is used, the cave stands on it, and nothing opens along its border. */
  async fineBorder({ browser, name, expect, facts }) {
    const view = await app(browser);
    const asked = new Set();
    view.page.on('response', (response) => {
      const level = /\/(\d+)\/\d+\/\d+\.terrain$/.exec(response.url())?.[1];
      if (level && response.status() === 200) asked.add(+level);
    });
    await view.open('finerAroundCave');
    await view.say('setCave', { cave: LOX, onGround: true });
    await view.say('setEntrances', { cave: LOX });
    await view.say('flyTo', { to: 'cave' });
    await view.event('groundDrawn');
    const cave = await view.event('caveDrawn');
    await view.settled();
    await view.shot(`${name}-fine-cave`);
    facts.levels = `to ${Math.max(...asked)}`;
    facts.stands = cave.groundHeightM;
    expect(asked.has(15), `ground was asked for ${facts.levels} only`);

    // Along the western border of the finer ground, from above and aslant.
    const unit = 180 / 2 ** 13, border = (426 * 16 + 7) * unit - 180;
    const latitude = (384 * 16 + 8.5) * unit - 90;
    const empty = async () => {
      await view.page.evaluate(() => { window.pictures = []; });
      await picture(view);
      return view.page.evaluate(() => {
        const { data } = window.pictures[0];
        let gone = 0;
        for (let i = 0; i < data.length; i += 4) {
          const near = (colour) => colour.every((c, k) => Math.abs(data[i + k] - c) < 4);
          if (near([0, 0, 0]) || near([169, 188, 203])) gone++;
        }
        return gone;
      });
    };
    facts.empty = [];
    for (const [height, pitch, south] of [[3500, -90, 0], [2700, -50, 0.004], [6000, -60, 0.02]]) {
      await view.camera({ longitude: border, latitude: latitude - south, height, heading: 0, pitch, roll: 0 });
      facts.empty.push(await empty());
      await view.shot(`${name}-fine-border-${height}`);
    }
    expect(facts.empty.every((n) => n === 0), `pixels without ground: ${facts.empty}`);
    return [view];
  },

  /** Graphics that cannot cut the ground, as in the Android emulators: it says so, and the cave stays in sight. */
  async uncut({ browser, name, expect, facts }) {
    const view = await app(browser, {
      // What their driver answers; in the library's own shader and in every copy.
      // Not as a plain 0, which a compiler would see through and drop the textures.
      init: () => {
        const { shaderSource } = WebGL2RenderingContext.prototype;
        WebGL2RenderingContext.prototype.shaderSource = function (shader, source) {
          shaderSource.call(this, shader, source.replaceAll('textureSize(gridCellIndicesTexture, 0)', 'min(textureSize(gridCellIndicesTexture, 0), ivec2(0))'));
        };
      },
    });
    await view.open('whole');
    await view.say('setCave', { ...BIG, onGround: true });
    await view.say('flyTo', { to: 'cave' });
    const { groundHeightM } = await view.event('caveDrawn');
    // From above, where the opening would not be closed for the angle.
    const [longitude, latitude] = (await ask({ do: 'expected', cave: LOX })).pivot;
    await view.camera({ longitude, latitude, height: groundHeightM + 1500, heading: 0, pitch: -88, roll: 0 });
    await view.say('setSurface', { mode: 'cutaway' });
    await view.settled();
    const state = view.events.findLast((e) => e.type === 'surfaceState');
    expect(state?.cutawayAvailable === false && state.effective === 'overlay', `said of the ground: ${JSON.stringify(state)}`);
    facts.cave = await coverage(view, await ask({ do: 'expected', ...BIG }), groundHeightM);
    expect(facts.cave.walls > 0.9 && /^(\d+)\/\1$/.test(facts.cave.legs), 'the cave went out of sight');
    await view.shot(`${name}-uncut`);
    return [view];
  },

  /**
   * No drawing surface is made after the scene's: in some WebViews that leaves
   * the scene's empty. And where the picture stays empty all the same, the
   * page says so and does not report the ground as drawn.
   */
  async blank({ browser, name, expect, facts }) {
    const surfaces = () => {
      const { getContext } = HTMLCanvasElement.prototype;
      const seen = new Set();
      window.surfaces = [];
      HTMLCanvasElement.prototype.getContext = function (kind, ...more) {
        const context = getContext.call(this, kind, ...more);
        if (context && /webgl/.test(kind) && !seen.has(this)) {
          seen.add(this);
          window.surfaces.push(this);
        }
        return context;
      };
    };
    const good = await app(browser, { init: surfaces });
    await good.open('whole');
    await good.event('groundDrawn');
    await good.say('setCave', { cave: LOX, onGround: true });
    await good.say('setSurface', { mode: 'cutaway' });
    await good.event('caveDrawn');
    facts.surfaces = await good.page.evaluate(() => window.surfaces.map((s) => (s.isConnected ? 'scene' : 'trial')));
    expect(facts.surfaces.join() === 'trial,scene', `drawing surfaces in this order: ${facts.surfaces}`);

    const empty = await app(browser, {
      // Whatever goes to the screen is lost, what goes to textures is not.
      init: () => {
        const { prototype } = WebGL2RenderingContext;
        for (const draw of ['drawArrays', 'drawElements']) {
          const real = prototype[draw];
          prototype[draw] = function (...how) {
            if (!this.canvas.isConnected || this.getParameter(this.FRAMEBUFFER_BINDING)) real.apply(this, how);
          };
        }
      },
    });
    await empty.open('whole');
    for (let i = 0; i < 600 && !empty.events.some((e) => /failed|groundDrawn/.test(e.type)); i++) {
      await empty.page.waitForTimeout(100);
    }
    await empty.shot(`${name}-blank`);
    facts.empty = empty.events.filter((e) => /failed|groundDrawn/.test(e.type)).map((e) => e.code ?? e.type).join();
    expect(facts.empty === 'drawing', `an empty picture is reported as ${facts.empty || 'nothing'}`);
    return [good, empty];
  },

  /** Lost again while the scene is being built anew: the end, and never reported as recovered. */
  async secondLoss({ browser, expect, facts }) {
    const view = await app(browser);
    await view.open('whole');
    await view.event('groundDrawn');
    await view.page.evaluate(async (lose) => {
      const { scene } = window.speleolocTerrain, again = eval(`(${lose})`), before = scene.built;
      again();
      // The new scene complete, and not yet reported: the moment a page that
      // only asks whether it is settled would call a dead one recovered.
      while (scene.built === before || !scene.engine.isSettled()) await new Promise((next) => setTimeout(next, 5));
      again();
    }, String(loseGraphics)).catch((error) => { throw new Error(`could not time the second loss: ${error}`); });
    await view.page.waitForTimeout(12_000);
    facts.events = view.events.filter((e) => /graphics|failed/.test(e.type)).map((e) => e.code ?? e.type).join();
    expect(facts.events === 'graphicsLost,graphicsLost' && view.events.at(-1).type === 'failed',
      `two losses reported as ${facts.events}, last ${view.events.at(-1).type}`);
    return [view];
  },

  /** What the app asks for while the ground, or a cave's line, is still on its way is not lost, and not taken for the wrong cave. */
  async early({ browser, name, expect, facts }) {
    const views = [];
    const real = await ask({ do: 'expected', cave: LOX });
    const whole = ({ walls, legs }) => walls > 0.9 && /^(\d+)\/\1$/.test(legs);
    // The ground replaced meanwhile is answered late, or, asked for too late, not at all.
    for (const served of [true, false]) {
      const view = await app(browser);
      views.push(view);
      await view.open();
      let release, asked;
      const held = new Promise((done) => { release = done; }), begun = new Promise((done) => { asked = done; });
      await view.page.route('**/layer.json', async (route) => {
        const answer = served ? await route.fetch() : undefined;
        asked();
        await held;
        await (answer ? route.fulfill({ response: answer }) : route.continue());
      });
      await view.say('open', { terrain: 'whole' });
      await begun;
      await view.say('open', { terrain: 'holes' });
      await view.say('setCave', { ...BIG, altitude: 1500 });
      await view.say('setCorrection', { up: 25 });
      await view.say('setEntrances', { cave: LOX });
      await view.say('flyTo', { to: 'cave' });
      release();
      await view.event('caveDrawn');
      await view.event('groundDrawn');
      const which = served ? 'late' : 'refused';
      facts[which] = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 1525 }), 0);
      expect(whole(facts[which]), `${which}: the cave is not where its early correction puts it`);
      // What the replaced ground leaves behind: CesiumJS takes a 404 for
      // ground of an older kind, and looks for the picture of its water.
      view.missing.length = 0;
      if (!served) view.errors.splice(0, view.errors.length, ...view.errors.filter((e) => !/Event\]?$/.test(e)));

      if (served) {
        // A correction for the cave on its way leaves the one still drawn alone.
        let arrive;
        const lines = new Promise((done) => { arrive = done; });
        await view.page.route('**/lines.json', async (route) => { await lines; await route.continue(); });
        view.forget();
        await view.say('setCave', { ...BIG, altitude: 1700 });
        await view.say('setCorrection', { up: 50 });
        await view.settled();
        facts.before = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 1525 }), 0);
        expect(whole(facts.before), 'the cave still drawn was moved by the correction of the next');
        arrive();
        await view.event('caveDrawn');
        await view.say('flyTo', { to: 'cave' });
        await view.page.waitForTimeout(3000);
        facts.after = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 1750 }), 0);
        expect(whole(facts.after), 'the next cave is not where its early correction puts it');
      }

      // A cave that cannot be read is named: the app may have gone on to another.
      await view.page.route('**/lines.json', (route) => route.abort());
      view.forget();
      await view.say('setCave', { cave: LOX, onGround: true });
      const current = await view.page.evaluate(() => window.speleolocTerrain.scene.wanted.cave.id);
      for (let i = 0; i < 100 && view.events.length === 0; i++) await view.page.waitForTimeout(100);
      const failed = view.events.find((e) => e.type === 'failed');
      expect(failed?.code === 'cave' && failed.cave === current, `an unreadable cave: ${JSON.stringify(failed)}, not ${current}`);

      // The entrances given early are there to be tapped.
      const [longitude, latitude] = real.pivot;
      await view.camera({ longitude, latitude, height: real.ground + 1500, heading: 0, pitch: -90, roll: 0 });
      const entrance = await view.page.evaluate(([lon, lat]) => {
        const { engine } = window.speleolocTerrain.scene;
        return engine.positionToScreen({ longitude: lon, latitude: lat, height: engine.groundHeight(lon, lat) });
      }, real.pivot);
      view.forget();
      await view.page.touchscreen.tap(entrance.x, entrance.y);
      expect((await view.event('entranceTapped', 10)).id === 'main', 'another entrance was tapped');
      await view.shot(`${name}-early-${which}`);
    }
    return views;
  },

  /** Where no ground arrives under a cave that stands on it, the page says so and draws no cave, until there is some. */
  async noGround({ browser, name, expect, facts }) {
    const view = await app(browser);
    await view.open('whole');
    await view.event('groundDrawn');
    const real = await ask({ do: 'expected', cave: LOX });
    const known = (yes) => view.page.evaluate((yes) => {
      const { engine } = window.speleolocTerrain.scene;
      if (yes) delete engine.groundHeightIfDrawn; else engine.groundHeightIfDrawn = () => undefined;
    }, yes);
    await known(false);
    view.forget();
    await view.say('setCave', { ...BIG, onGround: true });
    await view.say('flyTo', { to: 'cave' });
    await view.event('caveWaits');
    // Moved by hand meanwhile it is still not drawn, and stands there later.
    await view.say('setCorrection', { up: 30 });
    const [longitude, latitude] = real.pivot;
    const above = { longitude, latitude, height: real.ground + 2500, heading: 0, pitch: -90, roll: 0 };
    await view.camera(above);
    expect(!view.events.some((e) => e.type === 'caveDrawn'), 'a cave without ground is said to be drawn');
    facts.without = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 30 }), 0);
    const atGround = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 30 }), real.ground);
    expect(facts.without.legs.startsWith('0/') && atGround.legs.startsWith('0/') && facts.without.walls === 0,
      `without ground the cave is drawn: ${JSON.stringify([facts.without, atGround])}`);
    await view.shot(`${name}-no-ground`);

    await known(true);
    await view.camera({ ...above, height: above.height - 100 });
    const { groundHeightM } = await view.event('caveDrawn');
    expect(Math.abs(groundHeightM - real.ground) < 4, `on ground at last the cave stands at ${groundHeightM} m, not ${real.ground} m`);
    facts.later = await coverage(view, await ask({ do: 'expected', ...BIG, altitude: 30 }), groundHeightM);
    expect(facts.later.walls > 0.9 && /^(\d+)\/\1$/.test(facts.later.legs), 'on ground at last, the cave is not where it belongs');
    return [view];
  },

  /** Tiles that are missing give way to coarser ground, whether the area says so or not. */
  async holes({ browser, name, expect, facts }) {
    const real = await ask({ do: 'expected', cave: LOX });
    const views = [];
    for (const terrain of ['holes', 'damaged']) {
      const view = await app(browser);
      views.push(view);
      await view.open(terrain);
      await view.event('groundDrawn');
      const [longitude, latitude] = real.pivot;
      await view.camera({ longitude, latitude: latitude - 0.03, height: real.ground + 2500, heading: 0, pitch: -35, roll: 0 });
      const heights = await view.page.evaluate(([lon, lat]) => {
        const { engine } = window.speleolocTerrain.scene, found = [];
        for (let i = -4; i <= 4; i++) for (let k = -4; k <= 4; k++) found.push(engine.groundHeight(lon + i * 0.004, lat + k * 0.004));
        return found;
      }, real.pivot);
      const tiles = view.missing.filter((path) => path.startsWith('terrain/')), asked = tiles.length;
      facts[terrain] = { missingAskedFor: tiles.map((path) => path.split('/').slice(2).join('/')).join(' '), lowest: Math.round(Math.min(...heights)), highest: Math.round(Math.max(...heights)) };
      expect(Math.min(...heights) > 100, `${terrain}: ground at ${Math.min(...heights)} m`);
      expect(terrain === 'holes' ? asked === 0 : asked > 0, `${terrain}: ${asked} missing tiles asked for`);
      await view.shot(`${name}-${terrain}`);
      view.missing.length = 0;
    }
    return views;
  },

  /** Ten views one after the other in one WebView, parked on the blank page between them. */
  async rounds({ browser, name, expect, facts }) {
    const view = await app(browser);
    const session = name === 'chromium' ? await view.page.context().newCDPSession(view.page) : undefined;
    const used = async () => {
      await session?.send('HeapProfiler.collectGarbage');
      const heap = session ? (await session.send('Runtime.getHeapUsage')).usedSize / 1e6 : 0;
      return { heapMb: Math.round(heap), browserMb: memoryOf(name) };
    };
    const sizes = [];
    for (let round = 0; round < ROUNDS; round++) {
      view.forget();
      await view.open('whole');
      await view.say('setCave', { cave: LOX, onGround: true });
      await view.say('flyTo', { to: 'cave' });
      await view.event('caveDrawn');
      await view.page.goto('about:blank');
      await view.stop();
      await view.page.waitForTimeout(500);
      sizes.push(await used());
    }
    facts.after = sizes.map((s) => `${s.heapMb}/${s.browserMb}`).join(' ');
    // The first rounds fill the browser's own caches.
    expect(sizes.at(-1).heapMb <= sizes[2].heapMb + 5, `script memory grew: ${facts.after}`);
    return [view];
  },

  /** What the oldest WebViews the page is built for do not have is taken away. */
  async oldest({ browser, expect, facts }) {
    const view = await app(browser, {
      init: () => {
        for (const name of ['at', 'findLast', 'findLastIndex', 'toReversed', 'toSorted', 'toSpliced', 'with']) {
          delete Array.prototype[name];
          for (const type of [Float32Array, Uint8Array]) delete Object.getPrototypeOf(type).prototype[name];
        }
        delete String.prototype.at;
        for (const name of ['hasOwn', 'groupBy']) delete Object[name];
        delete Promise.withResolvers;
        delete window.structuredClone;
      },
    });
    await view.open('whole');
    await view.say('setCave', { cave: LOX, onGround: true });
    facts.walls = (await view.event('caveDrawn')).walls;
    expect(facts.walls === 'drawn', `walls ${facts.walls}`);
    return [view];
  },

  /** A WebView the page cannot run in, and a phone without graphics, each say so. Only Chromium can be started without graphics. */
  async refusals({ name, expect, facts }) {
    if (name !== 'chromium') return null;
    const old = await launch(name);
    const none = await launch(name, ['--disable-3d-apis']);
    try {
      const before = await app(old, { userAgent: 'Mozilla/5.0 (Linux; Android 11) AppleWebKit/537.36 Chrome/83.0.4103.106 Mobile Safari/537.36' });
      await before.open();
      await before.page.waitForTimeout(500);
      facts.old = before.events.map((e) => e.code ?? e.type).join();
      expect(facts.old === 'tooOld', `an old WebView said ${facts.old}`);
      const blind = await app(none);
      await blind.open('whole');
      await blind.page.waitForTimeout(3000);
      facts.withoutGraphics = blind.events.map((e) => e.code ?? e.type).join();
      expect(facts.withoutGraphics === 'ready,graphicsUnsupported', `without graphics: ${facts.withoutGraphics}`);
    } finally {
      await old.close();
      await none.close();
    }
    return [];
  },
};

/** Resident memory of the browsers of this kind that this check started, in MB. */
function memoryOf(name) {
  const rows = execFileSync('ps', ['-eo', 'pid,ppid,rss']).toString().trim().split('\n').slice(1)
    .map((row) => row.trim().split(/\s+/).map(Number));
  const mine = new Set([browserPids.get(name)]);
  for (let grew = true; grew;) {
    grew = false;
    for (const [pid, parent] of rows) if (mine.has(parent) && !mine.has(pid)) grew = !!mine.add(pid);
  }
  return Math.round(rows.filter(([pid]) => mine.has(pid)).reduce((sum, [, , rss]) => sum + rss, 0) / 1000);
}
const browserPids = new Map();

async function run(name, check) {
  const failures = [], facts = {};
  const expect = (ok, text) => { if (!ok) failures.push(text); };
  const started = Date.now();
  let browser;
  try {
    const before = childPids();
    browser = await launch(name);
    if (check === 'rounds') browserPids.set(name, childPids().find((pid) => !before.includes(pid)));
    const views = await checks[check]({ browser, name, expect, facts });
    if (!views) return { title: `${name} ${check}`, failures, facts, notRun: true };
    for (const view of views) {
      expect(view.outside.length === 0, `requests to other hosts: ${view.outside.join(', ')}`);
      expect(view.errors.length === 0, `page errors: ${[...new Set(view.errors)].slice(0, 3).join(' | ')}`);
      const missing = view.missing.filter((path) => !path.startsWith('pictures/'));
      expect(missing.length === 0, `not served: ${[...new Set(missing)].slice(0, 5).join(', ')}`);
    }
  } catch (error) {
    failures.push(String(error));
  } finally {
    await browser?.close();
  }
  return { title: `${name} ${check} (${Math.round((Date.now() - started) / 1000)} s)`, failures, facts };
}

function childPids() {
  return execFileSync('ps', ['-o', 'pid=', '--ppid', String(process.pid)]).toString().trim().split(/\s+/).map(Number);
}

if (!JSON.parse((await lines.next()).value).ready) throw new Error('serve.dart did not start');
const [only, one] = [process.argv.find((a) => playwright[a]), process.argv.find((a) => a in checks)];
let failed = 0;
for (const name of only ? [only] : ['chromium', 'webkit']) {
  for (const check of one ? [one] : Object.keys(checks)) {
    const { title, failures, facts, notRun } = await run(name, check);
    console.log(`${title}: ${notRun ? 'not run here' : failures.length ? 'FAIL' : 'pass'}`);
    for (const failure of failures) console.log(`  - ${failure}`);
    console.log(`  ${JSON.stringify(facts)}`);
    failed += failures.length;
  }
}
server.stdin.end();
process.exitCode = failed ? 1 : 0;
