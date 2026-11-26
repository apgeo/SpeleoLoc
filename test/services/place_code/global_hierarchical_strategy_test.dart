import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/place_code/place_code_strategy.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/place_code/strategies/global_hierarchical_strategy.dart';

import '../../support/cave_repository_fixture.dart';

void main() {
  late AppDatabase db;
  late CaveRepository caves;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    caves = await buildCaveRepository(db);
  });

  tearDown(() async => db.close());

  Future<Uuid> addArea({String? identifier}) async {
    final id = Uuid.v7();
    await db
        .into(db.surfaceAreas)
        .insert(
          SurfaceAreasCompanion.insert(
            uuid: id,
            title: 'A-$id',
            generalAreaIdentifier: Value(identifier),
          ),
        );
    return id;
  }

  Future<Uuid> addCave({Uuid? surfaceAreaUuid, String? localIndex}) async {
    final id = Uuid.v7();
    await db
        .into(db.caves)
        .insert(
          CavesCompanion.insert(
            uuid: id,
            title: 'C-$id',
            surfaceAreaUuid: Value(surfaceAreaUuid),
            caveLocalIndex: Value(localIndex),
          ),
        );
    return id;
  }

  Future<Uuid> addPlace(Uuid caveUuid, {String? pci}) async {
    final id = Uuid.v7();
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: id,
            title: 'P-$id',
            caveUuid: caveUuid,
            placeCodeIdentifier: Value(pci),
          ),
        );
    return id;
  }

  Map<String, dynamic> goodConfig() => {
    GlobalHierarchicalStrategy.kCountryCode: '881',
    GlobalHierarchicalStrategy.kCountryCodeWidth: 3,
    GlobalHierarchicalStrategy.kOrganizationCode: '028',
    GlobalHierarchicalStrategy.kOrganizationCodeWidth: 3,
    GlobalHierarchicalStrategy.kAreaIdentifierWidth: 3,
    GlobalHierarchicalStrategy.kCaveLocalIndexWidth: 3,
    GlobalHierarchicalStrategy.kCavePlaceLocalIndexWidth: 4,
    GlobalHierarchicalStrategy.kAllowNonDigit: false,
    GlobalHierarchicalStrategy.kMainEntranceSuffix: '0001',
    GlobalHierarchicalStrategy.kSegmentSeparator: '',
  };

  group('area placeholder width', () {
    test('honours the key earlier builds\' settings page stored', () {
      final strat = GlobalHierarchicalStrategy(db, {
        ...goodConfig()
          ..remove(GlobalHierarchicalStrategy.kAreaIdentifierWidth),
        'general_area_identifier_width': 5,
      }, caves);
      expect(strat.areaSegmentForArea(null), '00000');
    });

    test('prefers the current key over the earlier one', () {
      final strat = GlobalHierarchicalStrategy(db, {
        ...goodConfig(),
        GlobalHierarchicalStrategy.kAreaIdentifierWidth: 4,
        'general_area_identifier_width': 5,
      }, caves);
      expect(strat.areaSegmentForArea(null), '0000');
    });
  });

  test('aborts when country/organization code is missing', () async {
    final cave = await addCave();
    final p = await addPlace(cave);
    final strat = GlobalHierarchicalStrategy(db, const {}, caves);
    final r = await strat.generate(
      caveUuid: cave,
      cavePlaceUuid: p,
      isMainEntrance: false,
    );
    expect(r, isA<PlaceCodeGenerationAborted>());
    expect(
      (r as PlaceCodeGenerationAborted).reason,
      PlaceCodeAbortReason.missingDatasetConfig,
    );
  });

  test(
    'uses zeros area segment (Fallback) when cave has no surface area',
    () async {
      final cave = await addCave();
      final p = await addPlace(cave);
      final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
      final r = await strat.generate(
        caveUuid: cave,
        cavePlaceUuid: p,
        isMainEntrance: false,
      );
      expect(r, isA<PlaceCodeGenerationFallback>());
      final fb = r as PlaceCodeGenerationFallback;
      expect(fb.fallback, FallbackReason.noSurfaceArea);
      // PCI contains '000' as the area segment (default areaIdentifierWidth=3).
      expect(fb.pci, startsWith('881028000'));
    },
  );

  test(
    'uses nines area segment (Fallback) when surface area has no general_area_identifier',
    () async {
      final area = await addArea();
      final cave = await addCave(surfaceAreaUuid: area);
      final p = await addPlace(cave);
      final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
      final r = await strat.generate(
        caveUuid: cave,
        cavePlaceUuid: p,
        isMainEntrance: false,
      );
      expect(r, isA<PlaceCodeGenerationFallback>());
      final fb = r as PlaceCodeGenerationFallback;
      expect(fb.fallback, FallbackReason.noIdentifier);
      // PCI contains '999' as the area segment (default areaIdentifierWidth=3).
      expect(fb.pci, startsWith('881028999'));
    },
  );

  test('ignores a separator the scanner would cut a code at', () async {
    final area = await addArea(identifier: '2048');
    final cave = await addCave(surfaceAreaUuid: area);
    final p = await addPlace(cave);
    // A device can receive this value from sync without ever seeing the
    // settings field that rejects it.
    final strat = GlobalHierarchicalStrategy(db, {
      ...goodConfig(),
      GlobalHierarchicalStrategy.kSegmentSeparator: '/',
    }, caves);
    final r = await strat.generate(
      caveUuid: cave,
      cavePlaceUuid: p,
      isMainEntrance: false,
    );
    final pci = switch (r) {
      PlaceCodeGenerationOk(:final pci) => pci,
      PlaceCodeGenerationFallback(:final pci) => pci,
      _ => fail('expected a code, got $r'),
    };
    expect(pci, isNot(contains('/')));
  });

  test(
    'first place gets baseline + main_entrance_suffix when is_main_entrance',
    () async {
      final area = await addArea(identifier: '2048');
      final cave = await addCave(surfaceAreaUuid: area);
      final p = await addPlace(cave);
      final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
      final r = await strat.generate(
        caveUuid: cave,
        cavePlaceUuid: p,
        isMainEntrance: true,
      );
      expect((r as PlaceCodeGenerationOk).pci, '88102820480010001');
      // Cave local index was persisted.
      final caveRow = await (db.select(
        db.caves,
      )..where((c) => c.uuid.equalsValue(cave))).getSingle();
      expect(caveRow.caveLocalIndex, '001');
    },
  );

  test('non-main places skip the reserved main_entrance_suffix', () async {
    final area = await addArea(identifier: '2048');
    final cave = await addCave(surfaceAreaUuid: area, localIndex: '001');
    final p = await addPlace(cave);
    final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
    final r = await strat.generate(
      caveUuid: cave,
      cavePlaceUuid: p,
      isMainEntrance: false,
    );
    // 0001 is reserved → first available is 0002.
    expect((r as PlaceCodeGenerationOk).pci, '88102820480010002');
  });

  test('allocates next cave_local_index per area scope', () async {
    final area = await addArea(identifier: '2048');
    final cave1 = await addCave(surfaceAreaUuid: area, localIndex: '001');
    final cave2 = await addCave(surfaceAreaUuid: area);
    final p = await addPlace(cave2);
    final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
    final r = await strat.generate(
      caveUuid: cave2,
      cavePlaceUuid: p,
      isMainEntrance: false,
    );
    expect((r as PlaceCodeGenerationOk).pci.substring(10, 13), '002');
    final cave2Row = await (db.select(
      db.caves,
    )..where((c) => c.uuid.equalsValue(cave2))).getSingle();
    expect(cave2Row.caveLocalIndex, '002');
    // cave1's index unchanged.
    final cave1Row = await (db.select(
      db.caves,
    )..where((c) => c.uuid.equalsValue(cave1))).getSingle();
    expect(cave1Row.caveLocalIndex, '001');
  });

  test(
    'cave_local_index space is per-area, not global (finding 4.1)',
    () async {
      final areaA = await addArea(identifier: '2048');
      final areaB = await addArea(identifier: '4096');
      // Area A already holds a cave at index 001.
      await addCave(surfaceAreaUuid: areaA, localIndex: '001');
      // A brand-new cave in area B must also get 001 — the index space is
      // scoped to <country><org><area>, not the whole dataset. Pre-fix it
      // pooled every cave globally and would have handed out 002.
      final caveB = await addCave(surfaceAreaUuid: areaB);
      final p = await addPlace(caveB);
      final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
      final r = await strat.generate(
        caveUuid: caveB,
        cavePlaceUuid: p,
        isMainEntrance: false,
      );
      final caveBRow = await (db.select(
        db.caves,
      )..where((c) => c.uuid.equalsValue(caveB))).getSingle();
      expect(caveBRow.caveLocalIndex, '001', reason: 'index space is per-area');
      // country(881) + org(028) + area(4096) + caveLocal(001) ...
      expect((r as PlaceCodeGenerationOk).pci, startsWith('8810284096001'));
    },
  );

  test('an allocated cave index is stamped and logged so it syncs', () async {
    final area = await addArea(identifier: '2048');
    final cave = await addCave(surfaceAreaUuid: area);
    final p = await addPlace(cave);
    final before = await (db.select(
      db.caves,
    )..where((c) => c.uuid.equalsValue(cave))).getSingle();

    await GlobalHierarchicalStrategy(
      db,
      goodConfig(),
      caves,
    ).generate(caveUuid: cave, cavePlaceUuid: p, isMainEntrance: false);

    final after = await (db.select(
      db.caves,
    )..where((c) => c.uuid.equalsValue(cave))).getSingle();
    expect(after.caveLocalIndex, '001');
    expect(after.updatedAt, isNotNull);
    expect(after.updatedAt, greaterThan(before.updatedAt ?? 0));
    final log = await (db.select(
      db.changeLog,
    )..where((l) => l.entityUuid.equalsValue(cave))).get();
    expect(log.map((l) => (l.entityTable, l.changeType)), [
      ('caves', ChangeType.update),
    ]);
    final fields = await (db.select(
      db.changeLogField,
    )..where((f) => f.changeUuid.equalsValue(log.single.uuid))).get();
    expect(fields.map((f) => f.fieldName), ['cave_local_index']);

    // A later generation reuses the index and writes nothing more.
    final p2 = await addPlace(cave);
    await GlobalHierarchicalStrategy(
      db,
      goodConfig(),
      caves,
    ).generate(caveUuid: cave, cavePlaceUuid: p2, isMainEntrance: false);
    expect(
      await (db.select(
        db.changeLog,
      )..where((l) => l.entityUuid.equalsValue(cave))).get(),
      hasLength(1),
    );
  });

  test('caves in the zeros fallback bucket share one index space', () async {
    // Two caves with no surface area both land in the '000' area bucket, so
    // they must NOT collide on cave_local_index.
    await addCave(localIndex: '001'); // no surface area -> area '000'
    final cave2 = await addCave();
    final p = await addPlace(cave2);
    final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
    await strat.generate(
      caveUuid: cave2,
      cavePlaceUuid: p,
      isMainEntrance: false,
    );
    final cave2Row = await (db.select(
      db.caves,
    )..where((c) => c.uuid.equalsValue(cave2))).getSingle();
    expect(cave2Row.caveLocalIndex, '002', reason: 'same fallback area bucket');
  });

  test('validate rejects non-digit when allow_non_digit=false', () async {
    final area = await addArea(identifier: '2048');
    final cave = await addCave(surfaceAreaUuid: area, localIndex: '001');
    final p = await addPlace(cave);
    final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
    expect(
      await strat.validate(
        '8810282048001000A',
        cavePlaceUuid: p,
        caveUuid: cave,
      ),
      anyOf(
        'place_code_error_must_be_digits',
        'place_code_warning_baseline_mismatch',
      ),
    );
  });

  test('validate accepts a code matching layout+baseline+unique', () async {
    final area = await addArea(identifier: '2048');
    final cave = await addCave(surfaceAreaUuid: area, localIndex: '001');
    final p = await addPlace(cave);
    final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
    expect(
      await strat.validate(
        '88102820480010005',
        cavePlaceUuid: p,
        caveUuid: cave,
      ),
      isNull,
    );
  });

  test('validate rejects globally duplicate PCIs', () async {
    final area = await addArea(identifier: '2048');
    final cave = await addCave(surfaceAreaUuid: area, localIndex: '001');
    await addPlace(cave, pci: '88102820480010005');
    final p2 = await addPlace(cave);
    final strat = GlobalHierarchicalStrategy(db, goodConfig(), caves);
    expect(
      await strat.validate(
        '88102820480010005',
        cavePlaceUuid: p2,
        caveUuid: cave,
      ),
      'place_code_error_not_unique',
    );
  });
}
