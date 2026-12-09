// The viewer's whole interface — its panels and toolbars — on a screen of its
// own, opened from the compact strip. It continues from where the reader was
// there: the app hands over that state with `resumeView` once this page is
// ready, and the model is opened only then.
import { startBridge } from './bridge.js';

startBridge({
  chrome: 'full',
  // The screen already fills the phone below a slim app bar. An Android
  // WebView goes fullscreen only for an app that shows the element itself
  // (WebChromeClient.onShowCustomView), and an iPhone's WKWebView not at all,
  // so the viewer's own control would do nothing or blank the view.
  fullscreen: 'off',
  // Saving a picture or a recording is a download, and adding an image a
  // file chooser: a WebView hands neither to anyone unless the app does, so
  // those controls would do nothing. The app sets the language itself.
  fullControls: { export: false, surfaceImage: false, languages: false },
}, { resumes: true });
