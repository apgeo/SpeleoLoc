import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';

/// A foreign key from one synced table to another.
class SyncForeignKey {
  const SyncForeignKey({
    required this.column,
    required this.parentTable,
    required this.nullable,
  });

  final String column;
  final String parentTable;

  /// A nullable reference is cleared when its parent goes; a required one
  /// goes with it.
  final bool nullable;
}

/// A uniqueness rule of a synced table other than its primary key: a UNIQUE
/// constraint or a unique index, which may be partial, or a rule only the
/// merge keeps.
class SyncUniqueKey {
  const SyncUniqueKey({
    required this.columns,
    this.where,
    this.keptByMerge = false,
  });

  final List<String> columns;

  /// The partial index's condition as the schema states it; null when the
  /// rule covers every row.
  final String? where;

  /// The database does not enforce this rule, so rows already here may break
  /// it; an edit that leaves a record's key as it was is never held over it.
  final bool keptByMerge;
}

/// How the synced tables hang together and what they keep unique, read
/// from the database itself rather than restated here, so the merge follows
/// the schema an upgraded file actually has.
///
/// References to `users` are authorship: a user is matched by name across
/// devices and never removed by a merge, so they are left out of [parentsOf]
/// and [childrenOf].
///
/// A table outside the merge whose rows refer to a merged one is read too,
/// so that [childrenOf] lists it: a deletion or merge of the record its rows
/// need reaches them like any other, or the import would end on the foreign
/// key check. Its rows are only ever removed, detached or moved, never
/// merged. A database upgraded from an older app can still hold such rows
/// (`cave_entrances` naming a cave).
class SyncSchema {
  SyncSchema._(this._db, this._tables);

  final AppDatabase _db;
  final Map<String, _TableShape> _tables;

  static const _authorTable = 'users';

  /// Rules the database does not enforce that a merge still must not break.
  /// A cave's index in its surface area is part of every place code made in
  /// the cave, and each phone picks a free one among the caves it has, so
  /// two phones that each add a cave to one area before syncing can pick the
  /// same; written as it is, the second cave would mint the first one's
  /// codes.
  static const _mergeKeys = <String, List<SyncUniqueKey>>{
    'caves': <SyncUniqueKey>[
      SyncUniqueKey(
        columns: <String>['surface_area_uuid', 'cave_local_index'],
        keptByMerge: true,
      ),
    ],
  };

  static Future<SyncSchema> read(
    AppDatabase db,
    Iterable<String> tables,
  ) async {
    final merged = tables.toSet();
    final shapes = <String, _TableShape>{};
    for (final table in [...merged, ...await _referring(db, merged)]) {
      final info = await db.customSelect('PRAGMA table_info($table)').get();
      final columns = <String, bool>{
        for (final row in info)
          row.read<String>('name'): row.read<int>('notnull') == 0,
      };
      final text = <String>{
        for (final row in info)
          if (_isText(row.read<String>('type'))) row.read<String>('name'),
      };
      final parents = <SyncForeignKey>[
        for (final row
            in await db.customSelect('PRAGMA foreign_key_list($table)').get())
          if (row.read<String>('table') != _authorTable)
            SyncForeignKey(
              column: row.read<String>('from'),
              parentTable: row.read<String>('table'),
              nullable: columns[row.read<String>('from')] ?? true,
            ),
      ];
      final keys = <SyncUniqueKey>[];
      for (final index
          in await db.customSelect('PRAGMA index_list($table)').get()) {
        if (index.read<int>('unique') != 1) continue;
        if (index.read<String>('origin') == 'pk') continue;
        final name = index.read<String>('name');
        final cols = <String>[
          for (final c
              in await db.customSelect("PRAGMA index_info('$name')").get())
            c.read<String>('name'),
        ];
        String? where;
        if (index.read<int>('partial') == 1) {
          final sql = await db
              .customSelect(
                "SELECT sql FROM sqlite_master WHERE type = 'index' "
                'AND name = ?',
                variables: [Variable<String>(name)],
              )
              .getSingleOrNull();
          where = _partialCondition(sql?.read<String?>('sql'));
        }
        keys.add(SyncUniqueKey(columns: cols, where: where));
      }
      for (final key in _mergeKeys[table] ?? const <SyncUniqueKey>[]) {
        if (key.columns.every(columns.containsKey)) keys.add(key);
      }
      shapes[table] = _TableShape(columns, text, parents, keys);
    }
    return SyncSchema._(db, shapes);
  }

  /// The tables outside [merged], keyed by uuid, with a foreign key into
  /// one of them other than authorship.
  static Future<List<String>> _referring(
    AppDatabase db,
    Set<String> merged,
  ) async => <String>[
    for (final info in db.allTables)
      if (!merged.contains(info.actualTableName) &&
          info.columnsByName.containsKey('uuid') &&
          (await db
                  .customSelect(
                    'PRAGMA foreign_key_list(${info.actualTableName})',
                  )
                  .get())
              .map((row) => row.read<String>('table'))
              .any(
                (parent) => parent != _authorTable && merged.contains(parent),
              ))
        info.actualTableName,
  ];

  static bool _isText(String declared) {
    final type = declared.toUpperCase();
    return type.contains('TEXT') ||
        type.contains('CHAR') ||
        type.contains('CLOB');
  }

