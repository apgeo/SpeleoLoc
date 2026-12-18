// The page between the app and LochViewer, the second 3D viewer.
//
// It answers the app's messages exactly as the CaveView page does (see
// assets/caveview/host/bridge.js): JSON with a protocol number `v`, posted to
// the `SpeleoLocViewer` channel the WebView injects, and commands taken
// through `window.speleolocViewer.receive(json)`. Each command becomes a call
// on the viewer's controller; one the viewer cannot do yet is answered
// `error { code: 'unsupported' }`, and `ready` lists those it can.
//
// Two pages share it: index.html (compact.js), the model with the viewer's
// small strip, and full.html (full.js), the viewer's whole interface on a
// screen of its own, which continues from where the strip's "open the full
// viewer" left the reader.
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

// Where the reader was in the viewer the full one was opened from, until the
// model is open; set only on the page that continues from there.
let resuming = null;
let resumed = false;

// The station the app marked, which the viewer does not say back.
let marked = null;

const COMMANDS = {
  setView: (command) => viewer.setView(command.view),
  focusStation: (command) =>
    viewer.focusStation(command.station, command.span ? { span: command.span } : {}),
  highlight: (command) => {
    if (command.station) {
      if (viewer.markStation(command.station)) marked = command.station;
    } else {
      viewer.clearMark();
      marked = null;
    }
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

// Only the full page takes this: the state the strip's viewer handed the app,
// which the app hands on unread. The page opens the model only once it has
// it, so the reader never sees the model framed afresh first.
function resume(command) {
  if (resumed) return;
  resumed = true;
  const state = command.state;
  resuming = state !== null && typeof state === 'object' ? state : {};
  return openModel();
}

let commands = COMMANDS;

function supported(type) {
  if (!Object.hasOwn(commands, type)) return false;
  return !Object.hasOwn(NEEDS, type) || capabilities.has(NEEDS[type]);
}

async function carryOut(command) {
  try {
    await commands[command.type](command);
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
  // Read by tool/lochviewer/host_page_check.mjs, to compare a resumed view
  // with the one it was opened from; the app never asks.
  view() {
    if (viewer === null) return null;
    return { camera: viewer.getCamera(), options: viewer.getOptions(), mark: marked };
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
  try {
    await viewer.open({ name, bytes });
  } catch {
    return;
  }
  if (resuming === null) return;
  // The camera goes on once the model is drawn, and only then is the model
  // reported shown: the app's loading cover hides the first framing.
  try {
    await viewer.whenDrawn();
    if (resuming.camera) viewer.setCamera(resuming.camera);
  } catch {
    // A pose this viewer cannot take leaves the model framed afresh.
  }
  post({ type: 'loaded', stations: viewer.getStations().length });
}

// The options and the mark go on as soon as the model is in, before it is
// first drawn. A station the model lacks, or an option this build does not
// know, is left out: the reader still gets the model.
function applyResumedState(state) {
  try {
    if (state.options) viewer.setOptions(state.options);
  } catch {
    // Left at the viewer's own.
  }
  try {
    if (typeof state.mark === 'string' && viewer.markStation(state.mark)) marked = state.mark;
  } catch {
    // No mark.
  }
}

function mountViewer(lochviewer, element, options) {
  return lochviewer.mount(element, {
    language: params.get('lang') || 'en',
    // Coloured by height, as the first viewer draws a cave: the viewer alone
    // would start in one colour. Without the station squares and names,
    // which crowd the cave; a station is tapped without them all the same.
    view: { shading: 'height', stations: false, stationLabels: false },
    // At a phone's ratio of 3 the viewer would draw nine times the pixels of
    // a ratio of 1; past 2 a cave's lines get no sharper under a finger,
    // only slower.
    pixelRatioCap: Math.min(Math.max(Number(params.get('dpr')) || 2, 0.5), 4),
    // The app shows its own sheet for a tapped station.
    stationPopup: false,
    fileControls: false,
    ...options,
  });
}

async function start(options, resumes) {
  const lochviewer = await import('../lochviewer/lochviewer.js');
  viewer = mountViewer(lochviewer, document.getElementById('model'), options);

  viewer.on('error', (event) => {
    post({ type: 'error', code: appCode(event.code), message: String(event.detail || event.code) });
  });
  viewer.on('loaded', (event) => {
    if (resuming === null) {
      post({ type: 'loaded', stations: event.stations });
    } else {
      applyResumedState(resuming);
    }
  });
  // The strip's "open the full viewer": the app opens the full page and hands
  // it this, through its own channel, never in an address.
  viewer.on('fullInterface', (state) => {
    post({ type: 'openFullViewer', state });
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
  if (resumes) commands = { ...COMMANDS, resumeView: resume };
  post({
    type: 'ready',
    engine: 'dankez',
    engineVersion: info.version,
    capabilities: Object.keys(commands).filter(supported),
  });
  // The full page waits for the state to continue from.
  if (!resumes) await openModel();
}

// The app parks the WebView on a blank page when the screen closes; the
// drawing context and the workers go at once rather than with the page.
window.addEventListener('pagehide', () => {
  if (viewer !== null) viewer.destroy();
  viewer = null;
});

/**
 * Mounts the viewer with [options] over the ones both pages share. With
 * [resumes] the page waits for the app's `resumeView` before it opens the
 * model.
 */
export function startBridge(options, { resumes = false } = {}) {
  start(options, resumes).catch((error) => {
    post({ type: 'error', code: 'script', message: String((error && error.message) || error) });
  });
}
