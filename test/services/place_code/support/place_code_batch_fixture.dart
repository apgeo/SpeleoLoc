import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_runner.dart';
import 'package:speleoloc/services/place_code/batch/place_code_overwrite_policy.dart';
import 'package:speleoloc/services/place_code/place_code_service.dart';
import 'package:speleoloc/services/place_code/qcri_hasher.dart';
import 'package:speleoloc/services/user_repository.dart';

/// One in-memory database wired the way the app wires the batch.
class BatchWorld {
  final AppDatabase db;
  final PlaceCodeService service;
  final CavePlaceRepository places;

  BatchWorld._(this.db, this.service, this.places);

  static Future<BatchWorld> open({QueryInterceptor? interceptor}) async {
    QueryExecutor executor = NativeDatabase.memory();
    if (interceptor != null) executor = executor.interceptWith(interceptor);
    final db = AppDatabase.forTesting(executor);
    late ChangeLogger logger;
    final currentUser = CurrentUserService(
      db,
      UserRepository(db, () => logger),
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    logger = ChangeLogger(db, currentUser);
    final service = PlaceCodeService(
      db,
      caveIndexWriter: CaveRepository(db, currentUser, logger),
    );
    return BatchWorld._(
      db,
      service,
      CavePlaceRepository(db, currentUser, logger),
    );
  }

  Future<void> writeConfig(String key, String value) async {
    await db.customStatement(
      'INSERT INTO configurations (title, value, created_at, updated_at) '
      'VALUES (?, ?, 0, 0) '
      'ON CONFLICT(title) DO UPDATE SET value = excluded.value',
      [key, value],
    );
  }

  Future<void> close() => db.close();
}

/// Deterministic, readable ids so two worlds seeded alike hold equal rows.
Uuid fixtureUuid(int kind, int n) => Uuid.parse(
  '00000000-0000-7000-8${kind.toString().padLeft(3, '0')}-'
  '${n.toString().padLeft(12, '0')}',
);

/// The PCI the default global settings give the main entrance of cave 1.
const String kCave1MainEntrancePci = '8810281010010001';

/// An invented dataset mixing every case the strategies branch on: areas
/// with, without and with an empty identifier; caves with a stored index,
/// without one and with a non-numeric one; a cave with no area; a place
/// whose cave row is missing; existing codes in several layouts with gaps,
/// a duplicate and an empty string; entrances and main entrances; and a
/// QCRI that collides with a hash the batch will compute. Places are
/// inserted interleaved across caves so row order matters.
Future<void> seedMixedFixture(BatchWorld world, {int extraPlaces = 0}) async {
  final db = world.db;
  Future<void> area(int n, String? identifier) => db
      .into(db.surfaceAreas)
      .insert(
        SurfaceAreasCompanion.insert(
          uuid: fixtureUuid(1, n),
          title: 'Area $n',
          generalAreaIdentifier: Value(identifier),
        ),
      );
  Future<void> cave(int n, {int? area, String? index}) => db
      .into(db.caves)
      .insert(
        CavesCompanion.insert(
          uuid: fixtureUuid(2, n),
          title: 'Cave $n',
          surfaceAreaUuid: Value(area == null ? null : fixtureUuid(1, area)),
          caveLocalIndex: Value(index),
        ),
      );
  var placeNo = 0;
  Future<void> place(
    int cave, {
    String? pci,
    String? qcri,
    bool entrance = false,
    bool main = false,
  }) {
    placeNo++;
    return db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: fixtureUuid(3, placeNo),
            title: 'Place $placeNo',
            caveUuid: fixtureUuid(2, cave),
            placeCodeIdentifier: Value(pci),
            qrCodeResourceIdentifier: Value(qcri),
            isEntrance: Value(entrance || main ? 1 : 0),
            isMainEntrance: Value(main ? 1 : 0),
          ),
        );
  }

  await area(1, '101');
  await area(2, '202');
  await area(3, null);
  await area(4, '');

  await cave(1, area: 1, index: '001');
  await cave(2, area: 1);
  await cave(3, area: 1, index: '003');
  await cave(4, area: 2);
  await cave(5, area: 3);
  await cave(6);
  await cave(7, area: 4, index: 'X1');
  await cave(8, area: 2, index: '002');
  await cave(9, area: 2);

  final collidingQcri = const QcriHasher().hash(
    kCave1MainEntrancePci,
    length: 4,
  );

  await place(1, pci: '8810281010010003', qcri: '8810281010010003');
  await place(2, entrance: true);
  await place(1, main: true);
  await place(4, pci: '2');
  await place(3, pci: '8810281010030001', qcri: 'OLDQ');
  await place(1);
  await place(5, entrance: true);
  await place(1, pci: '8810281010010006');
  await place(6, main: true);
  await place(8, pci: '1', qcri: collidingQcri);
  await place(2, main: true);
  await place(4);
  await place(7, pci: '');
  await place(1, pci: '8810281010010006');
  await place(9, pci: '5');
  // A place whose cave row is gone, as an interrupted sync can leave.
  await db.customStatement('PRAGMA foreign_keys = OFF');
  await place(99);
  await db.customStatement('PRAGMA foreign_keys = ON');
  await place(8);
  await place(3, entrance: true);
  await place(2);
  await place(4, main: true);
  await place(5, pci: 'KEEP', qcri: 'KEEP');
  await place(1, pci: '8810281010010005');
  await place(6);
  await place(9, main: true);
  await place(7);
  for (var i = 0; i < extraPlaces; i++) {
    await place(1 + i % 9);
  }
}

