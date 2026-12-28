import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_place_page.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/change_log_rows.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';
import '../../support/toast_host.dart';

/// Editing a stored cave place: what Save writes and logs, what stops it, a
/// failed write, typed coordinates, and leaving with unsaved input. All names
/// and positions are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FailingPlaces places;
  late Uuid caveUuid;
  Object? popResult;
  var popped = false;

  setUp(() {
    popResult = null;
    popped = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => places = _FailingPlaces(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    container.read(cavePlaceRepositoryProvider);
  });

  tearDown(() async {
    await LocServ.inst.setLocale('en');
    container.dispose();
    await db.close();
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

  /// A cave holding one main entrance with a position, all of whose fields
  /// are filled.
  Future<Uuid> seed(WidgetTester tester) => real(tester, () async {
    caveUuid = await container
        .read(caveRepositoryProvider)
        .addCave('Invented cave');
    final uuid = Uuid.v7();
    await places.addCavePlaceFromCompanion(
      CavePlacesCompanion.insert(
        uuid: uuid,
        title: 'Old mouth',
        caveUuid: caveUuid,
        description: const Value('Old notes'),
        depthInCave: const Value(-4),
        latitude: const Value(45.5),
        longitude: const Value(22.5),
        altitude: const Value(610),
        isEntrance: const Value(1),
        isMainEntrance: const Value(1),
      ),
    );
    return uuid;
  });

  Future<CavePlace> stored(WidgetTester tester, Uuid uuid) =>
      real(tester, () async => (await places.findById(uuid))!);

  Future<List<LoggedChange>> updates(WidgetTester tester) async => (await real(
    tester,
    () => loggedChanges(db, 'cave_places'),
  )).where((c) => c.type == ChangeType.update).toList();

  Future<void> open(WidgetTester tester, Uuid? placeUuid) async {
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              popResult = await Navigator.push<Object?>(
                context,
                MaterialPageRoute(
                  builder: (_) => CavePlacePage(
                    caveUuid: caveUuid,
                    cavePlaceUuid: placeUuid,
                  ),
                ),
              );
              popped = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tapAndWait(tester, find.text('open'));
  }

  Future<void> close(WidgetTester tester) async {
    await drainToasts(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  Finder titleField() => field(t('title'));

  Future<void> type(WidgetTester tester, Finder finder, String text) async {
    await tester.ensureVisible(finder);
    await tester.enterText(finder, text);
    await tester.pump();
  }

  Future<void> save(WidgetTester tester) =>
      tapAndWait(tester, find.byIcon(Icons.save));

  testWidgets('shows what is stored, and Save writes the changes and logs '
      'the old values', (tester) async {
    final uuid = await seed(tester);
    await open(tester, uuid);

    for (final text in ['Old mouth', 'Old notes', '45.5', '22.5', '610.0']) {
      expect(find.widgetWithText(TextFormField, text), findsOneWidget);
    }

    await type(tester, titleField(), 'New mouth');
    await type(tester, field(t('description')), '');
    await type(tester, field(t('latitude')), '45,75');
    await save(tester);

    expect(popped, isTrue);
    expect(popResult, isTrue);
    final after = await stored(tester, uuid);
    expect(after.title, 'New mouth');
    expect(after.description, isNull);
    expect(after.latitude, 45.75);
    expect(after.longitude, 22.5);
    expect(after.altitude, 610);
    expect(after.depthInCave, -4);
    expect(after.isMainEntrance, 1);
    final change = (await updates(tester)).single;
    expect(change.entity, uuid);
    expect(change.oldValues['title'], 'Old mouth');
    expect(change.oldValues['description'], 'Old notes');
    expect(change.oldValues['latitude'], '45.5');
    expect(change.oldValues.keys, isNot(contains('longitude')));
    await close(tester);
  });

  testWidgets('a latitude that is no latitude is refused and the stored '
      'position is kept', (tester) async {
    final uuid = await seed(tester);
    await open(tester, uuid);
    await type(tester, field(t('latitude')), '145.0');
    await save(tester);

    expect(find.text(t('latitude_invalid')), findsOneWidget);
    expect(popped, isFalse);
    expect(field(t('latitude')), findsOneWidget);
    expect((await stored(tester, uuid)).latitude, 45.5);
    expect(await updates(tester), isEmpty);
    await close(tester);
  });

  testWidgets('a title of spaces only is refused', (tester) async {
    final uuid = await seed(tester);
    await open(tester, uuid);
    await type(tester, titleField(), '   ');
    await save(tester);

    expect(find.text(t('title_required')), findsOneWidget);
    expect(popped, isFalse);
    expect((await stored(tester, uuid)).title, 'Old mouth');
    await close(tester);
  });

  testWidgets('a title another place has is refused and the typed text '
      'stays', (tester) async {
    final uuid = await seed(tester);
    await real(tester, () => places.addCavePlace(caveUuid, 'Invented sump'));
    await open(tester, uuid);
    await type(tester, titleField(), 'Invented sump');
    await save(tester);

    expect(find.text(t('title_already_exists')), findsOneWidget);
    expect(popped, isFalse);
    expect(find.widgetWithText(TextFormField, 'Invented sump'), findsOne);
    expect((await stored(tester, uuid)).title, 'Old mouth');
    await close(tester);
  });

  testWidgets('a write that fails says so, keeps the page and the input, and '
      'Save works again', (tester) async {
    final uuid = await seed(tester);
    await open(tester, uuid);
    places.failWrites = true;
    await type(tester, titleField(), 'New mouth');
    await save(tester);

    expect(tester.takeException(), isNull);
    expect(find.text(t('cave_place_save_failed')), findsOneWidget);
    expect(popped, isFalse);
    expect(find.widgetWithText(TextFormField, 'New mouth'), findsOneWidget);
    expect((await stored(tester, uuid)).title, 'Old mouth');

    places.failWrites = false;
    await save(tester);
    expect(popped, isTrue);
    expect((await stored(tester, uuid)).title, 'New mouth');
    await close(tester);
  });

  testWidgets('a new place that cannot be written says so and can be saved '
      'again, once', (tester) async {
    await seed(tester);
    await open(tester, null);
    places.failWrites = true;
    await type(tester, titleField(), 'Invented bend');
    await save(tester);

    expect(tester.takeException(), isNull);
    expect(find.text(t('cave_place_save_failed')), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Invented bend'), findsOne);

    places.failWrites = false;
    await save(tester);
    final all = await real(tester, () => places.getCavePlaces(caveUuid));
    expect(
      all.map((p) => p.title),
      unorderedEquals(['Old mouth', 'Invented bend']),
    );
    await close(tester);
  });

  group('leaving', () {
    testWidgets('with nothing changed does not ask', (tester) async {
      final uuid = await seed(tester);
      await open(tester, uuid);
      await type(tester, titleField(), 'Other');
      await type(tester, titleField(), 'Old mouth');
      await tapAndWait(tester, find.byType(BackButton));

      expect(find.text(t('discard_changes')), findsNothing);
      expect(popped, isTrue);
      expect(popResult, isNull);
      await close(tester);
    });

    testWidgets('with unsaved input asks first: staying keeps it, discarding '
        'writes nothing', (tester) async {
      final uuid = await seed(tester);
      await open(tester, uuid);
      await type(tester, field(t('description')), 'Half a thought');
      await tapAndWait(tester, find.byType(BackButton));

      expect(find.text(t('discard_changes')), findsOneWidget);
      await tapAndWait(tester, find.text(t('cancel_no_dont_discard')));
      expect(popped, isFalse);
      expect(find.widgetWithText(TextFormField, 'Half a thought'), findsOne);

      await tapAndWait(tester, find.byType(BackButton));
      await tapAndWait(tester, find.text(t('yes_discard_changes')));
      expect(popped, isTrue);
      expect((await stored(tester, uuid)).description, 'Old notes');
      await close(tester);
    });
  });

  group('typed coordinates', () {
    Future<void> enter(WidgetTester tester, String text) async {
      final button = find.byTooltip(t('coord_enter_title'));
      await tester.ensureVisible(button);
      await tapAndWait(tester, button);
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        text,
      );
      await tapAndWait(tester, find.text(t('ok')));
    }

    testWidgets('degrees, minutes and seconds end up as the stored position', (
      tester,
    ) async {
      final uuid = await seed(tester);
      await open(tester, uuid);
      await enter(tester, '45°21\'33.0"N 22°42\'53.0"E');
      expect(find.byType(AlertDialog), findsNothing);
      await save(tester);

      final after = await stored(tester, uuid);
      expect(after.latitude, closeTo(45 + 21 / 60 + 33 / 3600, 1e-6));
      expect(after.longitude, closeTo(22 + 42 / 60 + 53 / 3600, 1e-6));
      expect(after.altitude, 610, reason: 'typing a position keeps the height');
      await close(tester);
    });

    testWidgets('a text that is no position keeps the dialog, and cancelling '
        'it keeps the fields', (tester) async {
      final uuid = await seed(tester);
      await open(tester, uuid);
      await enter(tester, 'by the big rock');

      expect(find.text(t('coord_enter_invalid')), findsOneWidget);
      await tapAndWait(tester, find.text(t('cancel')));
      expect(find.widgetWithText(TextFormField, '45.5'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, '22.5'), findsOneWidget);
      await tapAndWait(tester, find.byType(BackButton));
      expect(find.text(t('discard_changes')), findsNothing);
      await close(tester);
    });
  });
}

/// A [CavePlaceRepository] whose writes can be made to fail, as a locked
/// database would.
class _FailingPlaces extends CavePlaceRepository {
  _FailingPlaces(super.db, super.user, super.logger);

  bool failWrites = false;

  void _check() {
    if (failWrites) throw Exception('database is locked');
  }

  @override
  Future<Uuid> addCavePlaceFromCompanion(CavePlacesCompanion companion) async {
    _check();
    return super.addCavePlaceFromCompanion(companion);
  }

  @override
  Future<void> updateCavePlace(Uuid id, CavePlacesCompanion patch) async {
    _check();
    return super.updateCavePlace(id, patch);
  }
}
