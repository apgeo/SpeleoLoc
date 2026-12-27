import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/location_protection_repository.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';

import '../../support/protection_marks.dart';

/// Records what reaches the database.
class _Recorder extends QueryInterceptor {
  final List<(String, List<Object?>)> selects = [];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add((statement, args));
    return super.runSelect(executor, statement, args);
  }
}

/// That the marks stay cheap with a club's whole register on the phone. It
/// is the shape of the work that is checked, as a time would depend on the
/// machine. Every cave is invented.
void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late _Recorder recorder;
  late AppDatabase db;
  late ProtectedCavesService service;

  setUp(() {
    recorder = _Recorder();
    db = AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(recorder),
    );
    service = ProtectedCavesService(db);
  });
  tearDown(() => db.close());

  /// How SQLite would run each query [ask] makes.
  Future<List<String>> planOf(Future<void> Function() ask) async {
    await db.customSelect('SELECT 1').get();
    recorder.selects.clear();
    await ask();
    final asked = [
      for (final (sql, args) in recorder.selects)
        if (sql.contains('location_protection')) (sql, args),
    ];
    expect(asked, isNotEmpty);
    return [
      for (final (sql, args) in asked)
        for (final step
            in await db
                .customSelect(
                  'EXPLAIN QUERY PLAN $sql',
                  variables: [for (final a in args) Variable(a)],
                )
                .get())
          step.read<String>('detail'),
    ];
  }

  test('a mark is looked up by its record, never by going through all '
      'marks', () async {
    for (final selection in [
      const LeavingEverything(),
      LeavingCaves({Uuid.v7()}),
      LeavingPlaces({Uuid.v7()}),
    ]) {
      final plan = await planOf(() => service.protectedCavesIn(selection));
      final marks = plan.where((s) => s.contains('location_protection'));
      expect(marks, isNotEmpty, reason: '$plan');
      expect(
        marks,
        everyElement(allOf(startsWith('SEARCH'), contains('(entity_uuid=?'))),
        reason: '$selection',
      );
    }
  });

  test(
    'asked about one cave, only that cave and its places are read',
    () async {
      final plan = await planOf(
        () => service.protectedCavesIn(LeavingCaves({Uuid.v7()})),
      );
      expect(plan, isNot(contains(startsWith('SCAN caves'))));
      expect(plan, isNot(contains(startsWith('SCAN cave_places'))));
    },
  );

  test(
    'a selection too large for one statement is asked about whole',
    () async {
      final caves = [for (var i = 0; i < 1000; i++) Uuid.v7()];
      final places = [for (var i = 0; i < 1000; i++) Uuid.v7()];
      await db.batch((batch) {
        batch.insertAll(db.caves, [
          for (final (i, cave) in caves.indexed)
            CavesCompanion.insert(uuid: cave, title: 'Invented cave $i'),
        ]);
        batch.insertAll(db.cavePlaces, [
          for (final (i, place) in places.indexed)
            CavePlacesCompanion.insert(
              uuid: place,
              title: 'Hall',
              caveUuid: caves[i],
            ),
        ]);
      });
      await markProtection(db, caves.last);
      await markProtection(db, places.first);
      recorder.selects.clear();
      for (final selection in [
        LeavingCaves(caves.toSet()),
        LeavingPlaces(places.toSet()),
      ]) {
        final found = await service.protectedCavesIn(selection);
        expect(found.map((c) => c.title), [
          'Invented cave 0',
          'Invented cave 999',
        ]);
      }
      for (final (_, args) in recorder.selects) {
        expect(args.length, lessThanOrEqualTo(999));
      }
    },
  );

  test('taking in another phone\'s marks reads none of them back', () async {
    final received = [
      for (var i = 0; i < 200; i++)
        LocationProtectionData(
          entityUuid: Uuid.v7(),
          serverKey: inventedInstallation,
          isProtected: i.isEven,
          serverUpdatedAt: 5,
        ),
    ];
    final other = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(other.close);
    await other.batch((batch) {
      batch
        ..insertAll(other.caves, [
          for (final (i, mark) in received.indexed)
            CavesCompanion.insert(uuid: mark.entityUuid, title: 'Cave $i'),
        ])
        ..insertAll(other.locationProtection, received);
    });
    final rows = await LocationProtectionRepository(other).dump();
    expect(rows, hasLength(200));

    await db.customSelect('SELECT 1').get();
    recorder.selects.clear();
    await LocationProtectionRepository(db).mergeReceived(rows);
    expect(recorder.selects, isEmpty);
    expect(await db.select(db.locationProtection).get(), hasLength(200));
  });
}