/// The settings a batch can run under. Each entry writes its configuration
/// rows before the batch runs.
class BatchSettings {
  final String name;
  final Map<String, String> rows;
  const BatchSettings(this.name, this.rows);
}

String _strategy(String id, Map<String, Object?> config) =>
    jsonEncode({id: config});

final List<BatchSettings> kBatchSettings = [
  BatchSettings('global defaults, mirror', {
    ConfigKey.placeCodeStrategy: 'global_hierarchical',
    ConfigKey.placeCodeStrategyConfig: _strategy('global_hierarchical', {
      'country_code': '881',
      'organization_code': '028',
    }),
  }),
  BatchSettings('global, separator, legacy area width, no suffix, hash', {
    ConfigKey.placeCodeStrategy: 'global_hierarchical',
    ConfigKey.placeCodeStrategyConfig: _strategy('global_hierarchical', {
      'country_code': '881',
      'organization_code': '028',
      'segment_separator': '-',
      'general_area_identifier_width': 4,
      'main_entrance_suffix': '',
      'cave_place_local_index_width': 2,
    }),
    ConfigKey.qcriMode: 'hash',
    ConfigKey.qcriHashConfig: jsonEncode({'length': 4, 'salt': ' pepper '}),
  }),
  BatchSettings('global defaults, hash colliding at length 4', {
    ConfigKey.placeCodeStrategy: 'global_hierarchical',
    ConfigKey.placeCodeStrategyConfig: _strategy('global_hierarchical', {
      'country_code': '881',
      'organization_code': '028',
    }),
    ConfigKey.qcriMode: 'hash',
    ConfigKey.qcriHashConfig: jsonEncode({'length': 4}),
  }),
  BatchSettings('global, mirror with hashed entrances', {
    ConfigKey.placeCodeStrategyConfig: _strategy('global_hierarchical', {
      'country_code': '881',
      'organization_code': '028',
    }),
    ConfigKey.qcriHashConfig: jsonEncode({'entrance_hash': true}),
  }),
  const BatchSettings('global without dataset codes', {
    ConfigKey.placeCodeStrategy: 'global_hierarchical',
  }),
  BatchSettings('per cave, start 10 step 5 width 3', {
    ConfigKey.placeCodeStrategy: 'per_cave_sequential',
    ConfigKey.placeCodeStrategyConfig: _strategy('per_cave_sequential', {
      'start_at': 10,
      'step': 5,
      'zero_pad_width': 3,
    }),
  }),
  const BatchSettings('per cave defaults', {
    ConfigKey.placeCodeStrategy: 'per_cave_sequential',
  }),
  const BatchSettings('per area defaults, hash', {
    ConfigKey.placeCodeStrategy: 'per_area_sequential',
    ConfigKey.qcriMode: 'hash',
  }),
  BatchSettings('per area, main entrance not first', {
    ConfigKey.placeCodeStrategy: 'per_area_sequential',
    ConfigKey.placeCodeStrategyConfig: _strategy('per_area_sequential', {
      'main_entrance_first': false,
      'start_at': 2,
    }),
  }),
];

/// How the overwrite prompts are answered: a fixed answer per field and
/// per prompt number, so two runs that prompt alike are answered alike.
class PromptScript {
  final String name;
  final List<OverwriteDecision> pci;
  final List<OverwriteDecision> qcri;
  const PromptScript(this.name, {required this.pci, required this.qcri});
}

