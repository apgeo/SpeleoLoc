import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_runner.dart';
import 'package:speleoloc/services/place_code/batch/place_code_overwrite_policy.dart';
import 'package:speleoloc/services/place_code/qcri_hasher.dart';
import 'package:speleoloc/services/place_code/qcri_rules.dart';

import 'support/place_code_batch_fixture.dart';

/// Counts what reaches the database: statements and rows read per table,
/// and top-level transactions.
class _CountingInterceptor extends QueryInterceptor {
  bool counting = false;
  final Map<String, int> selects = {};
  final Map<String, int> rowsRead = {};
  int statements = 0;
  int transactions = 0;

  static final _table = RegExp(r'FROM\s+"?(\w+)"?', caseSensitive: false);

  int get totalSelects => selects.values.fold(0, (a, b) => a + b);
  int get totalRowsRead => rowsRead.values.fold(0, (a, b) => a + b);

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    // Nested transactions are savepoints inside the outer one.
    if (counting && parent is! TransactionExecutor) transactions++;
    return super.beginTransaction(parent);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    if (counting) {
      statements++;
      final table = _table.firstMatch(statement)?.group(1) ?? '?';
      selects[table] = (selects[table] ?? 0) + 1;
      rowsRead[table] = (rowsRead[table] ?? 0) + rows.length;
    }
    return rows;
  }

  void _count() {
    if (counting) statements++;
  }

  @override
  Future<int> runInsert(QueryExecutor e, String s, List<Object?> a) {
    _count();
    return super.runInsert(e, s, a);
  }

  @override
  Future<int> runUpdate(QueryExecutor e, String s, List<Object?> a) {
    _count();
    return super.runUpdate(e, s, a);
  }

  @override
  Future<void> runBatched(QueryExecutor e, BatchedStatements s) {
    _count();
    return super.runBatched(e, s);
  }
}

OverwritePromptCallback _noPrompts =
    ({
      required cavePlaceUuid,
      required field,
      required existing,
      required computed,
    }) async => throw StateError('no place here has a code to overwrite');

const int _placeCount = 1000;
const int _caveCount = 20;
const int _areaCount = 4;

/// [_placeCount] uncoded places over [_caveCount] caves in [_areaCount]
/// areas; every other cave still lacks its index.
Future<void> _seedInvented(BatchWorld world) async {
  final db = world.db;
  await db.batch((b) {
    for (var a = 1; a <= _areaCount; a++) {
      b.insert(
        db.surfaceAreas,
        SurfaceAreasCompanion.insert(
          uuid: fixtureUuid(1, a),
          title: 'Area $a',
          generalAreaIdentifier: Value('${a}0$a'),
        ),
      );
    }
    for (var c = 1; c <= _caveCount; c++) {
      b.insert(
        db.caves,
        CavesCompanion.insert(
          uuid: fixtureUuid(2, c),
          title: 'Cave $c',
          surfaceAreaUuid: Value(fixtureUuid(1, 1 + c % _areaCount)),
          caveLocalIndex: Value(c.isEven ? c.toString().padLeft(3, '0') : null),
        ),
      );
    }
    for (var p = 1; p <= _placeCount; p++) {
      b.insert(
        db.cavePlaces,
        CavePlacesCompanion.insert(
          uuid: fixtureUuid(3, p),
          title: 'Place $p',
          caveUuid: fixtureUuid(2, 1 + p % _caveCount),
          isMainEntrance: Value(p <= _caveCount ? 1 : 0),
          isEntrance: Value(p <= _caveCount ? 1 : 0),
        ),
      );
    }
  });
}

