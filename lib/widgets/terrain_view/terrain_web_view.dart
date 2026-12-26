import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/widgets/model_viewer/caveview_web_view.dart'
    show allowsViewerNavigation;
import 'package:webview_flutter/webview_flutter.dart';

/// Gives a message to the terrain page.
typedef PostToTerrainPage = Future<void> Function(String message);

/// The terrain page in a WebView of its own. Parked on the blank page when it
/// leaves the tree, as `CaveViewWebView` is.
class TerrainWebView extends StatefulWidget {
  const TerrainWebView({
    super.key,
    required this.pageUri,
    required this.onPage,
    required this.onMessage,
    required this.onFailed,
  });

  final Uri pageUri;
  final ValueChanged<PostToTerrainPage> onPage;
  final ValueChanged<String> onMessage;

  /// What the page cannot say itself: it did not open, or its process died.
  final ValueChanged<TerrainSceneFailed> onFailed;

  @override
  State<TerrainWebView> createState() => _TerrainWebViewState();
}

class _TerrainWebViewState extends State<TerrainWebView> {
  static const _channel = 'SpeleoLocTerrain';

  late final WebViewController _web;

  /// Opening is a chain of platform calls, and one that went on past the
  /// closing would load the page over the blank one it was parked on.
  bool _closed = false;

  /// The process that drew the page died. The view must not be called again.
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController();
    widget.onPage(_post);
    unawaited(_open());
  }

  /// Everything that is set on a new WebView, in this order.
  Future<void> _open() async {
    for (final step in <Future<void> Function()>[
      () => _web.setJavaScriptMode(JavaScriptMode.unrestricted),
      () => _web.setBackgroundColor(Colors.black),
      () => _web.addJavaScriptChannel(
        _channel,
        onMessageReceived: (message) {
          if (mounted) widget.onMessage(message.message);
        },
      ),
      () => _web.setNavigationDelegate(_navigationDelegate()),
      () => _web.loadRequest(widget.pageUri),
    ]) {
      if (_closed || _gone) return;
      await step();
    }
  }

  NavigationDelegate _navigationDelegate() {
    final page = widget.pageUri;
    return NavigationDelegate(
      // The credits hold links, to sites that are of no use in a cave.
      onNavigationRequest: (request) =>
          allowsViewerNavigation(page, request.url)
          ? NavigationDecision.navigate
          : NavigationDecision.prevent,
      onWebResourceError: (error) {
        if (error.errorType ==
            WebResourceErrorType.webContentProcessTerminated) {
          _onProcessGone();
        } else if (error.isForMainFrame != false) {
          _fail(TerrainSceneFailure.page, error.description);
        }
      },
      onHttpError: (error) {
        if (error.request?.uri.path == page.path) {
          _fail(TerrainSceneFailure.page, 'HTTP ${error.response?.statusCode}');
        }
      },
    );
  }

  void _onProcessGone() {
    if (_gone || !mounted) return;
    setState(() => _gone = true);
    _fail(TerrainSceneFailure.renderer, 'the process drawing the page ended');
  }

  void _fail(TerrainSceneFailure failure, String message) {
    if (mounted) widget.onFailed(TerrainSceneFailed(failure, message: message));
  }

  Future<void> _post(String message) async {
    if (_closed || _gone) return;
    await _web.runJavaScript(
      'window.speleolocTerrain.receive(${jsonEncode(message)})',
    );
  }

  @override
  void dispose() {
    _closed = true;
    if (!_gone) unawaited(_release());
    super.dispose();
  }

  /// The plugin destroys the native WebView only when the Dart controller is
  /// garbage-collected. The blank page frees the graphics memory at once, and
  /// goes first: removing a channel that was never added may throw.
  Future<void> _release() async {
    for (final step in <Future<void> Function()>[
      () => _web.loadRequest(Uri.parse('about:blank')),
      () => _web.removeJavaScriptChannel(_channel),
    ]) {
      try {
        await step();
      } on Exception catch (_) {
        // The platform view may already be gone; nothing is left to free.
      }
    }
  }

  @override
  Widget build(BuildContext context) => _gone
      ? const SizedBox.expand()
      : WebViewWidget(
          controller: _web,
          // Every drag moves the camera; nothing around the view may claim
          // the gesture first.
          gestureRecognizers: const {
            Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
          },
        );
}
