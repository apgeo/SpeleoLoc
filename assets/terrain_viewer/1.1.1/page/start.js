// Runs before the page's script and says so when the WebView is too old for
// it: such a one cannot even read that script, and would leave the app
// waiting. Copied as it is, so it must stay in the oldest JavaScript.
(function () {
  function fail(code, message) {
    if (window.SpeleoLocTerrain) {
      window.SpeleoLocTerrain.postMessage(
        JSON.stringify({ v: 1, type: 'failed', code: code, message: message }));
    }
  }
  // In Chrome since 88 and in Safari since 15, the oldest the build is for.
  var chrome = /Chrome\/(\d+)/.exec(navigator.userAgent);
  var known = !!(window.CSS && CSS.supports && CSS.supports('aspect-ratio', '1'));
  if (!known || (chrome && Number(chrome[1]) < 90)) {
    window.speleolocTerrainTooOld = true;
    fail('tooOld', navigator.userAgent);
    return;
  }
  window.addEventListener('error', function (event) {
    if (!window.speleolocTerrain) fail('page', String(event.message));
  });
})();
