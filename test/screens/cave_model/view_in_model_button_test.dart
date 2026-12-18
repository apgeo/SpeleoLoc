import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/screens/cave_model/server_models_sheet.dart';
import 'package:speleoloc/screens/cave_model/view_in_model_button.dart';
import 'package:speleoloc/services/cave_model/cave_model_locator.dart';
import 'package:speleoloc/services/cave_model/current_survey_models.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

class _Locator extends Fake implements CaveModelLocator {
  final asked = <(Uuid, Uuid?)>[];

  @override
  Future<ModelToOpen?> modelToOpen(Uuid caveUuid, {Uuid? cavePlaceUuid}) async {
    asked.add((caveUuid, cavePlaceUuid));
    return null;
  }
}

class _Fetcher implements ServerSurveyModelFetcher {
  final asked = <Uuid>[];

  @override
  Future<ServerModelFetchOutcome> fetch(ServerSurveyModel model) async {
    asked.add(model.modelId);
    return ServerModelFetchOutcome.fetched;
  }
}

/// The app-bar button that opens a cave's 3D model: shown only when there is
/// something to open or to fetch.
void main() {
  final cave = Uuid.v7();
  final place = Uuid.v7();
  final trip = Uuid.v7();

  DocumentationFile document() => DocumentationFile(
    uuid: Uuid.v7(),
    title: 'invented.lox',
    fileName: 'documentation_files/invented.lox',
    fileSize: 1,
    fileType: 'survey_model',
    updatedAt: 0,
  );

  final serverModel = ServerSurveyModel(
    profileUuid: 'p-1',
    modelId: Uuid.v7(),
    documentId: Uuid.v7(),
    name: 'Invented plot',
    format: 'lox',
    sizeBytes: 2048,
    isCurrent: false,
  );

  late _Locator locator;
  late _Fetcher fetcher;

  setUp(() {
    locator = _Locator();
    fetcher = _Fetcher();
  });

  Future<void> show(
    WidgetTester tester, {
    required Future<List<DocumentationFile>> Function() models,
    Future<List<ServerSurveyModel>> Function()? server,
    Uuid? cavePlaceUuid,
    Uuid? replayTripUuid,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          caveModelsProvider(cave).overrideWith((ref) => models()),
          caveServerModelsProvider(
            cave,
          ).overrideWith((ref) => (server ?? () async => const [])()),
          caveModelLocatorProvider.overrideWithValue(locator),
          serverSurveyModelFetcherProvider.overrideWithValue(fetcher),
        ],
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: Scaffold(
            appBar: AppBar(
              actions: [
                ViewInModelButton(
                  caveUuid: cave,
                  cavePlaceUuid: cavePlaceUuid,
                  replayTripUuid: replayTripUuid,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('is hidden while the cave\'s models are still being read', (
    tester,
  ) async {
    final never = Completer<List<DocumentationFile>>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          caveModelsProvider(cave).overrideWith((ref) => never.future),
        ],
        child: MaterialApp(home: ViewInModelButton(caveUuid: cave)),
      ),
    );
    await tester.pump();

    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('is hidden when reading the models failed', (tester) async {
    await show(tester, models: () => Future.error(Exception('invented')));

    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('is hidden when there is no model here or on a server', (
    tester,
  ) async {
    await show(tester, models: () async => const []);

    expect(find.byType(IconButton), findsNothing);
  });

  testWidgets('is hidden when the server lookup fails', (tester) async {
    await show(
      tester,
      models: () async => const [],
      server: () => Future.error(Exception('offline')),
    );

    expect(find.byType(IconButton), findsNothing);
  });

  group('with a model on the phone', () {
    Future<void> shown(WidgetTester tester, {Uuid? p, Uuid? t}) => show(
      tester,
      models: () async => [document()],
      cavePlaceUuid: p,
      replayTripUuid: t,
    );

    testWidgets('opens the cave\'s model', (tester) async {
      await shown(tester);

      expect(find.byTooltip('model_open_cave_model'), findsOneWidget);
      expect(find.byIcon(Icons.view_in_ar), findsOneWidget);
      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(locator.asked, [(cave, null)]);
      // A cave with no model to open says so rather than doing nothing.
      expect(find.text('model_none_for_cave'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('for a place, asks for the model that maps that place', (
      tester,
    ) async {
      await shown(tester, p: place);

      expect(find.byTooltip('model_view_place_in_3d'), findsOneWidget);
      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(locator.asked, [(cave, place)]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('for a trip, offers the replay', (tester) async {
      await shown(tester, t: trip);

      expect(find.byTooltip('model_replay_trip'), findsOneWidget);
      expect(find.byIcon(Icons.replay), findsOneWidget);
      expect(find.byIcon(Icons.view_in_ar), findsNothing);
    });

    testWidgets('a trip wins over a place for the icon and the tooltip', (
      tester,
    ) async {
      await shown(tester, p: place, t: trip);

      expect(find.byTooltip('model_replay_trip'), findsOneWidget);
      expect(find.byTooltip('model_view_place_in_3d'), findsNothing);
    });

    testWidgets('does not offer the server\'s models', (tester) async {
      await show(
        tester,
        models: () async => [document()],
        server: () async => [serverModel],
      );

      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);
    });
  });

  group('with a model only on a server', () {
    testWidgets('offers to fetch it, and opens it once fetched', (
      tester,
    ) async {
      await show(
        tester,
        models: () async => const [],
        server: () async => [serverModel],
        cavePlaceUuid: place,
      );

      expect(find.byTooltip('model_server_models'), findsOneWidget);
      expect(find.byIcon(Icons.view_in_ar), findsNothing);

      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(find.text('Invented plot'), findsOneWidget);

      await tester.tap(find.text('Invented plot'));
      await tester.pumpAndSettle();

      expect(fetcher.asked, [serverModel.modelId]);
      // The fetched model opens as one already on the phone would, for the
      // same place.
      expect(locator.asked, [(cave, place)]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a sheet closed without a fetch opens nothing', (tester) async {
      await show(
        tester,
        models: () async => const [],
        server: () async => [serverModel],
      );

      await tester.tap(find.byType(IconButton));
      await tester.pumpAndSettle();
      expect(find.byType(ServerModelsSheet), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(find.byType(ServerModelsSheet), findsNothing);
      expect(locator.asked, isEmpty);
      expect(fetcher.asked, isEmpty);
    });
  });
}
