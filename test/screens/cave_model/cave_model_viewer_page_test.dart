import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/services/cave_model/model_viewer_asset_server.dart';
import 'package:speleoloc/services/cave_model/model_viewer_command.dart';
import 'package:speleoloc/services/cave_model/model_viewer_engine.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';
import 'package:speleoloc/services/cave_model/model_viewer_settings.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_host.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_unavailable.dart';

/// The screen around the viewer, with the WebView replaced by a stand-in that
/// records what it is asked and reports what the test says the page reported.
class _FakeViewer implements ModelViewerHost {
  Uri? pageUri;
  ValueChanged<ModelViewerEvent>? report;
  final sent = <ModelViewerCommand>[];

  Widget build({
    required Uri pageUri,
    required ModelViewerController controller,
    required ValueChanged<ModelViewerEvent> onEvent,
  }) {
    this.pageUri = pageUri;
    report = onEvent;
    controller.attach(this);
    return const SizedBox.expand(key: Key('fake-viewer'));
  }

  /// Makes [send] fail as `runJavaScript` does while the page navigates.
  bool failSends = false;

  @override
  Future<void> send(ModelViewerCommand command) async {
    sent.add(command);
    if (failSends) {
      throw PlatformException(code: 'invented', message: 'page navigating');
    }
  }
}

