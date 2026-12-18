import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/widgets/model_viewer/caveview_web_view.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// The native WebView is freed only when its Dart controller is collected, so
/// the screen parks it on a blank page when it closes — even when it closes
/// before the page has finished being set up.
void main() {
  late _FakeWebViewPlatform platform;
  final page = Uri.parse('http://127.0.0.1:40123/viewer/index.html');

  setUp(() => WebViewPlatform.instance = platform = _FakeWebViewPlatform());

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: CaveViewWebView(
        pageUri: page,
        controller: ModelViewerController(),
        onEvent: (_) {},
      ),
    ),
  );

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
  }

  testWidgets('a screen closed once the page is up parks it', (tester) async {
    await show(tester);
    await tester.pump();
    expect(platform.web.loads, <String>[page.toString()]);

    await close(tester);

    expect(platform.web.loads, <String>[page.toString(), 'about:blank']);
    expect(platform.web.channels, isEmpty);
  });

  testWidgets('a screen closed while the page is set up never opens it, and '
      'parks the view', (tester) async {
    final setUp = platform.holdSetUp = Completer<void>();
    await show(tester);

    await close(tester);
    setUp.complete();
    await tester.pump();

    expect(platform.web.loads, <String>['about:blank']);
  });
}

class _FakeWebViewPlatform extends WebViewPlatform {
  late _FakeController web;

  /// Holds the first step of setting the page up until completed.
  Completer<void>? holdSetUp;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => web = _FakeController(params, holdSetUp);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

/// Records what is loaded. Removing a channel never added throws, as a
/// platform may.
class _FakeController extends PlatformWebViewController {
  _FakeController(super.params, this.holdSetUp) : super.implementation();

  final loads = <String>[];
  final channels = <String>{};
  final Completer<void>? holdSetUp;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {
    await holdSetUp?.future;
  }

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {
    channels.add(javaScriptChannelParams.name);
  }

  @override
  Future<void> removeJavaScriptChannel(String javaScriptChannelName) async {
    if (!channels.remove(javaScriptChannelName)) {
      throw const _NoSuchChannel();
    }
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    loads.add(params.uri.toString());
  }
}

class _NoSuchChannel implements Exception {
  const _NoSuchChannel();
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {}

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback onHttpError) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