  static String? _partialCondition(String? sql) {
    if (sql == null) return null;
    final at = sql.toUpperCase().lastIndexOf(' WHERE ');
    return at < 0 ? null : sql.substring(at + 7).trim();
  }

  bool has(String table) => _tables.containsKey(table);

  Set<String> columnsOf(String table) => _tables[table]!.columns.keys.toSet();

  List<SyncForeignKey> parentsOf(String table) => _tables[table]!.parents;

  /// Every reference into [table], as (child table, foreign key).
  List<(String, SyncForeignKey)> childrenOf(String table) => [
    for (final entry in _tables.entries)
      for (final fk in entry.value.parents)
        if (fk.parentTable == table) (entry.key, fk),
  ];

  /// The SQL giving a row's own last-change time. Link tables carry no
  /// `updated_at`, and never change once written.
  String stampOf(String table) =>
      _tables[table]!.columns.containsKey('updated_at')
      ? 'COALESCE(updated_at, created_at, 0)'
      : 'COALESCE(created_at, 0)';

  /// The uuid of a local row, other than [own] and [ignore], that holds the
  /// unique key [values] would claim, with the uniqueness rule it collides
  /// on; null when the row could be written. [values] maps column names to
  /// SQL values; [current], for an edit, the values [own] has here now.
  ///
  /// Rows already here that a merge moves or detaches are checked against
  /// the database's own rules only ([withMergeRules] false): a merge carried
  /// over from another device must succeed here as it did there.
  Future<(Uuid, SyncUniqueKey)?> findCollision(
    String table,
    Map<String, Object?> values,
    Uuid own, {
    Set<Uuid> ignore = const <Uuid>{},
    Map<String, Object?>? current,
    bool withMergeRules = true,
  }) async {
    final others = <Uuid>[own, ...ignore];
    for (final key in _tables[table]!.keys) {
      // NULLs never collide in a unique rule.
      if (key.columns.any((c) => values[c] == null)) continue;
      if (key.keptByMerge &&
          (!withMergeRules ||
              (current != null &&
                  key.columns.every((c) => _same(values[c], current[c]))))) {
        continue;
      }
      final where = key.where;
      if (where != null && !await _matches(table, where, values)) continue;
      final row = await _db
          .customSelect(
            'SELECT uuid FROM $table WHERE '
            '${key.columns.map((c) => '$c = ?').join(' AND ')} '
            'AND uuid NOT IN (${List.filled(others.length, '?').join(', ')})'
            '${where == null ? '' : ' AND ($where)'} LIMIT 1',
            variables: [
              for (final c in key.columns) variable(values[c]),
              for (final o in others) Variable<Uint8List>(o.bytes),
            ],
          )
          .getSingleOrNull();
      if (row != null) {
        return (Uuid.fromBytes(row.read<Uint8List>('uuid')), key);
      }
    }
    return null;
  }

  /// Values that take the row [uuid] of [table] off every unique key for a
  /// moment, so that records trading keys among themselves can each be
  /// written in turn: in each key a text column gets a value derived from
  /// [uuid], which no other record holds, or failing that a nullable column
  /// is emptied. A text column comes first because emptying a column can
  /// bring the row under a partial index it was outside of. Null when a key
  /// has neither kind of column.
  Map<String, Object?>? parkingOf(String table, Uuid uuid) {
    final shape = _tables[table]!;
    final parking = <String, Object?>{};
    for (final key in shape.keys) {
      if (key.columns.any(parking.containsKey)) continue;
      final text = key.columns.where(shape.text.contains).firstOrNull;
      if (text != null) {
        parking[text] = '~parked~$uuid';
        continue;
      }
      final nullable = key.columns
          .where((c) => shape.columns[c] ?? false)
          .firstOrNull;
      if (nullable == null) return null;
      parking[nullable] = null;
    }
    return parking;
  }

  /// Whether the row [values] falls under a partial index's condition,
  /// evaluated by SQLite itself on the row's own values.
  Future<bool> _matches(
    String table,
    String where,
    Map<String, Object?> values,
  ) async {
    final names = columnsOf(table).toList();
    final row = await _db
        .customSelect(
          'WITH $table(${names.join(', ')}) AS '
          '(VALUES (${List.filled(names.length, '?').join(', ')})) '
          'SELECT 1 FROM $table WHERE $where',
          variables: [for (final n in names) variable(values[n])],
        )
        .getSingleOrNull();
    return row != null;
  }

  /// Whether two SQL values are the same; uuids come as byte lists.
  static bool _same(Object? a, Object? b) {
    if (a is! Uint8List || b is! Uint8List) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// [value] bound as SQLite stores it.
  static Variable<Object> variable(Object? value) => switch (value) {
    null => const Variable<Object>(null),
    final Uint8List v => Variable<Uint8List>(v),
    final int v => Variable<int>(v),
    final double v => Variable<double>(v),
    final bool v => Variable<int>(v ? 1 : 0),
    final String v => Variable<String>(v),
    final Object v => Variable<String>(v.toString()),
  };
}

class _TableShape {
  _TableShape(this.columns, this.text, this.parents, this.keys);

  /// Column name to whether it may be NULL.
  final Map<String, bool> columns;

  /// The columns declared with a text type.
  final Set<String> text;
  final List<SyncForeignKey> parents;
  final List<SyncUniqueKey> keys;
}
