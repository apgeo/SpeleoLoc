import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/generated_qr_code_viewer.dart';
import 'package:speleoloc/screens/home_page.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/change_log_rows.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The cave list of the home page over an in-memory database: what it shows,
/// deleting the selected caves (two questions, nothing else touched, the
/// running trip, a failure half way) and which places go to the QR codes.
/// All names are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FailingCaves caves;
  late Directory root;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('home_page_caves_test');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => caves = _FailingCaves(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    // Built outside the test's fake clock, which their database work must
    // not be tied to.
    container.read(caveRepositoryProvider);
    container.read(cavePlaceRepositoryProvider);
    container.read(caveTripServiceProvider);
    // Somebody is chosen, or the page asks who is using the app first.
    final user = await container
        .read(userRepositoryProvider)
        .addUser(username: 'invented_caver');
    await container.read(currentUserServiceProvider).setCurrentUser(user);
  });

  tearDown(() async {
    await LocServ.inst.setLocale('en');
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  String t(String key) => LocServ.inst.t(key);

  Future<T> real<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> wait(WidgetTester tester) async {
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
  }

  Future<void> tapAndWait(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await wait(tester);
  }

  /// A cave with a main entrance and [others] further places.
  Future<Uuid> seedCave(
    WidgetTester tester,
    String title, {
    int others = 0,
    Uuid? surfaceAreaUuid,
  }) => real(tester, () async {
    final cave = await caves.addCave(title, surfaceAreaUuid: surfaceAreaUuid);
    final places = container.read(cavePlaceRepositoryProvider);
    await places.addCavePlace(
      cave,
      '$title mouth',
      isEntrance: true,
      isMainEntrance: true,
    );
    for (var i = 0; i < others; i++) {
      await places.addCavePlace(cave, '$title station $i');
    }
    return cave;
  });

  Future<List<String>> titles(WidgetTester tester) async =>
      (await real(tester, () => caves.getCaves())).map((c) => c.title).toList();

  Future<void> open(WidgetTester tester) async {
    mockPathProvider(documents: root, temporary: root);
    await pumpScreenWithToasts(
      tester,
      container,
      const HomePage(title: 'Invented'),
    );
    await tester.pumpAndSettle();
    // An empty list makes development builds offer sample data.
    if (find.text(t('populate_test_data_title')).evaluate().isNotEmpty) {
      await tapAndWait(tester, find.text(t('no')));
    }
  }

  /// The page's watch on the caves ends with a timer of drift's.
  Future<void> close(WidgetTester tester) async {
    await drainToasts(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> select(WidgetTester tester, List<String> picked) async {
    await tapAndWait(tester, find.byIcon(Icons.checklist));
    for (final title in picked) {
      await tapAndWait(tester, find.text(title));
    }
  }

  Finder dialogButton(String key) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text(t(key)),
  );

  Future<void> pressDelete(WidgetTester tester) =>
      tapAndWait(tester, find.byIcon(Icons.delete_sweep));

  testWidgets('each cave shows its surface area and how many places it has', (
    tester,
  ) async {
    final area = await real(
      tester,
      () => caves.addSurfaceArea(title: 'Karst A'),
    );
    await seedCave(tester, 'Invented cave', others: 2, surfaceAreaUuid: area);
    await open(tester);

    expect(find.text('Invented cave'), findsOneWidget);
    expect(find.text('Karst A'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a long list reaches its oldest cave', (tester) async {
    await real(tester, () async {
      for (var i = 1; i <= 80; i++) {
        await caves.addCave('Invented cave $i');
      }
    });
    await open(tester);
    expect(find.textContaining('(80)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Invented cave 1'),
      500,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Invented cave 1'), findsOneWidget);
    await close(tester);
  });

  group('deleting the selected caves', () {
    testWidgets('asks twice, and saying no to either question keeps '
        'everything', (tester) async {
      await seedCave(tester, 'Alpha');
      await seedCave(tester, 'Beta');
      await open(tester);

      await select(tester, ['Alpha']);
      await pressDelete(tester);
      await tapAndWait(tester, dialogButton('cancel'));
      expect(await titles(tester), unorderedEquals(['Alpha', 'Beta']));

      await select(tester, ['Alpha']);
      await pressDelete(tester);
      await tapAndWait(tester, dialogButton('delete'));
      await tapAndWait(tester, dialogButton('cancel'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(await titles(tester), unorderedEquals(['Alpha', 'Beta']));
      await close(tester);
    });

    testWidgets('removes the selected caves only, with their places, and '
        'logs it', (tester) async {
      final alpha = await seedCave(tester, 'Alpha', others: 1);
      final beta = await seedCave(tester, 'Beta', others: 1);
      await seedCave(tester, 'Gamma');
      await open(tester);

      await select(tester, ['Alpha', 'Gamma']);
      await pressDelete(tester);
      await tapAndWait(tester, dialogButton('delete'));
      await tapAndWait(tester, dialogButton('delete'));

      expect(await titles(tester), ['Beta']);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Beta'), findsOneWidget);
      final places = await real(tester, () => db.select(db.cavePlaces).get());
      expect(places.map((p) => p.caveUuid).toSet(), {beta});
      expect(places, hasLength(2));
      final deleted = (await real(
        tester,
        () => loggedChanges(db, 'caves'),
      )).where((c) => c.type == ChangeType.delete);
      expect(deleted, hasLength(2));
      expect(deleted.map((c) => c.entity), contains(alpha));
      await close(tester);
    });

    testWidgets('ends the trip that was recording in a deleted cave', (
      tester,
    ) async {
      final alpha = await seedCave(tester, 'Alpha');
      final trips = container.read(caveTripServiceProvider);
      await real(tester, () => trips.startTrip(alpha, 'Invented trip'));
      expect(trips.activeTripIdNotifier.value, isNotNull);
      await open(tester);

      await select(tester, ['Alpha']);
      await pressDelete(tester);
      await tapAndWait(tester, dialogButton('delete'));
      await tapAndWait(tester, dialogButton('delete'));

      expect(await titles(tester), isEmpty);
      expect(trips.activeTripIdNotifier.value, isNull);
      await close(tester);
    });

    testWidgets('a failure half way says so and still shows the caves that '
        'are left', (tester) async {
      final alpha = await seedCave(tester, 'Alpha');
      final beta = await seedCave(tester, 'Beta');
      final trips = container.read(caveTripServiceProvider);
      await real(tester, () => trips.startTrip(alpha, 'Invented trip'));
      // The list hands the caves over in the order it read them.
      caves.failFor = beta;
      await open(tester);

      await select(tester, ['Alpha', 'Beta']);
      await pressDelete(tester);
      await tapAndWait(tester, dialogButton('delete'));
      await tapAndWait(tester, dialogButton('delete'));

      expect(find.text(t('bulk_delete_failed')), findsOneWidget);
      expect(await titles(tester), ['Beta']);
      expect(find.text('Alpha'), findsNothing);
      expect(find.text('Beta'), findsOneWidget);
      expect(trips.activeTripIdNotifier.value, isNull);
      await close(tester);
    });

    testWidgets('counts the caves in Romanian', (tester) async {
      await tester.runAsync(() => LocServ.inst.setLocale('ro'));
      await real(tester, () async {
        for (var i = 1; i <= 20; i++) {
          await caves.addCave('Peștera inventată $i');
        }
      });
      await open(tester);

      await select(tester, ['Peștera inventată 20', 'Peștera inventată 19']);
      await pressDelete(tester);
      expect(find.textContaining('2 peșteri și toate'), findsOneWidget);
      await tapAndWait(tester, dialogButton('cancel'));

      await tapAndWait(tester, find.byIcon(Icons.checklist));
      await tapAndWait(tester, find.byIcon(Icons.select_all));
      await pressDelete(tester);
      expect(find.textContaining('20 de peșteri și toate'), findsOneWidget);
      await tapAndWait(tester, dialogButton('cancel'));
      expect(await titles(tester), hasLength(20));
      await close(tester);
    });
  });

  group('QR codes for the caves in the list', () {
    Finder qrButton() => find.byTooltip(t('generate_qr_for_caves'));

    testWidgets('with no cave says there is nothing to generate', (
      tester,
    ) async {
      await open(tester);
      await tapAndWait(tester, qrButton());
      expect(find.text(t('no_caves_for_qr')), findsOneWidget);
      expect(find.byType(GeneratedQRCodeViewer), findsNothing);
      await close(tester);
    });

    testWidgets('entrances only leaves the other places out, and cancel opens '
        'nothing', (tester) async {
      await seedCave(tester, 'Alpha', others: 2);
      await seedCave(tester, 'Beta', others: 1);
      await open(tester);

      await tapAndWait(tester, qrButton());
      await tapAndWait(tester, dialogButton('cancel'));
      expect(find.byType(GeneratedQRCodeViewer), findsNothing);

      await select(tester, ['Beta']);
      await tester.tap(qrButton());
      await settleWithRealTime(tester);
      await tester.tap(dialogButton('generate_qr_entrances_only'));
      await settleWithRealTime(tester);

      final viewer = tester.widget<GeneratedQRCodeViewer>(
        find.byType(GeneratedQRCodeViewer),
      );
      expect(viewer.cavePlaces!.map((p) => p.title), ['Beta mouth']);
      await close(tester);
    });
  });
}

/// A [CaveRepository] that cannot delete one cave, as a locked database
/// would.
class _FailingCaves extends CaveRepository {
  _FailingCaves(super.db, super.user, super.logger);

  Uuid? failFor;

  @override
  Future<void> deleteCave(Uuid id) async {
    if (id == failFor) throw Exception('database is locked');
    return super.deleteCave(id);
  }
}