const List<PromptScript> kPromptScripts = [
  PromptScript(
    'replace all',
    pci: [OverwriteDecision.replaceAll],
    qcri: [OverwriteDecision.replaceAll],
  ),
  PromptScript(
    'keep all',
    pci: [OverwriteDecision.keepAll],
    qcri: [OverwriteDecision.keepAll],
  ),
  PromptScript(
    'mixed',
    pci: [
      OverwriteDecision.replace,
      OverwriteDecision.keep,
      OverwriteDecision.replaceAll,
    ],
    qcri: [
      OverwriteDecision.keep,
      OverwriteDecision.replace,
      OverwriteDecision.keepAll,
    ],
  ),
  PromptScript(
    'cancel at the third PCI prompt',
    pci: [
      OverwriteDecision.replace,
      OverwriteDecision.keep,
      OverwriteDecision.cancelBatch,
    ],
    qcri: [OverwriteDecision.replace],
  ),
];

/// Everything a batch run is observable by: its prompts and progress
/// calls, its summary, and what it left in the database.
class BatchTrace {
  final List<String> prompts = [];
  final List<String> progress = [];
  late final OverwritePromptCallback onPrompt;
  late final BatchProgressCallback onProgress;

  BatchTrace(PromptScript script) {
    var pciCount = 0;
    var qcriCount = 0;
    onPrompt =
        ({
          required cavePlaceUuid,
          required field,
          required existing,
          required computed,
        }) async {
          prompts.add('$cavePlaceUuid ${field.name} $existing -> $computed');
          final answers = field == OverwriteField.pci
              ? script.pci
              : script.qcri;
          final n = field == OverwriteField.pci ? pciCount++ : qcriCount++;
          return answers[n < answers.length ? n : answers.length - 1];
        };
    onProgress = (current, total) => progress.add('$current/$total');
  }
}

String describeSummary(PlaceCodeBatchSummary s) => [
  'updated=${s.updated}',
  'caves=${s.cavesUpdated}',
  'overwritten=${s.overwritten}',
  'cancelled=${s.cancelled}',
  'skipped=${s.skipped.map((i) => '${i.cavePlaceUuid}:${i.reason}')}',
  'refused=${s.refused.map((i) => '${i.cavePlaceUuid}:${i.reason}')}',
  'aborted=${s.aborted.map((i) => '${i.cavePlaceUuid}:${i.reason}')}',
  'noArea=${s.noSurfaceAreaFallbacks.map((f) => '${f.caveName}x${f.placeCount}')}',
  'noId=${s.noIdentifierFallbacks.map((f) => '${f.caveName}x${f.placeCount}')}',
].join('\n');

/// The codes, cave indices and change log a run left, without the values
/// that differ between any two runs (timestamps, generated log ids).
Future<List<String>> describeDatabase(AppDatabase db) async {
  final out = <String>[];
  final places = await db
      .customSelect(
        'SELECT uuid, place_code_identifier, qr_code_resource_identifier '
        'FROM cave_places ORDER BY rowid',
      )
      .get();
  for (final r in places) {
    out.add(
      'place ${const UuidConverter().fromSql(r.read<Uint8List>('uuid'))} '
      'pci=${r.readNullable<String>('place_code_identifier')} '
      'qcri=${r.readNullable<String>('qr_code_resource_identifier')}',
    );
  }
  final caves = await db
      .customSelect('SELECT uuid, cave_local_index FROM caves ORDER BY rowid')
      .get();
  for (final r in caves) {
    out.add(
      'cave ${const UuidConverter().fromSql(r.read<Uint8List>('uuid'))} '
      'index=${r.readNullable<String>('cave_local_index')}',
    );
  }
  final log = await db
      .customSelect(
        'SELECT uuid, entity_table, entity_uuid, change_type '
        'FROM change_log ORDER BY rowid',
      )
      .get();
  for (final r in log) {
    final fields = await db
        .customSelect(
          'SELECT field_name, old_value_short, old_value_truncated '
          'FROM change_log_field WHERE change_uuid = ? ORDER BY field_name',
          variables: [Variable.withBlob(r.read<Uint8List>('uuid'))],
        )
        .get();
    final described = fields.map((f) {
      final old = f.readNullable<Uint8List>('old_value_short');
      return '${f.read<String>('field_name')}='
          '${old == null ? 'null' : utf8.decode(old, allowMalformed: true)}'
          '${f.read<int>('old_value_truncated') == 1 ? '(truncated)' : ''}';
    });
    out.add(
      'log ${r.read<String>('entity_table')} '
      '${const UuidConverter().fromSql(r.read<Uint8List>('entity_uuid'))} '
      'type=${r.read<int>('change_type')} ${described.join(' ')}',
    );
  }
  return out;
}
