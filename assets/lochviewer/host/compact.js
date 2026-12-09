// The model on the viewer screen: the viewer's own small strip of controls,
// the app bar holding the rest. The strip's last control asks the app to open
// the viewer's whole interface on a screen of its own (full.html).
import { startBridge } from './bridge.js';

startBridge({
  chrome: 'compact',
  // The screen is the app's; going fullscreen is the full viewer's job.
  fullscreen: 'off',
  fullInterface: 'host',
});
