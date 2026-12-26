import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/services/cave_model/model_viewer_command.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';
import 'package:speleoloc/services/cave_model/model_viewer_settings.dart';
import 'package:speleoloc/services/web_view_crash_guard.dart';
import 'package:speleoloc/state/model_viewer_settings_notifier.dart';
import 'package:speleoloc/widgets/model_viewer/caveview_web_view.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'
    show LoadRequestParams, PlatformWebViewController;

import 'support/cave_model_fixtures.dart';

/// What the caver sees when the process drawing the 3D viewer dies: the
/// screen's error with a retry, and not the phone's home screen. Android 8
/// and later only.
///
/// `--dart-define=WEBVIEW_CRASH_GUARD=false` runs it without the guard, to
/// see that Android then does end the app, and this test with it.
const _guarded = bool.fromEnvironment(
  'WEBVIEW_CRASH_GUARD',
  defaultValue: true,
);

/// `--dart-define=WEBVIEW_DRAWS_MODEL=false` is for a system image whose
/// WebView is too old for the viewer's scripts, which need Chromium 86: the
/// emulator images before Android 12 come with older ones. The viewer's page
/// then only has to load, which is all the renderer's death is about.
const _drawsModel = bool.fromEnvironment(
  'WEBVIEW_DRAWS_MODEL',
  defaultValue: true,
);

/// The viewer settings as the test sets them, never read from or written to
/// the device's database.
class _DefaultSettings extends ModelViewerSettingsNotifier {
  @override
  Future<ModelViewerSettings> build() async => const ModelViewerSettings();
}

/// One time the viewer was built.
class _Opened {
  _Opened(this.controller);

  final ModelViewerController controller;
  final events = <ModelViewerEvent>[];

  bool get drawn => events.whereType<ModelViewerLoaded>().isNotEmpty;
  bool get lost =>
      events.whereType<ModelViewerFailed>().any((e) => e.code == 'renderer');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final guard = _guarded
      ? AndroidWebViewCrashGuard()
      : const NoWebViewCrashGuard();
  late Map<Uri, _Opened> opened;
  late File model;

  setUp(() async {
    opened = {};
    final dir = await Directory.systemTemp.createTemp('cave_model');
    model = File('${dir.path}/test_cave.lox')
      ..writeAsBytesSync(base64Decode(testCaveLoxBase64));
  });

  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        modelViewerSettingsProvider.overrideWith(_DefaultSettings.new),
        modelViewerBuilderProvider.overrideWithValue(({
          required pageUri,
          required controller,
          required onEvent,
        }) {
          final viewer = opened.putIfAbsent(pageUri, () => _Opened(controller));
          return CaveViewWebView(
            pageUri: pageUri,
            controller: controller,
            crashGuard: guard,
            onEvent: (event) {
              viewer.events.add(event);
              onEvent(event);
            },
          );
        }),
      ],
      child: MaterialApp(
        home: CaveModelViewerPage(file: model, title: 'model'),
      ),
    ),
  );

  Future<bool> waitUntil(
    WidgetTester tester,
    bool Function() done, {
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final until = DateTime.now().add(timeout);
    while (!done()) {
      if (DateTime.now().isAfter(until)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await tester.pump();
    }
    return true;
  }

  PlatformWebViewController webOf(WidgetTester tester) => tester
      .widget<WebViewWidget>(find.byType(WebViewWidget))
      .platform
      .params
      .controller;

  /// The viewer built last has its page up, with the model drawn on it.
  Future<bool> isUp(WidgetTester tester) async {
    final viewer = opened.values.last;
    if (_drawsModel) return waitUntil(tester, () => viewer.drawn);
    for (var i = 0; i < 100; i++) {
      final loaded = await webOf(tester)
          .runJavaScriptReturningResult(
            "document.readyState === 'complete' && "
            "document.getElementById('model') !== null",
          )
          .timeout(const Duration(seconds: 10));
      if ('$loaded' == 'true') return true;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await tester.pump();
    }
    return false;
  }

  // The first address ends the renderer as a fault of its own would, the
  // second as Android does when it wants the memory back.
  for (final address in ['chrome://crash', 'chrome://kill']) {
    testWidgets('$address leaves an error, and retry draws the model again', (
      tester,
    ) async {
      // A closed viewer stays parked in memory until its controller is
      // collected, and shares the renderer that is about to die: each of
      // them can end the app too. Holding on to the controllers keeps all
      // three there whenever the collector runs.
      final parked = <PlatformWebViewController>[];
      for (var i = 1; i <= 3; i++) {
        await open(tester);
        expect(
          await waitUntil(tester, () => opened.length == i),
          isTrue,
          reason: 'viewer $i was built',
        );
        expect(await isUp(tester), isTrue, reason: 'viewer $i opened');
        parked.add(webOf(tester));
        await tester.pumpWidget(const SizedBox());
      }

      await open(tester);
      expect(await waitUntil(tester, () => opened.length == 4), isTrue);
      final viewer = opened.values.last;
      expect(await isUp(tester), isTrue);

      debugPrint('ending the renderer with $address');
      await webOf(
        tester,
      ).loadRequest(LoadRequestParams(uri: Uri.parse(address)));
      expect(
        await waitUntil(
          tester,
          () => viewer.lost,
          timeout: const Duration(seconds: 30),
        ),
        isTrue,
        reason: 'the viewer was told its renderer died',
      );
      await tester.pump();
      expect(find.byType(WebViewWidget), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);
      // Nothing is asked of the dead view, and nobody waits for it.
      await viewer.controller
          .send(const ListModelStations())
          .timeout(const Duration(seconds: 5));

      // Android tells every view in turn; one without the guard would end
      // the app about now.
      await Future<void>.delayed(const Duration(seconds: 3));
      await tester.tap(find.byType(FilledButton));
      expect(await waitUntil(tester, () => opened.length == 5), isTrue);
      expect(await isUp(tester), isTrue);
      await tester.pump();
      expect(find.byType(WebViewWidget), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      expect(opened.values.last.events.whereType<ModelViewerFailed>(), isEmpty);
      await tester.pumpWidget(const SizedBox());
      debugPrint('survived $address with ${parked.length} parked viewers');
    });
  }
}
