// The page between the app and LochViewer, the second 3D viewer.
//
// It answers the app's messages exactly as the CaveView page does (see
// assets/caveview/host/bridge.js): JSON with a protocol number `v`, posted to
// the `SpeleoLocViewer` channel the WebView injects, and commands taken
// through `window.speleolocViewer.receive(json)`. Each command becomes a call
// on the viewer's controller; one the viewer cannot do yet is answered
// `error { code: 'unsupported' }`, and `ready` lists those it can.
//
// The library is imported by address, as the native module it was released
// as, from the app's own loopback server: it makes no request off this page's
// origin, and the page's policy would refuse one.
//
// Query: `model` — the survey file's name under ../model/ (its extension picks
// the reader); `lang` — the viewer's language, which falls back to English
// where it has no catalogue; `dpr` — the highest pixel ratio to draw at.

const PROTOCOL = 1;
const params = new URLSearchParams(window.location.search);

function post(message) {
  message.v = PROTOCOL;
  const channel = window.SpeleoLocViewer;
  if (channel) channel.postMessage(JSON.stringify(message));
}

window.addEventListener('error', (event) => {
  post({ type: 'error', code: 'script', message: String(event.message) });
});
window.addEventListener('unhandledrejection', (event) => {
  post({ type: 'error', code: 'script', message: String(event.reason) });
});

// The app knows three failures and `unsupported`; the viewer's codes fold
// into them. A file the reader could not take, or whose reader could not
// start, is the app's "cannot read this model".
const LOAD_FAILURES = new Set(['unsupported_format', 'unreadable', 'empty_model', 'worker_failed']);

function appCode(code) {
  if (LOAD_FAILURES.has(code)) return 'load';
  if (code === 'not_found') return 'notFound';
  if (code === 'unsupported') return 'unsupported';
  return 'script';
}

// A newer request replaced this one, the caver moved the model meanwhile, or
// the model it was meant for is gone: nothing failed, and the viewer raises no
// event for any of them.
const OVERTAKEN = new Set(['superseded', 'cancelled', 'no_model']);

// Each command the page carries out, and the capability the viewer has to
// list for it. The marks, the splay picker, people, trails and station
// pictures have no counterpart in the viewer yet.
const NEEDS = {
  setView: 'views',
  focusStation: 'focus',
  highlight: 'mark',
  getStation: 'stationList',
  listStations: 'stationList',
};

let viewer = null;
let capabilities = new Set();

const COMMANDS = {
  setView: (command) => viewer.setView(command.view),
  focusStation: (command) =>
    viewer.focusStation(command.station, command.span ? { span: command.span } : {}),
  highlight: (command) => {
    if (command.station) viewer.markStation(command.station);
    else viewer.clearMark();
  },
  getStation: (command) => {
    const station = viewer.getStation(command.station);
    if (station === null) {
      post({ type: 'error', code: 'notFound', message: String(command.station) });
      return;
    }
    // A station's splays come with a later viewer; until then it has none
    // to pick from.
    post({
      type: 'stationInfo',
      station: command.station,
      x: station.x,
      y: station.y,
      z: station.z,
      splays: [],
    });
  },
  listStations: () => {
    post({ type: 'stations', names: viewer.getStations().map((s) => s.ref) });
  },
};

function supported(type) {
  return Object.hasOwn(NEEDS, type) && capabilities.has(NEEDS[type]);
}

async function carryOut(command) {
  try {
    await COMMANDS[command.type](command);
  } catch (error) {
    const code = error && error.code;
    if (OVERTAKEN.has(code)) return;
    post({
      type: 'error',
      code: appCode(code),
      // For `notFound` the app names the station; otherwise the message is
      // only logged.
      message: code === 'not_found' ? String(command.station) : String((error && error.detail) || code || error),
    });
  }
}

window.speleolocViewer = {
  receive(text) {
    const command = JSON.parse(text);
    if (command.v !== PROTOCOL) return;
    // The app sends nothing before `ready`; a command that came anyway has
    // no viewer to go to.
    if (viewer === null) return;
    if (!supported(command.type)) {
      post({ type: 'error', code: 'unsupported', message: String(command.type) });
      return;
    }
    void carryOut(command);
  },
};

// The model's file, read from the app's server and handed to the viewer.
async function openModel() {
  const name = params.get('model');
  if (!name) return;
  let bytes;
  try {
    const response = await fetch('../model/' + encodeURIComponent(name));
    if (!response.ok) throw new Error('HTTP ' + response.status);
    bytes = await response.arrayBuffer();
  } catch (error) {
    post({ type: 'error', code: 'load', message: String(error.message || error) });
    return;
  }
  // A failed open is also raised as an `error` event, which reports it.
  viewer.open({ name, bytes }).catch(() => {});
}

function mountViewer(lochviewer, element) {
  return lochviewer.mount(element, {
    // The viewer's own small strip of controls; the app bar holds the rest.
    chrome: 'compact',
    language: params.get('lang') || 'en',
    // Coloured by height, as the first viewer draws a cave: the viewer alone
    // would start in one colour.
    view: { shading: 'height' },
    // At a phone's ratio of 3 the viewer would draw nine times the pixels of
    // a ratio of 1; past 2 a cave's lines get no sharper under a finger,
    // only slower.
    pixelRatioCap: Math.min(Math.max(Number(params.get('dpr')) || 2, 0.5), 4),
    // The app shows its own sheet for a tapped station.
    stationPopup: false,
    fullscreen: 'off',
    fileControls: false,
  });
}

async function start() {
  const lochviewer = await import('../lochviewer/lochviewer.js');
  viewer = mountViewer(lochviewer, document.getElementById('model'));

  viewer.on('error', (event) => {
    post({ type: 'error', code: appCode(event.code), message: String(event.detail || event.code) });
  });
  viewer.on('loaded', (event) => {
    post({ type: 'loaded', stations: event.stations });
  });
  // A press on an entrance's marker is the viewer's `entrance`, not
  // `station`; to the caver it is the entrance station, and opens its sheet.
  const tapped = (event) => {
    // A format without full station names reports the tap with no name a
    // place could be mapped to; the app has nothing to do with it.
    if (event.ref === null) return;
    post({ type: 'stationTapped', station: event.ref, x: event.x, y: event.y, z: event.z });
  };
  viewer.on('station', tapped);
  viewer.on('entrance', tapped);

  let info;
  try {
    info = await viewer.whenReady();
  } catch {
    // No drawing context: the `error` event has said so.
    return;
  }
  capabilities = new Set(info.capabilities);
  post({
    type: 'ready',
    engine: 'dankez',
    engineVersion: info.version,
    capabilities: Object.keys(COMMANDS).filter(supported),
  });
  await openModel();
}

// The app parks the WebView on a blank page when the screen closes; the
// drawing context and the workers go at once rather than with the page.
window.addEventListener('pagehide', () => {
  if (viewer !== null) viewer.destroy();
  viewer = null;
});

start().catch((error) => {
  post({ type: 'error', code: 'script', message: String((error && error.message) || error) });
});
