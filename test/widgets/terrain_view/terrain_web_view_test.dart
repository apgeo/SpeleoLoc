import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/services/web_view_crash_guard.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_web_view.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
import 'package:webview_flutter_android/webview_flutter_android.dart'
    show AndroidWebViewController;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// The terrain page's WebView: guarded at the moments the guard needs, and
/// left alone once the process that drew it has died.
void main() {
  late _Platform platform;
  late _Guard guard;
  late List<TerrainSceneFailed> failures;
  late PostToTerrainPage post;
  final page = Uri.parse('http://127.0.0.1:40123/token/page/index.html');

  setUp(() {
    WebViewPlatform.instance = platform = _Platform();
    guard = _Guard(() => platform.web.calls);
    failures = [];
  });

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TerrainWebView(
          pageUri: page,
          onPage: (toPage) => post = toPage,
          onMessage: (_) {},
          onFailed: failures.add,
          crashGuard: guard,
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump();
  }

  testWidgets('is guarded first, and again after its navigation delegate', (
    tester,
  ) async {
    await show(tester);
    expect(platform.web.calls, [
      'guard',
      'setJavaScriptMode',
      'setBackgroundColor',
      'addJavaScriptChannel',
      'setPlatformNavigationDelegate',
      'guard',
      'load $page',
    ]);
    await close(tester);
    expect(platform.web.calls.skip(7), [
      'load about:blank',
      'removeJavaScriptChannel',
    ]);
  });

  testWidgets('closed while its navigation delegate is being set, it is left '
      'guarded and without the page', (tester) async {
    final delegate = platform.holdDelegate = Completer<void>();
    await show(tester);
    expect(platform.web.calls.last, 'setPlatformNavigationDelegate');
    await close(tester);
    delegate.complete();
    await tester.pump();
    expect(platform.web.calls.skip(5), contains('guard'));
    expect(platform.web.calls, isNot(contains('load $page')));
  });

  testWidgets('a view whose process died is reported once and left alone', (
    tester,
  ) async {
    await show(tester);
    final before = platform.web.calls.length;
    guard.gone.add(_Web.identifier + 1);
    await tester.pump();
    expect(failures, isEmpty, reason: 'another view died');

    guard.gone.add(_Web.identifier);
    guard.gone.add(_Web.identifier);
    await tester.pump();
    await tester.pump();
    expect(failures.single.failure, TerrainSceneFailure.renderer);
    expect(find.byType(WebViewWidget), findsNothing);
    await post('{}');
    await close(tester);
    expect(platform.web.calls.skip(before), isEmpty);
  });
}

class _Guard implements WebViewCrashGuard {
  _Guard(this._calls);

  final List<String> Function() _calls;
  final gone = StreamController<int>.broadcast();

  @override
  Future<void> install(int webViewIdentifier) async {
    expect(webViewIdentifier, _Web.identifier);
    _calls().add('guard');
  }

  @override
  Stream<int> get rendererGone => gone.stream;
}

class _Platform extends WebViewPlatform {
  late _Web web;

  /// Holds the setting of the navigation delegate until completed.
  Completer<void>? holdDelegate;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => web = _Web(params, holdDelegate);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _Delegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _Widget(params);
}

/// Passes for Android's controller, the only one with an identifier to guard.
class _Web extends PlatformWebViewController
    implements AndroidWebViewController {
  _Web(super.params, this.holdDelegate) : super.implementation();

  static const identifier = 7;
  final Completer<void>? holdDelegate;
  final calls = <String>[];

  @override
  int get webViewIdentifier => identifier;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async =>
      calls.add('setJavaScriptMode');

  @override
  Future<void> setBackgroundColor(Color color) async =>
      calls.add('setBackgroundColor');

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async => calls.add('addJavaScriptChannel');

  @override
  Future<void> removeJavaScriptChannel(String javaScriptChannelName) async =>
      calls.add('removeJavaScriptChannel');

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    calls.add('setPlatformNavigationDelegate');
    await holdDelegate?.future;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async =>
      calls.add('load ${params.uri}');

  @override
  Future<void> runJavaScript(String javaScript) async =>
      calls.add('runJavaScript');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Delegate extends PlatformNavigationDelegate {
  _Delegate(super.params) : super.implementation();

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

class _Widget extends PlatformWebViewWidget {
  _Widget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
