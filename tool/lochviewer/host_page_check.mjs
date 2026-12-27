// Plays the app's messages at the LochViewer host page in headless Chromium
// and WebKit, served the way the app serves it — the page, the vendored
// library and one survey file from a loopback port — and prints a verdict:
// what the page reported over its channel, whether it answered every command
// (or said it cannot), whether the strip's "open the full viewer" hands over
// a state the full page (full.html) continues from, whether a destroyed viewer
// left anything behind, and how many requests left the loopback origin.
//
// It prints counts and protocol messages, never a survey's contents, so it can
// be pointed at a real model. A screenshot is only written when asked for, and
// only an invented fixture should be screenshotted.
//
// Usage:
//   node tool/lochviewer/host_page_check.mjs [--model <file>] [--browser chromium|webkit]
//                                            [--lang ro] [--screenshot <png>]
// Without --browser both run. Playwright is taken from PLAYWRIGHT_NODE_MODULES,
// else from the first of a few checkouts on this machine that has it.
// Exit codes: 0 pass, 1 fail, 2 could not run.
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { extname, join, normalize, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(fileURLToPath(import.meta.url), '../../..');
const args = process.argv.slice(2);
const option = (name, fallback) => {
  const at = args.indexOf(name);
  return at >= 0 ? args[at + 1] : fallback;
};
const modelPath = resolve(option('--model', join(root, 'test_data/cave_models/test_cave.lox')));
const lang = option('--lang', 'en');
const screenshot = option('--screenshot', null);
const browsers = option('--browser', null) ? [option('--browser', null)] : ['chromium', 'webkit'];

// Checkouts come and go; the browsers Playwright downloads are shared, and an
// older Playwright may not start the WebKit a newer one installed, so the
// newest-looking candidates come first.
const candidates = process.env.PLAYWRIGHT_NODE_MODULES
  ? [process.env.PLAYWRIGHT_NODE_MODULES]
  : ['/home/devuser1/projects/silexgis/silexgis/client/node_modules',
    '/home/devuser1/projects/thide-dankez-full/tests/lochviewer-page/node_modules',
    '/home/devuser1/projects/dankez-caveview/node_modules'];
let playwright;
for (const modules of candidates) {
  try {
    playwright = createRequire(join(modules, 'noop.js'))('playwright');
    break;
  } catch {
    // The next one.
  }
}
if (!playwright) {
  console.log(`could not load Playwright from ${candidates.join(', ')}`);
  process.exit(2);
}

const libraryDirs = readdirSync(join(root, 'assets/lochviewer'))
  .filter((d) => d.startsWith('v') && statSync(join(root, 'assets/lochviewer', d)).isDirectory());
if (libraryDirs.length !== 1) {
  console.log(`expected one vendored LochViewer release, found ${libraryDirs.length}`);
  process.exit(2);
}
const libraryDir = join(root, 'assets/lochviewer', libraryDirs[0]);
const hostDir = join(root, 'assets/lochviewer/host');
const modelName = `model${extname(modelPath).toLowerCase()}`;
// The types the app's server gives (ModelViewerAssetServer); a module script
// or worker served as anything but JavaScript is refused.
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css',
  '.json': 'application/json', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.png': 'image/png' };

function fileUnder(dir, rest) {
  const path = normalize(join(dir, rest));
  return path.startsWith(dir + sep) ? path : null;
}

// The strip's control, by the name the viewer gives it in each language the
// app passes.
const OPEN_FULL = { en: 'Open the full viewer', ro: 'Deschide vizualizatorul complet' };

// The strip's switch to the longer toolbar, and that toolbar's way back.
const SLIM_TOOLBAR = { en: 'Slim toolbar', ro: 'Bara de unelte subțire' };
const SMALL_STRIP = { en: 'Back to the small strip', ro: 'Înapoi la banda mică' };

// The full interface's language buttons, each titled in its own language
// (their text is the two-letter code).
const LANGUAGE_BUTTONS = ['Slovenčina', 'English', 'Deutsch', 'Français', 'Română'];

// A file of the model's kind that no reader can take.
const BROKEN = '/t/model/broken' + extname(modelPath).toLowerCase();

const server = createServer((request, response) => {
  const url = new URL(request.url, 'http://127.0.0.1');
  if (url.pathname === BROKEN) {
    response.writeHead(200, { 'content-type': 'application/octet-stream' });
    response.end(Buffer.alloc(4096, 0x5a));
    return;
  }
  let path = null;
  if (url.pathname === `/t/model/${modelName}`) path = modelPath;
  else if (url.pathname.startsWith('/t/host/')) path = fileUnder(hostDir, url.pathname.slice(8));
  else if (url.pathname.startsWith('/t/lochviewer/')) path = fileUnder(libraryDir, url.pathname.slice(14));
  try {
    if (path === null || !statSync(path).isFile()) throw new Error('none');
    response.writeHead(200, { 'content-type': TYPES[extname(path)] ?? 'application/octet-stream' });
    response.end(readFileSync(path));
  } catch {
    response.writeHead(404);
    response.end();
  }
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const origin = `http://127.0.0.1:${server.address().port}`;

// Every command of the app's protocol, as the app would send it.
const STATION = '__no_such_station__';
const COMMANDS = [
  { type: 'setView', view: 'plan' },
  { type: 'focusStation', station: STATION, span: 20 },
  { type: 'highlight', station: STATION },
  { type: 'highlight', station: null },
  { type: 'getStation', station: STATION },
  { type: 'listStations' },
  { type: 'setMarks', marks: [{ id: 'p1', station: STATION, label: 'Mapped place', color: '#ff9800' }] },
  { type: 'showSplayPicker', station: STATION },
  { type: 'hideSplayPicker' },
  { type: 'setPerson', id: 'trip', station: STATION, label: 'Me', color: '#00bcd4', duration: 600 },
  { type: 'removePerson', id: 'trip' },
  { type: 'setTrail', id: 't', stations: [STATION, STATION], color: '#00bcd4', progress: 1 },
  { type: 'setTrailProgress', id: 't', progress: 0.5 },
  { type: 'removeTrail', id: 't' },
  { type: 'setStationMedia', media: {} },
];
// What a page that carries a command out answers it with, for a station the
// model does not have; null where it answers nothing.
const ANSWERS = {
  focusStation: (m) => m.type === 'error' && m.code === 'notFound',
  getStation: (m) => m.type === 'error' && m.code === 'notFound',
  listStations: (m) => m.type === 'stations' && Array.isArray(m.names),
  setMarks: (m) => m.type === 'marksResolved',
  showSplayPicker: (m) => m.type === 'splayPickerEmpty' || m.type === 'error',
  setTrail: (m) => m.type === 'trailInfo',
};

async function run(which) {
  const failures = [];
  const fail = (what) => failures.push(what);
  let browser;
  try {
    browser = await playwright[which].launch(which === 'chromium'
      ? { args: ['--enable-unsafe-swiftshader', '--use-angle=swiftshader', '--ignore-gpu-blocklist'] }
      : {});
  } catch (error) {
    console.log(`${which}: could not start: ${error.message.split('\n')[0]}`);
    return null;
  }
  const context = await browser.newContext({ viewport: { width: 412, height: 780 }, hasTouch: true });
  // Nothing may leave the page's origin: every such request is refused and
  // counted, and the page's own record of what it loaded is swept at the end.
  const offOrigin = [];
  await context.route('**/*', (route) => {
    const url = route.request().url();
    if (url.startsWith(origin) || url.startsWith('blob:') || url.startsWith('data:')) return route.continue();
    offOrigin.push(url);
    return route.abort();
  });
  const page = await context.newPage();
  // What the check was doing when the page complained, for the verdict.
  let step = 'loading';
  const consoleErrors = [];
  page.on('console', (m) => {
    if (which === 'webkit' && WEBKIT_SELECT_LINE.test(m.text())) return;
    if (m.type() === 'error' || /Content Security Policy|Refused to/.test(m.text())) {
      consoleErrors.push(`${step}: ${m.text()}`);
    }
  });
  page.on('pageerror', (e) => consoleErrors.push(`${step}: ${e}`));

  const messages = [];
  await page.exposeFunction('__report', (text) => messages.push(JSON.parse(text)));
  await page.addInitScript(() => {
    window.SpeleoLocViewer = { postMessage: (text) => window.__report(text) };
  });
  await page.addInitScript(recordPolicyViolations);
  const waitFor = async (predicate, ms, from = 0) => {
    const until = Date.now() + ms;
    while (Date.now() < until) {
      const found = messages.slice(from).find(predicate);
      if (found) return found;
      await new Promise((done) => setTimeout(done, 100));
    }
    return null;
  };
  const send = (command) => page.evaluate((text) => window.speleolocViewer.receive(text),
    JSON.stringify({ v: 1, ...command }));

  await page.goto(`${origin}/t/host/index.html?model=${modelName}&lang=${lang}`);
  const ready = await waitFor((m) => m.type === 'ready' || m.type === 'error', 60000);
  if (ready?.type !== 'ready') {
    fail(ready ? `before ready: error ${ready.code} ${ready.message}` : 'ready: never');
  } else {
    console.log(`${which}: ready: ${ready.engine} ${ready.engineVersion}; carries out [${ready.capabilities}]`);
    if (ready.engine !== 'dankez') fail(`ready names engine "${ready.engine}"`);
    if (!Array.isArray(ready.capabilities)) fail('ready carries no capabilities');
  }
  const settled = await waitFor((m) => m.type === 'loaded' || m.type === 'error', 120000);
  if (settled?.type === 'loaded') {
    step = 'loaded';
    console.log(`${which}: loaded: ${settled.stations} stations`);
    if (!(settled.stations > 0)) fail('loaded with no stations');
    // The model opens without the station squares and names.
    const opened = (await page.evaluate(() => window.speleolocViewer.view()))?.options;
    console.log(`${which}: opening layers: stations ${opened?.stations}, station names ${opened?.stationLabels}`);
    if (opened?.stations !== false || opened?.stationLabels !== false) fail('opened with the station squares or names on');
  } else {
    fail(settled ? `load: error ${settled.code}` : 'loaded: never');
  }

  if (settled?.type === 'loaded') {
    // Every command is answered as the page said it would be: carried out,
    // or refused as unsupported, by name.
    const can = new Set(ready?.capabilities ?? []);
    const counts = { carried: 0, unsupported: 0 };
    for (const command of [...COMMANDS, { type: 'noSuchCommand' }]) {
      step = command.type;
      const from = messages.length;
      await send(command);
      if (can.has(command.type)) {
        counts.carried++;
        const expect = ANSWERS[command.type];
        if (expect) {
          const answer = await waitFor(expect, 8000, from);
          if (!answer) fail(`${command.type}: carried out, but not answered`);
        }
        await new Promise((done) => setTimeout(done, 300));
        const wrong = messages.slice(from).find((m) => m.type === 'error' && m.code !== 'notFound');
        if (wrong) fail(`${command.type}: error ${wrong.code} ${wrong.message}`);
      } else {
        counts.unsupported++;
        const refused = await waitFor((m) => m.type === 'error' && m.code === 'unsupported'
          && m.message === command.type, 3000, from);
        if (!refused) fail(`${command.type}: neither carried out nor refused`);
      }
    }
    console.log(`${which}: commands: ${counts.carried} carried out, ${counts.unsupported} refused as unsupported`);

    // The same commands for a station the model has, named as the page lists
    // it. Only counts are printed: the names are the model's.
    const listed = messages.find((m) => m.type === 'stations');
    const known = listed?.names?.[0];
    if (can.has('listStations') && (typeof known !== 'string' || listed.names.length !== settled.stations)) {
      fail(`listStations: ${listed?.names?.length ?? 'no'} names for ${settled.stations} stations`);
    }
    if (typeof known === 'string') {
      let done = 0;
      for (const command of [
        { type: 'getStation', station: known },
        { type: 'focusStation', station: known, span: 20 },
        { type: 'highlight', station: known },
        { type: 'setView', view: 'north' },
        { type: 'highlight', station: null },
      ]) {
        if (!can.has(command.type)) continue;
        step = `${command.type} (a station it has)`;
        const from = messages.length;
        await send(command);
        if (command.type === 'getStation') {
          const info = await waitFor((m) => m.type === 'stationInfo' || m.type === 'error', 8000, from);
          if (info?.type !== 'stationInfo' || info.station !== known
              || ![info.x, info.y, info.z].every(Number.isFinite) || !Array.isArray(info.splays)) {
            fail('getStation: no stationInfo for a station the model has');
          }
        }
        // A focus flies for about two thirds of a second.
        await new Promise((resolve) => setTimeout(resolve, 900));
        const wrong = messages.slice(from).find((m) => m.type === 'error');
        if (wrong) fail(`${command.type} (a station it has): error ${wrong.code}`);
        done++;
      }
      console.log(`${which}: commands for a station the model has: ${done} carried out`);

      // A station the app centred and highlighted, pressed again, opens its
      // sheet: the highlight must not take the press. The fixture's first
      // station is its entrance, whose marker is pressed as well.
      if (can.has('focusStation') && can.has('highlight')) {
        step = 'pressing a centred station';
        const area = await page.locator('#model').boundingBox();
        let reported = 0;
        const tried = listed.names.slice(0, 2);
        for (const name of tried) {
          await send({ type: 'focusStation', station: name, span: 20 });
          await send({ type: 'highlight', station: name });
          await new Promise((resolve) => setTimeout(resolve, 1500));
          const from = messages.length;
          await page.mouse.click(area.x + area.width / 2, area.y + area.height / 2);
          const pressed = await waitFor((m) => m.type === 'stationTapped', 3000, from);
          if (pressed?.station === name) reported++;
        }
        console.log(`${which}: presses on a centred station: ${reported} of ${tried.length} reported it`);
        if (reported !== tried.length) fail('a press on a centred, highlighted station was not reported');
        await send({ type: 'highlight', station: null });
      }
    }

    // A station pressed. The page has no way yet to say where a station is
    // on the screen, so presses sweep the middle of the model until one
    // lands on a station.
    step = 'pressing';
    const box = await page.locator('#model').boundingBox();
    const from = messages.length;
    let tapped = null;
    sweep: for (let dy = -0.25; dy <= 0.25; dy += 0.012) {
      for (let dx = -0.4; dx <= 0.4; dx += 0.02) {
        await page.mouse.click(box.x + box.width * (0.5 + dx), box.y + box.height * (0.5 + dy));
        tapped = messages.slice(from).find((m) => m.type === 'stationTapped');
        if (tapped) break sweep;
      }
    }
    if (!tapped) tapped = await waitFor((m) => m.type === 'stationTapped', 1000, from);
    // Presses at a finger's pace around the middle, as a caver turning and
    // tapping the model makes them.
    for (const [dx, dy] of [[0, 0], [-20, 0], [20, 0], [0, -20], [0, 20], [-40, -40], [40, 40], [-40, 40], [40, -40]]) {
      await page.mouse.click(box.x + box.width / 2 + dx, box.y + box.height / 2 + dy);
      await new Promise((done) => setTimeout(done, 700));
    }
    console.log(`${which}: a press on the model: ${tapped ? 'reported a station' : 'no station under the presses'}`);
    if (tapped && (typeof tapped.station !== 'string' || typeof tapped.x !== 'number')) {
      fail('stationTapped without a station name and coordinates');
    }
    if (screenshot) await page.screenshot({ path: screenshot.replace(/(\.png)?$/, `-${which}.png`) });
  }

  // The strip's "open the full viewer": the page hands the app the reader's
  // state, and the full page, given it, opens the model where the reader was.
  if (settled?.type === 'loaded') {
    console.log(`${which}: page policy refusals: ${await judgePolicy(page, which, 'page', fail)}`);
  }

  if (settled?.type === 'loaded') {
    step = 'the slim toolbar';
    console.log(`${which}: slim toolbar: ${await checkSlimToolbar(page, fail)}`);
    console.log(`${which}: policy refusals with it: ${await judgePolicy(page, which, 'slim toolbar', fail)}`);
  }

  if (settled?.type === 'loaded') {
    step = 'open the full viewer';
    const full = await checkFullViewer(context, page, messages, waitFor, send, consoleErrors, fail, which);
    if (full) console.log(`${which}: full viewer: ${full}`);
  }

  // The app parks the WebView on a blank page when the screen closes: the
  // viewer leaves nothing behind, and the element takes a new viewer, which
  // draws the same model.
  if (settled?.type === 'loaded') {
    step = 'destroy and mount again';
    const after = await page.evaluate(async (name) => {
      window.dispatchEvent(new Event('pagehide'));
      const element = document.getElementById('model');
      const left = (root) => (root ? root.childNodes.length : 0);
      const canvases = () => element.querySelectorAll('canvas').length
        + (element.shadowRoot ? element.shadowRoot.querySelectorAll('canvas').length : 0);
      const destroyed = { nodes: left(element.shadowRoot), canvases: canvases() };
      const lochviewer = await import('../lochviewer/lochviewer.js');
      const viewer = lochviewer.mount(element, { chrome: 'none' });
      try {
        await viewer.whenReady();
        const bytes = await (await fetch('../model/' + name)).arrayBuffer();
        await viewer.open({ name, bytes });
        await viewer.whenDrawn();
        return { destroyed, drawn: true };
      } catch (error) {
        return { destroyed, drawn: false, error: String((error && error.code) || error) };
      } finally {
        viewer.destroy();
      }
    }, modelName);
    console.log(`${which}: after destroy: ${after.destroyed.nodes} nodes, ${after.destroyed.canvases} canvases; `
      + `a second viewer on the element: ${after.drawn ? 'drawn' : `not drawn (${after.error})`}`);
    if (after.destroyed.nodes > 0 || after.destroyed.canvases > 0) fail('destroy left a viewer behind');
    if (!after.drawn) fail('a second viewer on the same element did not draw');
  }

  // The page's own record of what it loaded, with the model open.
  const loadedOff = await page.evaluate(() => performance.getEntriesByType('resource')
    .map((e) => e.name)
    .filter((n) => !n.startsWith(location.origin) && !n.startsWith('blob:') && !n.startsWith('data:')).length);

  // A file no reader can take is reported as one the app cannot read.
  step = 'unreadable file';
  const broken = await context.newPage();
  const brokenMessages = [];
  await broken.exposeFunction('__report', (text) => brokenMessages.push(JSON.parse(text)));
  await broken.addInitScript(() => {
    window.SpeleoLocViewer = { postMessage: (text) => window.__report(text) };
  });
  await broken.goto(`${origin}/t/host/index.html?model=${BROKEN.split('/').pop()}&lang=${lang}`);
  const until = Date.now() + 60000;
  while (Date.now() < until && !brokenMessages.some((m) => m.type === 'loaded' || m.type === 'error')) {
    await new Promise((done) => setTimeout(done, 100));
  }
  const brokenAnswer = brokenMessages.find((m) => m.type === 'loaded' || m.type === 'error');
  console.log(`${which}: an unreadable file: ${brokenAnswer ? `${brokenAnswer.type} ${brokenAnswer.code ?? ''}` : 'no answer'}`);
  if (brokenAnswer?.type !== 'error' || brokenAnswer.code !== 'load') fail('an unreadable file was not reported as load');
  await broken.close();

  // A WebView with no WebGL: the page says it cannot show the model, as a
  // failure the app reports in its own words.
  step = 'no WebGL';
  const blind = await context.newPage();
  const blindMessages = [];
  await blind.exposeFunction('__report', (text) => blindMessages.push(JSON.parse(text)));
  await blind.addInitScript(() => {
    window.SpeleoLocViewer = { postMessage: (text) => window.__report(text) };
    for (const kind of [window.HTMLCanvasElement, window.OffscreenCanvas]) {
      if (!kind) continue;
      const getContext = kind.prototype.getContext;
      kind.prototype.getContext = function (type, ...rest) {
        return /webgl/.test(type) ? null : getContext.call(this, type, ...rest);
      };
    }
  });
  await blind.goto(`${origin}/t/host/index.html?model=${modelName}&lang=${lang}`);
  const blindUntil = Date.now() + 30000;
  while (Date.now() < blindUntil && !blindMessages.some((m) => m.type === 'loaded' || m.type === 'error')) {
    await new Promise((done) => setTimeout(done, 100));
  }
  const blindAnswer = blindMessages.find((m) => m.type === 'loaded' || m.type === 'error');
  console.log(`${which}: no WebGL: ${blindAnswer ? `${blindAnswer.type} ${blindAnswer.code ?? ''}` : 'no answer'}`);
  if (blindAnswer?.type !== 'error' || blindAnswer.code !== 'script') fail('no WebGL was not reported as a failure to show');
  await blind.close();

  // The page forwards an uncaught error as `script`.
  const errors = messages.filter((m) => m.type === 'error' && m.code !== 'unsupported' && m.code !== 'notFound');
  console.log(`${which}: errors reported: ${errors.length}; console errors: ${consoleErrors.length}; `
    + `requests off the origin: ${offOrigin.length} refused, ${loadedOff} in the page's record`);
  if (errors.length > 0) fail(`errors reported: ${errors.map((e) => e.code).join(', ')}`);
  for (const e of consoleErrors) fail(`console: ${e.slice(0, 200)}`);
  if (offOrigin.length > 0 || loadedOff > 0) fail('a request left the origin');

  await browser.close();
  for (const f of failures) console.log(`${which}: FAIL ${f}`);
  return failures.length === 0;
}

// Presses the compact strip's control and plays the app's part: opens
// full.html in a page of its own and hands it the state with `resumeView`.
// Returns a one-line summary; failures go to [fail].
// WebKit (an iPhone's WebView) reports each <select> under a style-src
// without 'unsafe-inline' as a refused inline style attribute, in a console
// line that speaks of a stylesheet, though the control is drawn as it should
// be; the viewer's full interface has some. On WebKit those reports are
// allowed, one per <select>, and read from the policy's own events rather
// than the console; any other refusal of the page's policy fails.
const WEBKIT_SELECT_LINE = /^Refused to apply a stylesheet because its hash, its nonce, or 'unsafe-inline'/;

function recordPolicyViolations() {
  window.__violations = [];
  document.addEventListener('securitypolicyviolation', (e) => {
    window.__violations.push({ directive: e.effectiveDirective, blocked: e.blockedURI });
  }, true);
}

async function judgePolicy(pg, which, label, fail) {
  const { violations, selects } = await pg.evaluate(() => {
    let selects = 0;
    const walk = (root) => {
      selects += root.querySelectorAll('select').length;
      for (const e of root.querySelectorAll('*')) if (e.shadowRoot) walk(e.shadowRoot);
    };
    walk(document);
    return { violations: window.__violations ?? [], selects };
  });
  const forSelects = violations.filter((v) => which === 'webkit'
    && v.directive === 'style-src-attr' && v.blocked === 'inline');
  const other = violations.filter((v) => !forSelects.includes(v));
  if (forSelects.length > selects) fail(`${label}: ${forSelects.length} inline style refusals for ${selects} selects`);
  for (const v of other) fail(`${label}: policy refused ${v.directive} ${v.blocked}`);
  return `${forSelects.length} for ${selects} selects, ${other.length} other`;
}

// Switches to the longer toolbar and back, at the width of a small phone:
// it has to fit there, and to give the strip back.
async function checkSlimToolbar(page, fail) {
  const size = page.viewportSize();
  await page.setViewportSize({ width: 360, height: 640 });
  const buttons = page.locator('#model').getByRole('button');
  const named = (names) => page.locator('#model')
    .getByRole('button', { name: names[lang] ?? names.en, exact: true });
  const shown = async (names) => named(names).waitFor({ state: 'visible', timeout: 5000 })
    .then(() => true, () => false);
  try {
    if (!await shown(SLIM_TOOLBAR)) {
      fail('the strip has no switch to the slim toolbar');
      return 'not offered';
    }
    const before = await buttons.count();
    await named(SLIM_TOOLBAR).click();
    if (!await shown(SMALL_STRIP)) {
      fail('the slim toolbar has no way back to the strip');
      return 'no way back';
    }
    const slim = await buttons.count();
    const outside = await buttons.evaluateAll((all) => all.filter((b) => {
      const r = b.getBoundingClientRect();
      return r.width > 0 && (r.left < 0 || r.right > window.innerWidth);
    }).length);
    if (outside) fail(`${outside} controls of the slim toolbar lie outside a 360 px page`);
    await named(SMALL_STRIP).click();
    if (!await shown(SLIM_TOOLBAR)) fail('the small strip did not come back');
    return `${before} controls on the strip, ${slim} on the toolbar, ${outside} outside a 360 px page`;
  } finally {
    await page.setViewportSize(size);
  }
}

async function checkFullViewer(context, page, messages, waitFor, send, consoleErrors, fail, which) {
  const listed = messages.find((m) => m.type === 'stations');
  const known = listed?.names?.[listed.names.length - 1];
  // A view of the reader's own, and a station the app marked, to carry over.
  await send({ type: 'setView', view: 'east' });
  if (typeof known === 'string') await send({ type: 'highlight', station: known });
  await new Promise((done) => setTimeout(done, 1500));
  const button = page.locator('#model').getByRole('button', { name: OPEN_FULL[lang] ?? OPEN_FULL.en });
  if (await button.count() !== 1) {
    fail(`the strip has ${await button.count()} "open the full viewer" controls`);
    return null;
  }
  const from = messages.length;
  await button.click();
  const asked = await waitFor((m) => m.type === 'openFullViewer', 3000, from);
  if (!asked) {
    fail('the strip\'s control raised no openFullViewer');
    return null;
  }
  const state = asked.state ?? {};
  if (!state.camera || !Number.isFinite(state.camera.zoom)) fail('openFullViewer carries no camera');
  if (typeof known === 'string' && state.mark !== known) fail('openFullViewer does not carry the marked station');
  if (!state.options || typeof state.options !== 'object') fail('openFullViewer carries no options');

  const full = await context.newPage();
  const fullMessages = [];
  full.on('console', (m) => {
    if (which === 'webkit' && WEBKIT_SELECT_LINE.test(m.text())) return;
    if (m.type() === 'error' || /Content Security Policy|Refused to/.test(m.text())) {
      consoleErrors.push(`full viewer: ${m.text()}`);
    }
  });
  full.on('pageerror', (e) => consoleErrors.push(`full viewer: ${e}`));
  await full.exposeFunction('__report', (text) => fullMessages.push(JSON.parse(text)));
  await full.addInitScript(() => {
    window.SpeleoLocViewer = { postMessage: (text) => window.__report(text) };
  });
  await full.addInitScript(recordPolicyViolations);
  const fullWait = async (predicate, ms) => {
    const until = Date.now() + ms;
    while (Date.now() < until) {
      const found = fullMessages.find(predicate);
      if (found) return found;
      await new Promise((done) => setTimeout(done, 100));
    }
    return null;
  };
  await full.goto(`${origin}/t/host/full.html?model=${modelName}&lang=${lang}`);
  const ready = await fullWait((m) => m.type === 'ready' || m.type === 'error', 60000);
  if (ready?.type !== 'ready' || !ready.capabilities?.includes('resumeView')) {
    fail(`full page: ${ready ? `${ready.type} without resumeView` : 'never ready'}`);
    await full.close();
    return null;
  }
  // Without the state the page opens nothing: the reader is not shown the
  // model framed afresh first.
  await new Promise((done) => setTimeout(done, 1500));
  if (fullMessages.some((m) => m.type === 'loaded')) fail('full page opened the model before it was handed the state');
  await full.evaluate((text) => window.speleolocViewer.receive(text),
    JSON.stringify({ v: 1, type: 'resumeView', state }));
  const loaded = await fullWait((m) => m.type === 'loaded' || m.type === 'error', 120000);
  if (loaded?.type !== 'loaded') {
    fail(`full page: ${loaded ? `error ${loaded.code}` : 'never loaded'}`);
    await full.close();
    return null;
  }
  const view = await full.evaluate(() => window.speleolocViewer.view());
  const camera = view?.camera;
  const before = state.camera;
  const turn = (a, b) => Math.abs(Math.atan2(Math.sin(a - b), Math.cos(a - b)));
  const off = camera && before ? {
    azimuth: turn(camera.azimuth, before.azimuth),
    polar: Math.abs(camera.polar - before.polar),
    zoom: Math.abs(camera.zoom / before.zoom - 1),
    target: Math.hypot(camera.target.x - before.target.x, camera.target.y - before.target.y,
      camera.target.z - before.target.z),
  } : null;
  // The desk's acceptance for the full viewer's window: 0.001 rad, 1 % of
  // zoom, 1 cm of target; the mark and the layer options come across.
  if (!off || off.azimuth > 0.001 || off.polar > 0.001 || off.zoom > 0.01 || off.target > 0.01
      || camera.projection !== before.projection) {
    fail('the full page did not continue from the same camera');
  }
  if (view?.mark !== (state.mark ?? null)) fail('the full page did not take the marked station');
  const changedOptions = Object.keys(state.options ?? {})
    .filter((key) => JSON.stringify(view?.options?.[key]) !== JSON.stringify(state.options[key]));
  if (changedOptions.length > 0) fail(`the full page changed options: ${changedOptions.join(', ')}`);
  // The whole interface, not the strip: no control to open it again.
  const again = await full.locator('#model').getByRole('button', { name: OPEN_FULL[lang] ?? OPEN_FULL.en }).count();
  if (again !== 0) fail('the full page offers to open the full viewer again');
  const buttons = await full.locator('#model').getByRole('button').count();
  // Controls a phone's WebView cannot serve — a download, a file chooser —
  // and the language switch the app makes itself are left out.
  const unserved = [];
  for (const name of lang === 'en' ? ['Export PNG screenshot', 'Add image to surface'] : []) {
    if (await full.locator('#model').getByRole('button', { name, exact: true }).count() > 0) unserved.push(name);
  }
  for (const name of LANGUAGE_BUTTONS) {
    if (await full.locator('#model').getByTitle(name, { exact: true }).count() > 0) unserved.push(name);
  }
  if (unserved.length > 0) fail(`the full page offers what it cannot serve: ${unserved.join(', ')}`);

  // A station pressed there reaches the app as on the compact page.
  const box = await full.locator('#model').boundingBox();
  if (typeof known === 'string') {
    await full.evaluate((text) => window.speleolocViewer.receive(text),
      JSON.stringify({ v: 1, type: 'focusStation', station: known, span: 20 }));
  }
  await new Promise((done) => setTimeout(done, 1500));
  const pressedFrom = fullMessages.length;
  let tapped = null;
  sweep: for (let dy = -0.1; dy <= 0.1; dy += 0.01) {
    for (let dx = -0.15; dx <= 0.15; dx += 0.01) {
      await full.mouse.click(box.x + box.width * (0.5 + dx), box.y + box.height * (0.5 + dy));
      tapped = fullMessages.slice(pressedFrom).find((m) => m.type === 'stationTapped');
      if (tapped) break sweep;
    }
  }
  if (!tapped) fail('a press on the full page reported no station');
  const errors = fullMessages.filter((m) => m.type === 'error' && m.code !== 'unsupported' && m.code !== 'notFound');
  if (errors.length > 0) fail(`full page reported errors: ${errors.map((e) => e.code).join(', ')}`);
  const offRecord = await full.evaluate(() => performance.getEntriesByType('resource')
    .map((e) => e.name)
    .filter((n) => !n.startsWith(location.origin) && !n.startsWith('blob:') && !n.startsWith('data:')).length);
  if (offRecord > 0) fail('the full page loaded something off its origin');
  const policy = await judgePolicy(full, which, 'full page', fail);
  if (screenshot) await full.screenshot({ path: screenshot.replace(/(\.png)?$/, `-full-${which}.png`) });
  await full.close();
  return `${loaded.stations} stations, ${buttons} controls, policy refusals ${policy}, mark and `
    + `${Object.keys(state.options ?? {}).length} options carried over, camera within `
    + `${off.azimuth.toFixed(5)} rad / ${(off.zoom * 100).toFixed(2)} % zoom / ${(off.target * 100).toFixed(1)} cm, `
    + `a press ${tapped ? 'reported a station' : 'reported none'}`;
}

const results = [];
for (const which of browsers) results.push(await run(which));
server.close();
if (results.some((r) => r === null)) {
  console.log('could not run every browser');
  process.exit(results.some((r) => r === false) ? 1 : 2);
}
const passed = results.every(Boolean);
console.log(passed ? 'PASS' : 'FAIL');
process.exit(passed ? 0 : 1);
