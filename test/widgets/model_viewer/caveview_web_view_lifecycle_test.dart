import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_model/model_viewer_command.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';
import 'package:speleoloc/services/web_view_crash_guard.dart';
import 'package:speleoloc/widgets/model_viewer/caveview_web_view.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewWidget;
import 'package:webview_flutter_android/webview_flutter_android.dart'
    show AndroidWebViewController;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// The native WebView is freed only when its Dart controller is collected, so
/// the screen parks it on a blank page when it closes — even when it closes
/// before the page has finished being set up. A view whose renderer died is
/// the exception: nothing may be asked of it again.
void main() {
  late _FakeWebViewPlatform platform;
  late _FakeCrashGuard guard;
  late ModelViewerController controller;
  late List<ModelViewerEvent> events;
  final page = Uri.parse('http://127.0.0.1:40123/viewer/index.html');

  setUp(() {
    WebViewPlatform.instance = platform = _FakeWebViewPlatform();
    guard = _FakeCrashGuard(() => platform.web.calls);
    controller = ModelViewerController();
    events = [];
  });

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: CaveViewWebView(
        pageUri: page,
        controller: controller,
        onEvent: events.add,
        crashGuard: guard,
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

  testWidgets('the view is guarded first, and again once its navigation '
      'delegate has replaced the guard, before any page', (tester) async {
    await show(tester);
    await tester.pump();

    expect(platform.web.calls, <String>[
      'guard ${_FakeController.identifier}',
      'setJavaScriptMode',
      'setBackgroundColor',
      'addJavaScriptChannel',
      'setPlatformNavigationDelegate',
      'guard ${_FakeController.identifier}',
      'loadRequest',
    ]);
  });

  testWidgets('a screen closed while its navigation delegate is being set '
      'leaves the view guarded', (tester) async {
    final delegate = platform.holdDelegate = Completer<void>();
    await show(tester);
    await tester.pump();
    expect(platform.web.calls.last, 'setPlatformNavigationDelegate');

    await close(tester);
    delegate.complete();
    await tester.pump();

    expect(
      platform.web.calls.skipWhile((c) => c != 'setPlatformNavigationDelegate'),
      contains('guard ${_FakeController.identifier}'),
    );
    expect(platform.web.loads, <String>['about:blank']);
  });

  group('when the renderer dies', () {
    Future<void> die(WidgetTester tester) async {
      guard.gone.add(_FakeController.identifier);
      // Once for the news to arrive, once for the frame it asks for.
      await tester.pump();
      await tester.pump();
    }

    testWidgets('the dead view is reported, taken down and left alone', (
      tester,
    ) async {
      await show(tester);
      await tester.pump();
      final before = platform.web.calls.length;

      await die(tester);
      expect(events.single, isA<ModelViewerFailed>());
      expect((events.single as ModelViewerFailed).code, 'renderer');
      expect(find.byType(WebViewWidget), findsNothing);
      await expectLater(
        controller.send(const ListModelStations()),
        throwsA(isA<ModelViewerGoneException>()),
      );
      await close(tester);

      expect(platform.web.calls.skip(before), isEmpty);
    });

    testWidgets('a command the page never answered fails', (tester) async {
      await show(tester);
      await tester.pump();
      platform.web.scriptAnswer = Completer<void>();
      Object? failure;
      unawaited(
        controller
            .send(const ListModelStations())
            .then((_) {}, onError: (Object e) => failure = e),
      );
      await tester.pump();
      expect(failure, isNull);

      await die(tester);
      expect(failure, isA<ModelViewerGoneException>());

      // An answer after all is too late to matter.
      platform.web.scriptAnswer!.complete();
      await tester.pump();
    });

    testWidgets('the page is not loaded into a view lost while set up', (
      tester,
    ) async {
      final setUp = platform.holdSetUp = Completer<void>();
      await show(tester);

      await die(tester);
      setUp.complete();
      await tester.pump();

      expect(platform.web.loads, isEmpty);
    });

    testWidgets('a view lost while its delegate is being set is left alone', (
      tester,
    ) async {
      final delegate = platform.holdDelegate = Completer<void>();
      await show(tester);
      await tester.pump();
      final before = platform.web.calls.length;

      await die(tester);
      delegate.complete();
      await tester.pump();

      expect(platform.web.calls.skip(before), isEmpty);
    });

    testWidgets('another view\'s renderer is no concern of this one', (
      tester,
    ) async {
      await show(tester);
      await tester.pump();

      guard.gone.add(_FakeController.identifier + 1);
      await tester.pump();

      expect(events, isEmpty);
      expect(find.byType(WebViewWidget), findsOneWidget);
    });

    testWidgets('a viewer closed before it hears nothing', (tester) async {
      await show(tester);
      await tester.pump();
      await close(tester);

      await die(tester);

      expect(events, isEmpty);
    });

    testWidgets('iOS reports it as a page error, and it reads the same', (
      tester,
    ) async {
      await show(tester);
      await tester.pump();

      platform.delegate.onWebResourceError!(
        const WebResourceError(
          errorCode: 2,
          description: '',
          errorType: WebResourceErrorType.webContentProcessTerminated,
          isForMainFrame: true,
        ),
      );
      await tester.pump();

      expect((events.single as ModelViewerFailed).code, 'renderer');
      expect(find.byType(WebViewWidget), findsNothing);
      await close(tester);
      expect(platform.web.loads, <String>[page.toString()]);
    });

    testWidgets('any other page error leaves the view up', (tester) async {
      await show(tester);
      await tester.pump();

      platform.delegate.onWebResourceError!(
        const WebResourceError(
          errorCode: -6,
          description: 'refused',
          errorType: WebResourceErrorType.connect,
          isForMainFrame: true,
        ),
      );
      await tester.pump();

      expect((events.single as ModelViewerFailed).code, 'page');
      expect(find.byType(WebViewWidget), findsOneWidget);
    });
  });
}

/// Records in the view's own list, so that the order against the plugin's
/// calls shows.
class _FakeCrashGuard implements WebViewCrashGuard {
  _FakeCrashGuard(this._calls);

  final List<String> Function() _calls;
  final gone = StreamController<int>.broadcast();

  @override
  Future<void> install(int webViewIdentifier) async =>
      _calls().add('guard $webViewIdentifier');

  @override
  Stream<int> get rendererGone => gone.stream;
}

class _FakeWebViewPlatform extends WebViewPlatform {
  late _FakeController web;
  late _FakeNavigationDelegate delegate;

  /// Holds the first step of setting the page up until completed.
  Completer<void>? holdSetUp;

  /// Holds the setting of the navigation delegate until completed.
  Completer<void>? holdDelegate;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => web = _FakeController(params, holdSetUp, holdDelegate);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => delegate = _FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

/// Records what is loaded. Removing a channel never added throws, as a
/// platform may. It passes for Android's controller, the only one with an
/// identifier to guard.
class _FakeController extends PlatformWebViewController
    implements AndroidWebViewController {
  _FakeController(super.params, this.holdSetUp, this.holdDelegate)
    : super.implementation();

  static const identifier = 7;

  final calls = <String>[];
  final loads = <String>[];
  final channels = <String>{};
  final Completer<void>? holdSetUp;
  final Completer<void>? holdDelegate;
  Completer<void>? scriptAnswer;

  @override
  int get webViewIdentifier => identifier;

  @override
  Future<void> runJavaScript(String javaScript) async {
    calls.add('runJavaScript');
    await scriptAnswer?.future;
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {
    calls.add('setJavaScriptMode');
    await holdSetUp?.future;
  }

  @override
  Future<void> setBackgroundColor(Color color) async =>
      calls.add('setBackgroundColor');

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {
    calls.add('addJavaScriptChannel');
    channels.add(javaScriptChannelParams.name);
  }

  @override
  Future<void> removeJavaScriptChannel(String javaScriptChannelName) async {
    calls.add('removeJavaScriptChannel');
    if (!channels.remove(javaScriptChannelName)) {
      throw const _NoSuchChannel();
    }
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    calls.add('setPlatformNavigationDelegate');
    await holdDelegate?.future;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    calls.add('loadRequest');
    loads.add(params.uri.toString());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoSuchChannel implements Exception {
  const _NoSuchChannel();
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  WebResourceErrorCallback? onWebResourceError;

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback onNavigationRequest,
  ) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async => this.onWebResourceError = onWebResourceError;

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback onHttpError) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