void main() {
  late _CountingInterceptor counter;
  late BatchWorld world;

  setUp(() async {
    counter = _CountingInterceptor();
    world = await BatchWorld.open(interceptor: counter);
    await _seedInvented(world);
    await world.writeConfig(
      ConfigKey.placeCodeStrategyConfig,
      jsonEncode({
        'global_hierarchical': {
          'country_code': '881',
          'organization_code': '028',
        },
      }),
    );
  });

  tearDown(() => world.close());

  for (final strategy in [
    'global_hierarchical',
    'per_area_sequential',
    'per_cave_sequential',
  ]) {
    test('$strategy: a batch over $_placeCount places reads a bounded '
        'number of rows', () async {
      await world.writeConfig(ConfigKey.placeCodeStrategy, strategy);
      await world.writeConfig(ConfigKey.qcriMode, 'hash');
      const chunk = PlaceCodeBatchRunner.defaultWriteChunkSize;
      final progress = <int>[];

      counter.counting = true;
      final summary =
          await PlaceCodeBatchRunner(world.db, world.service, world.places).run(
            scope: const GlobalScope(),
            onPrompt: _noPrompts,
            onProgress: (current, total) {
              expect(total, _placeCount);
              progress.add(current);
            },
          );
      counter.counting = false;

      expect(summary.updated, _placeCount);
      expect(progress, List.generate(_placeCount, (i) => i + 1));

      // Settings are read once per batch, not once or more per place. The
      // one read beyond the batch's own confirms, after the first chunk
      // commits, the automatic user that chunk created.
      expect(counter.selects['configurations'], lessThanOrEqualTo(5));
      // The place table is read whole twice (the scope and the snapshot);
      // beyond that each write reads back the one row it changes. Reading
      // it per place, as generation did, is about N²/2 rows here.
      expect(
        counter.rowsRead['cave_places'],
        lessThanOrEqualTo(3 * _placeCount),
      );
      expect(counter.rowsRead['caves'], lessThanOrEqualTo(2 * _caveCount));
      expect(counter.totalRowsRead, lessThanOrEqualTo(3 * _placeCount + 100));
      expect(
        counter.totalSelects,
        lessThanOrEqualTo(_placeCount + 2 * _caveCount + 10),
      );
      // A handful of statements per write, none per place for generation.
      expect(counter.statements, lessThanOrEqualTo(5 * _placeCount));
      // One read transaction, then the writes (places plus new cave
      // indices) in chunks.
      const writes = _placeCount + _caveCount ~/ 2;
      expect(
        counter.transactions,
        lessThanOrEqualTo(1 + (writes + chunk - 1) ~/ chunk),
      );

      final codes = await world.db
          .customSelect(
            'SELECT COUNT(DISTINCT place_code_identifier) AS n, '
            'COUNT(DISTINCT qr_code_resource_identifier) AS q FROM cave_places',
          )
          .getSingle();
      final distinctPcis = codes.read<int>('n');
      if (strategy == 'global_hierarchical') {
        expect(distinctPcis, _placeCount);
      } else {
        expect(distinctPcis, greaterThan(1));
      }
      // A QCRI is lengthened by one each time its hash is taken, so a PCI
      // gets one distinct QCRI per available length; one repeated more
      // often (per cave, every cave counts from 1) ends on duplicates of
      // the longest, as single-place generation does.
      const lengths = QcriHasher.maxLength - QcriRules.defaultLength + 1;
      expect(codes.read<int>('q'), min(_placeCount, distinctPcis * lengths));
    });
  }

  test('no transaction is open while the user is asked, and what was '
      'decided before is already written', () async {
    await world.writeConfig(ConfigKey.placeCodeStrategy, 'per_cave_sequential');
    // A code on the last place makes the batch ask about it after the
    // others were decided.
    await world.db.customStatement(
      'UPDATE cave_places SET place_code_identifier = ? WHERE uuid = ?',
      ['OLD', fixtureUuid(3, _placeCount).bytes],
    );
    var codedWhenAsked = -1;
    await PlaceCodeBatchRunner(world.db, world.service, world.places).run(
      scope: const GlobalScope(),
      onPrompt:
          ({
            required cavePlaceUuid,
            required field,
            required existing,
            required computed,
          }) async {
            // Outside the batch's zone: this would wait for an open
            // transaction to end, and so never return.
            codedWhenAsked = await world.db
                .customSelect(
                  'SELECT COUNT(*) AS n FROM cave_places '
                  "WHERE place_code_identifier IS NOT NULL "
                  "AND place_code_identifier != 'OLD'",
                )
                .getSingle()
                .then((r) => r.read<int>('n'))
                .timeout(const Duration(seconds: 5));
            return OverwriteDecision.keep;
          },
    );
    expect(codedWhenAsked, _placeCount - 1);
  });
}
