import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/cave_model/model_viewer_command.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';
import 'package:speleoloc/services/web_view_crash_guard.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_host.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// Whether the viewer may navigate to [url]: its own page, or the blank page
/// it is parked on when the screen closes. Everything else, including links
/// with schemes that have no origin (`mailto:`, `intent:`), is refused.
bool allowsViewerNavigation(Uri page, String url) {
  if (url == _blankPage) return true;
  final target = Uri.tryParse(url);
  return target != null &&
      target.scheme == page.scheme &&
      target.host == page.host &&
      target.port == page.port;
}

const _blankPage = 'about:blank';

/// Runs the viewer's opening [steps] one after another, and stops before the
/// next one once [isClosed] says the screen has gone. Each step waits on the
/// platform, and the screen can close during any of them; carrying on would
/// end in loading the model again after it was parked on the blank page.
@visibleForTesting
Future<void> runViewerOpenSteps(
  List<Future<void> Function()> steps, {
  required bool Function() isClosed,
}) async {
  for (final step in steps) {
    if (isClosed()) return;
    await step();
  }
}

/// A command given to a viewer whose page has died.
class ModelViewerGoneException implements Exception {
  const ModelViewerGoneException();

  @override
  String toString() => 'the 3D viewer\'s page is gone';
}

/// The 3D viewer on Android and iOS: the host page and CaveView in a WebView.
class CaveViewWebView extends StatefulWidget {
  const CaveViewWebView({
    super.key,
    required this.pageUri,
    required this.controller,
    required this.onEvent,
    required this.crashGuard,
  });

  final Uri pageUri;
  final ModelViewerController controller;
  final ValueChanged<ModelViewerEvent> onEvent;
  final WebViewCrashGuard crashGuard;

  @override
  State<CaveViewWebView> createState() => _CaveViewWebViewState();
}

class _CaveViewWebViewState extends State<CaveViewWebView>
    implements ModelViewerHost {
  late final WebViewController _web;

  /// The screen closed. Opening is a chain of platform calls, and one that
  /// went on past this would load the page over the blank one it was parked
  /// on.
  bool _closed = false;

  /// The process that drew the page died. The view is lost with it and must
  /// not be called again; the screen builds another.
  bool _gone = false;

  /// The view as the crash guard knows it; null where the platform needs no
  /// guard.
  int? _identifier;
  late final StreamSubscription<int> _goneViews;

  /// The commands the page has not taken yet. A dead page never answers, so
  /// whoever waits for one is told when it dies.
  final _waiting = <Completer<void>>{};

  @override
  void initState() {
    super.initState();
    _web = WebViewController();
    if (_web.platform case final AndroidWebViewController android) {
      _identifier = android.webViewIdentifier;
    }
    _goneViews = widget.crashGuard.rendererGone
        .where((identifier) => identifier == _identifier)
        .listen((_) => _onRendererGone());
    unawaited(_open());
    widget.controller.attach(this);
  }

  Future<void> _open() => runViewerOpenSteps(<Future<void> Function()>[
    _guard,
    () => _web.setJavaScriptMode(JavaScriptMode.unrestricted),
    () => _web.setBackgroundColor(Colors.black),
    () => _web.addJavaScriptChannel(
      'SpeleoLocViewer',
      onMessageReceived: (message) {
        final event = ModelViewerEvent.decode(message.message);
        if (event != null && mounted) widget.onEvent(event);
      },
    ),
    _setGuardedDelegate,
    () => _web.loadRequest(widget.pageUri),
  ], isClosed: () => _closed || _gone || !mounted);

  Future<void> _guard() async {
    if (_identifier case final identifier?) {
      await widget.crashGuard.install(identifier);
    }
  }

  void _onRendererGone() {
    if (_gone || !mounted) return;
    setState(() => _gone = true);
    for (final command in _waiting) {
      command.completeError(const ModelViewerGoneException());
    }
    _waiting.clear();
    widget.onEvent(
      const ModelViewerFailed(
        code: 'renderer',
        message: 'the process drawing the page ended',
      ),
    );
  }

  /// One step, never two: the delegate takes the guard's place, and a screen
  /// closed in between would leave the view without it for as long as the
  /// native view lives. The next renderer to die would then end the app.
  Future<void> _setGuardedDelegate() async {
    await _setNavigationDelegate();
    if (!_gone) await _guard();
  }

  Future<void> _setNavigationDelegate() {
    // The page is served from a loopback port and needs nothing else; a link
    // in a survey's text must not turn the viewer into a browser.
    final page = widget.pageUri;
    return _web.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) =>
            allowsViewerNavigation(page, request.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        // Without this the platform's own error page sits under the loading
        // overlay and the caver never learns the page did not open.
        onWebResourceError: (error) {
          if (error.errorType ==
              WebResourceErrorType.webContentProcessTerminated) {
            // How iOS says it; Android goes through the crash guard.
            _onRendererGone();
            return;
          }
          if (error.isForMainFrame == false || !mounted) return;
          widget.onEvent(
            ModelViewerFailed(code: 'page', message: error.description),
          );
        },
        onHttpError: (error) {
          final uri = error.request?.uri;
          if (uri == null || uri.path != page.path || !mounted) return;
          widget.onEvent(
            ModelViewerFailed(
              code: 'page',
              message: 'HTTP ${error.response?.statusCode}',
            ),
          );
        },
      ),
    );
  }

  @override
  Future<void> send(ModelViewerCommand command) {
    if (_gone) return Future.error(const ModelViewerGoneException());
    final taken = Completer<void>();
    _waiting.add(taken);
    unawaited(
      _web
          .runJavaScript(
            'window.speleolocViewer.receive(${jsonEncode(command.encode())})',
          )
          .then(
            (_) {
              if (_waiting.remove(taken)) taken.complete();
            },
            onError: (Object e, StackTrace st) {
              if (_waiting.remove(taken)) taken.completeError(e, st);
            },
          ),
    );
    return taken.future;
  }

  @override
  void dispose() {
    _closed = true;
    widget.controller.detach(this);
    unawaited(_goneViews.cancel());
    // A dead view holds no model any more, and cannot be parked.
    if (!_gone) unawaited(_release());
    super.dispose();
  }

  /// The plugin destroys the native WebView only when the Dart controller is
  /// garbage-collected, which can be long after the screen closed. Parking it
  /// on a blank page frees the model and its WebGL memory at once.
  ///
  /// The blank page goes first and on its own: removing a channel the page
  /// never got, on a screen closed while it was being set up, may throw.
  Future<void> _release() async {
    try {
      await _web.loadRequest(Uri.parse(_blankPage));
    } on Exception catch (_) {
      // The platform view may already be gone; there is nothing left to free.
    }
    try {
      await _web.removeJavaScriptChannel('SpeleoLocViewer');
    } on Exception catch (_) {
      // Never added, or the platform view is gone.
    }
  }

  @override
  Widget build(BuildContext context) => _gone
      ? const SizedBox.expand()
      : WebViewWidget(
          controller: _web,
          // Every drag over the model turns it; nothing around the viewer may
          // claim the gesture first.
          gestureRecognizers: const {
            Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
          },
        );
}
