// The viewer's whole interface — its panels and toolbars — on a screen of its
// own, opened from the compact strip. It continues from where the reader was
// there: the app hands over that state with `resumeView` once this page is
// ready, and the model is opened only then.
import { startBridge } from './bridge.js';

startBridge({ chrome: 'full', fullscreen: 'self' }, { resumes: true });