void main() {
  late _FakeViewer viewer;
  late AppDatabase db;
  ModelViewerEngine? servedEngine;

  setUp(() {
    viewer = _FakeViewer();
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  Future<void> open(
    WidgetTester tester,
    String fixture, {
    bool supported = true,
    DocumentationFile? model,
    Uuid? caveUuid,
    Uuid? focusPlaceUuid,
    Duration? loadTimeout,
  }) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            if (loadTimeout != null)
              modelViewerLoadTimeoutProvider.overrideWithValue(loadTimeout),
            modelViewerBuilderProvider.overrideWithValue(
              supported ? viewer.build : null,
            ),
            modelViewerAssetServerFactoryProvider.overrideWithValue((
              file,
              format,
              engine,
            ) {
              servedEngine = engine;
              return ModelViewerAssetServer(
                loadAsset: (_) async => null,
                modelFile: file,
                format: format,
                engine: engine,
              );
            }),
          ],
          child: MaterialApp(
            home: CaveModelViewerPage(
              file: File(fixture),
              title: 'Test Cave',
              model: model,
              caveUuid: caveUuid,
              focusPlaceUuid: focusPlaceUuid,
            ),
          ),
        ),
      );
      // The format is read from the file and a loopback port opened: real
      // I/O, which only completes outside the test's fake clock.
      for (var i = 0; i < 40 && viewer.pageUri == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
    await tester.pump();
  }

  testWidgets('opens the page for a .lox, shows progress until it is drawn', (
    tester,
  ) async {
    await open(tester, 'test_data/cave_models/test_cave.lox');
    expect(viewer.pageUri?.queryParameters['model'], 'model.lox');
    expect(find.byKey(const Key('fake-viewer')), findsOneWidget);
    expect(find.text('model_viewer_loading'), findsOneWidget);

    viewer.report!(const ModelViewerLoaded(stations: 11));
    await tester.pump();
    expect(find.text('model_viewer_loading'), findsNothing);
    expect(find.byTooltip('model_viewer_views'), findsOneWidget);
  });

  testWidgets('draws with the viewer the settings chose', (tester) async {
    await open(tester, 'test_data/cave_models/test_cave.lox');
    expect(servedEngine, ModelViewerEngine.caveview);

    await tester.pumpWidget(const SizedBox());
    viewer = _FakeViewer();
    await tester.runAsync(
      () => ConfigurationRepository(db).writeJson(
        ModelViewerSettings.storageKey,
        const ModelViewerSettings(
          engine: ModelViewerEngine.lochviewer,
        ).toJson(),
      ),
    );
    await open(tester, 'test_data/cave_models/test_cave.lox');
    expect(servedEngine, ModelViewerEngine.lochviewer);
  });

  testWidgets('offers only what the page says it can do', (tester) async {
    await open(tester, 'test_data/cave_models/test_cave.lox');
    viewer.report!(
      const ModelViewerReady(
        engine: 'dankez',
        engineVersion: '2.5.15',
        capabilities: {},
      ),
    );
    viewer.report!(const ModelViewerLoaded(stations: 11));
    await tester.pump();
    expect(find.byTooltip('model_viewer_views'), findsNothing);

    viewer.report!(const ModelViewerStationTapped(station: 'test_cave.main.3'));
    await tester.pumpAndSettle();
    expect(find.text('test_cave.main.3'), findsOneWidget);
    expect(find.text('model_station_centre'), findsNothing);
    // Nothing the page cannot carry out is sent to it.
    expect(viewer.sent, isEmpty);

    // A command refused anyway is no failure of the model.
    viewer.report!(
      const ModelViewerFailed(code: 'unsupported', message: 'setView'),
    );
    await tester.pump();
    expect(find.text('model_viewer_failed'), findsNothing);
  });

  testWidgets('names a .3d by its format whatever the file is called', (
    tester,
  ) async {
    await open(tester, 'test_data/cave_models/test_cave.3d');
    expect(viewer.pageUri?.queryParameters['model'], 'model.3d');
  });

  testWidgets('turns the view from the app bar', (tester) async {
    await open(tester, 'test_data/cave_models/test_cave.lox');
    viewer.report!(const ModelViewerLoaded(stations: 11));
    await tester.pump();

    await tester.tap(find.byTooltip('model_viewer_views'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model_view_east'));
    await tester.pumpAndSettle();
    expect(viewer.sent.whereType<SetModelView>().single.view, ModelView.east);
  });

  testWidgets('a command the page cannot take is logged, not thrown', (
    tester,
  ) async {
    await open(tester, 'test_data/cave_models/test_cave.lox');
    viewer.report!(const ModelViewerLoaded(stations: 11));
    await tester.pump();
    viewer.failSends = true;

    await tester.tap(find.byTooltip('model_viewer_views'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('model_view_east'));
    await tester.pumpAndSettle();

    expect(viewer.sent.whereType<SetModelView>(), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tapped station opens a sheet that centres the view on it', (
    tester,
  ) async {
    await open(tester, 'test_data/cave_models/test_cave.lox');
    viewer.report!(const ModelViewerLoaded(stations: 11));
    viewer.report!(
      const ModelViewerStationTapped(
        station: 'test_cave.main.3',
        x: 15.54,
        y: -7.83,
        z: -4.73,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('test_cave.main.3'), findsOneWidget);

    await tester.tap(find.text('model_station_centre'));
    await tester.pumpAndSettle();
    final focus = viewer.sent.whereType<FocusModelStation>().single;
    expect(focus.station, 'test_cave.main.3');
    expect(find.text('test_cave.main.3'), findsNothing);
  });

  testWidgets('a file the viewer cannot read shows why', (tester) async {
    await open(tester, 'test_data/cave_models/test_cave.lox');
    viewer.report!(
      const ModelViewerFailed(code: 'load', message: 'unsupported version'),
    );
    await tester.pump();
    expect(find.text('model_viewer_failed'), findsOneWidget);
    // The viewer's own words are English and technical: the log keeps them.
    expect(find.text('model_viewer_cannot_read'), findsOneWidget);
    expect(find.text('unsupported version'), findsNothing);
    expect(find.byKey(const Key('fake-viewer')), findsNothing);
  });

  testWidgets('a file that is no survey model never reaches the viewer', (
    tester,
  ) async {
    await open(tester, 'pubspec.yaml');
    expect(viewer.pageUri, isNull);
    expect(find.text('model_viewer_not_a_model'), findsOneWidget);
  });

  testWidgets('says so where the platform has no WebView', (tester) async {
    await open(tester, 'test_data/cave_models/test_cave.lox', supported: false);
    expect(find.byType(ModelViewerUnavailable), findsOneWidget);
    expect(viewer.pageUri, isNull);
  });

  group('when the page does not come up', () {
    const fixture = 'test_data/cave_models/test_cave.lox';

    Future<void> waitReal(WidgetTester tester) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump();
    }

    testWidgets('a script error before the model is drawn ends the spinner', (
      tester,
    ) async {
      await open(tester, fixture);
      viewer.report!(
        const ModelViewerFailed(code: 'script', message: 'no WebGL'),
      );
      await tester.pump();

      expect(find.text('model_viewer_loading'), findsNothing);
      expect(find.text('model_viewer_cannot_show'), findsOneWidget);
      expect(find.text('retry'), findsOneWidget);
      expect(find.text('back'), findsOneWidget);
      expect(find.byKey(const Key('fake-viewer')), findsNothing);
    });

    testWidgets('a page the WebView could not open ends the spinner', (
      tester,
    ) async {
      await open(tester, fixture);
      viewer.report!(const ModelViewerFailed(code: 'page', message: 'net'));
      await tester.pump();

      expect(find.text('model_viewer_loading'), findsNothing);
      expect(find.text('model_viewer_cannot_show'), findsOneWidget);
    });

    testWidgets('a page that never answers gives up after the timeout', (
      tester,
    ) async {
      await open(
        tester,
        fixture,
        loadTimeout: const Duration(milliseconds: 100),
      );
      expect(find.text('model_viewer_loading'), findsOneWidget);

      await waitReal(tester);

      expect(find.text('model_viewer_loading'), findsNothing);
      expect(find.text('model_viewer_cannot_show'), findsOneWidget);
    });

    testWidgets('a page that came up is not timed out while it parses', (
      tester,
    ) async {
      await open(
        tester,
        fixture,
        loadTimeout: const Duration(milliseconds: 100),
      );
      viewer.report!(
        const ModelViewerReady(engine: 'caveview', engineVersion: '2'),
      );
      await tester.pump();

      await waitReal(tester);

      expect(find.text('model_viewer_cannot_show'), findsNothing);
      expect(find.text('model_viewer_loading'), findsOneWidget);
      expect(find.byKey(const Key('fake-viewer')), findsOneWidget);
      viewer.report!(const ModelViewerLoaded(stations: 11));
      await tester.pump();
      expect(find.byTooltip('model_viewer_views'), findsOneWidget);
    });

    testWidgets('a drawn model does not time out', (tester) async {
      await open(
        tester,
        fixture,
        loadTimeout: const Duration(milliseconds: 100),
      );
      viewer.report!(const ModelViewerLoaded(stations: 11));
      await tester.pump();

      await waitReal(tester);

      expect(find.text('model_viewer_cannot_show'), findsNothing);
      expect(find.byTooltip('model_viewer_views'), findsOneWidget);
    });

    testWidgets('an error after the model is shown keeps the viewer', (
      tester,
    ) async {
      await open(tester, fixture);
      viewer.report!(const ModelViewerLoaded(stations: 11));
      await tester.pump();

      viewer.report!(const ModelViewerFailed(code: 'load', message: 'route'));
      viewer.report!(const ModelViewerFailed(code: 'script', message: 'x'));
      await tester.pump();

      expect(find.text('model_viewer_failed'), findsNothing);
      expect(find.byKey(const Key('fake-viewer')), findsOneWidget);
    });

    testWidgets('retry opens a fresh page', (tester) async {
      await open(tester, fixture);
      final first = viewer.pageUri;
      viewer.report!(const ModelViewerFailed(code: 'script', message: 'x'));
      await tester.pump();
      viewer.pageUri = null;

      await tester.runAsync(() async {
        await tester.tap(find.text('retry'));
        for (var i = 0; i < 40 && viewer.pageUri == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pump();

      expect(viewer.pageUri, isNotNull);
      expect(viewer.pageUri, isNot(first));
      expect(find.text('model_viewer_cannot_show'), findsNothing);
      expect(find.text('model_viewer_loading'), findsOneWidget);
    });
  });
}
