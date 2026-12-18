import 'dart:async';
import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/screens/cave_model/server_models_sheet.dart';
import 'package:speleoloc/services/cave_model/current_survey_models.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

class _Fetcher implements ServerSurveyModelFetcher {
  _Fetcher(this.outcome);

  final ServerModelFetchOutcome outcome;
  final asked = <Uuid>[];

  @override
  Future<ServerModelFetchOutcome> fetch(ServerSurveyModel model) async {
    asked.add(model.modelId);
    return outcome;
  }
}

class _Pending implements ServerSurveyModelFetcher {
  final asked = <Uuid>[];
  final reply = Completer<ServerModelFetchOutcome>();

  @override
  Future<ServerModelFetchOutcome> fetch(ServerSurveyModel model) {
    asked.add(model.modelId);
    return reply.future;
  }
}

class _Throwing implements ServerSurveyModelFetcher {
  @override
  Future<ServerModelFetchOutcome> fetch(ServerSurveyModel model) =>
      throw const FileSystemException('disk full');
}

/// The list of a cave's models still on the server: one tap fetches a model,
/// and the sheet hands back its document so the viewer can open it.
void main() {
  final cave = Uuid.v7();
  final model = ServerSurveyModel(
    profileUuid: 'p-1',
    modelId: Uuid.v7(),
    documentId: Uuid.v7(),
    name: 'Invented plot',
    format: 'lox',
    sizeBytes: 2048,
    isCurrent: true,
  );

  Future<Uuid?> open(
    WidgetTester tester,
    ServerSurveyModelFetcher fetcher, {
    bool toasts = false,
  }) async {
    Uuid? result;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          caveServerModelsProvider(
            cave,
          ).overrideWith((ref) async => <ServerSurveyModel>[model]),
          serverSurveyModelFetcherProvider.overrideWithValue(fetcher),
        ],
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              if (toasts) const AppToastHost(),
            ],
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await showServerModelsSheet(context, cave),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Invented plot'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
    await tester.tap(find.text('Invented plot'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('a fetched model is handed back by its document', (tester) async {
    final fetcher = _Fetcher(ServerModelFetchOutcome.fetched);
    expect(await open(tester, fetcher), model.documentId);
    expect(fetcher.asked, <Uuid>[model.modelId]);
  });

  testWidgets('a refused model keeps the sheet open', (tester) async {
    final fetcher = _Fetcher(ServerModelFetchOutcome.refused);
    expect(await open(tester, fetcher), isNull);
    expect(find.text('Invented plot'), findsOneWidget);
  });

  testWidgets('no connection says so and leaves the tiles usable', (
    tester,
  ) async {
    final fetcher = _Fetcher(ServerModelFetchOutcome.offline);
    expect(await open(tester, fetcher, toasts: true), isNull);
    expect(find.text('model_server_offline'), findsOneWidget);

    final tile = tester.widget<ListTile>(find.byType(ListTile).last);
    expect(tile.enabled, isTrue);
    // Let the toasts expire so no timer outlives the test.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a fetch that throws does not lock the sheet', (tester) async {
    expect(await open(tester, _Throwing(), toasts: true), isNull);
    expect(find.text('model_server_failed'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final tile = tester.widget<ListTile>(find.byType(ListTile).last);
    expect(tile.enabled, isTrue);
    await tester.pump(const Duration(seconds: 6));
  });

  group('what the sheet shows around the list', () {
    ServerSurveyModel named(String name) => ServerSurveyModel(
      profileUuid: 'p-1',
      modelId: Uuid.v7(),
      documentId: Uuid.v7(),
      name: name,
      format: 'lox',
      isCurrent: false,
    );

    Future<void> show(
      WidgetTester tester,
      Future<List<ServerSurveyModel>> Function() models, [
      ServerSurveyModelFetcher? fetcher,
    ]) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            caveServerModelsProvider(cave).overrideWith((ref) => models()),
            serverSurveyModelFetcherProvider.overrideWithValue(
              fetcher ?? _Fetcher(ServerModelFetchOutcome.fetched),
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => Stack(
              children: [
                SizedBox.expand(child: child),
                const AppToastHost(),
              ],
            ),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showServerModelsSheet(context, cave),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('while the list is read, only the heading shows', (
      tester,
    ) async {
      final reply = Completer<List<ServerSurveyModel>>();
      await show(tester, () => reply.future);

      expect(find.text('model_server_models'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);

      reply.complete([named('First plot')]);
      await tester.pumpAndSettle();
      expect(find.text('First plot'), findsOneWidget);
    });

    testWidgets('a list that could not be read shows no raw error', (
      tester,
    ) async {
      await show(
        tester,
        () => Future.error(Exception('invented socket failure')),
      );

      expect(find.text('model_server_models'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);
      expect(find.textContaining('invented socket failure'), findsNothing);
      expect(find.textContaining('Exception'), findsNothing);
    });

    testWidgets('an empty list shows the heading and its hint only', (
      tester,
    ) async {
      await show(tester, () async => const <ServerSurveyModel>[]);

      expect(find.text('model_server_models'), findsOneWidget);
      expect(find.text('model_server_models_hint'), findsOneWidget);
      expect(find.byIcon(Icons.cloud_download_outlined), findsNothing);
    });

    testWidgets('a model with no name is shown as untitled', (tester) async {
      await show(
        tester,
        () async => [
          ServerSurveyModel(
            profileUuid: 'p-1',
            modelId: Uuid.v7(),
            documentId: Uuid.v7(),
            format: 'th2',
            isCurrent: true,
          ),
        ],
      );

      expect(find.text('model_untitled'), findsOneWidget);
      expect(find.text('.th2 · model_server_current'), findsOneWidget);
    });

    testWidgets('sizes are shown in the unit that fits', (tester) async {
      ServerSurveyModel sized(String name, int bytes) => ServerSurveyModel(
        profileUuid: 'p-1',
        modelId: Uuid.v7(),
        documentId: Uuid.v7(),
        name: name,
        format: 'lox',
        sizeBytes: bytes,
        isCurrent: false,
      );
      await show(
        tester,
        () async => [
          sized('a', 512),
          sized('b', 1536),
          sized('c', 5 * 1024 * 1024),
        ],
      );

      expect(find.text('.lox · 512 B'), findsOneWidget);
      expect(find.text('.lox · 1.5 KB'), findsOneWidget);
      expect(find.text('.lox · 5.0 MB'), findsOneWidget);
    });

    testWidgets('one fetch at a time: the tapped tile spins, all are locked', (
      tester,
    ) async {
      final fetcher = _Pending();
      final first = named('First plot');
      await show(tester, () async => [first, named('Second plot')], fetcher);

      await tester.tap(find.text('First plot'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      for (final tile in tester.widgetList<ListTile>(
        find.widgetWithIcon(ListTile, Icons.cloud_download_outlined),
      )) {
        expect(tile.enabled, isFalse);
      }

      await tester.tap(find.text('Second plot'));
      await tester.pump();
      expect(fetcher.asked, [first.modelId]);

      fetcher.reply.complete(ServerModelFetchOutcome.fetched);
      await tester.pumpAndSettle();
      expect(find.byType(ServerModelsSheet), findsNothing);
    });

    testWidgets('a sheet dismissed during a fetch is not touched after it', (
      tester,
    ) async {
      final fetcher = _Pending();
      await show(tester, () async => [named('First plot')], fetcher);

      await tester.tap(find.text('First plot'));
      await tester.pump();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(ServerModelsSheet), findsNothing);

      fetcher.reply.complete(ServerModelFetchOutcome.failed);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Nothing is shown for a fetch whose sheet is gone.
      expect(find.text('model_server_failed'), findsNothing);
    });

    testWidgets('a model fetched after the sheet was dismissed is listed as '
        'held', (tester) async {
      final fetcher = _Pending();
      var modelReads = 0;
      var serverReads = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            caveModelsProvider(cave).overrideWith((ref) async {
              modelReads++;
              return <DocumentationFile>[];
            }),
            caveServerModelsProvider(cave).overrideWith((ref) async {
              serverReads++;
              return [named('First plot')];
            }),
            serverSurveyModelFetcherProvider.overrideWithValue(fetcher),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                // What the screen's button does: keep both lists watched.
                ref.watch(caveModelsProvider(cave));
                ref.watch(caveServerModelsProvider(cave));
                return TextButton(
                  onPressed: () => showServerModelsSheet(context, cave),
                  child: const Text('open'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('First plot'));
      await tester.pump();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect((modelReads, serverReads), (1, 1));

      fetcher.reply.complete(ServerModelFetchOutcome.fetched);
      await tester.pumpAndSettle();

      // The file is on the phone now whether or not the sheet is still up,
      // so what the screen watches must be read again.
      expect((modelReads, serverReads), (2, 2));
    });

    for (final (outcome, message) in [
      (ServerModelFetchOutcome.signIn, 'model_server_sign_in'),
      (ServerModelFetchOutcome.refused, 'model_server_refused'),
      (ServerModelFetchOutcome.failed, 'model_server_failed'),
    ]) {
      testWidgets('${outcome.name} says so and unlocks the tiles', (
        tester,
      ) async {
        await show(
          tester,
          () async => [named('First plot')],
          _Fetcher(outcome),
        );

        await tester.tap(find.text('First plot'));
        await tester.pumpAndSettle();

        expect(find.text(message), findsOneWidget);
        expect(find.byType(ServerModelsSheet), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        await tester.pump(const Duration(seconds: 6));
      });
    }
  });
}
