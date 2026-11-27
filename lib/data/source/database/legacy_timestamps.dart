import 'package:drift/drift.dart';

/// Very old data stored some of these timestamps in seconds; everything
/// written since uses milliseconds. Left as they are, such values lose every
/// newest-wins comparison and show dates in 1970.
///
/// Only the audit columns, which the app alone stamps with the present time.
/// The dates of a trip and of its points are the caver's, and an old
/// expedition dated before 1973 is a real date in milliseconds that the
/// seconds test below would take for seconds and move a thousandfold.
const Set<String> legacyTimestampColumns = {
  'created_at',
  'updated_at',
  'deleted_at',
  'changed_at',
};

/// A millisecond timestamp below this would fall before 1973, so a smaller
/// non-zero value can only be seconds.
const int _secondsCeiling = 100000000000;

/// Returns [value] in milliseconds, converting a legacy value in seconds.
int? timestampToMillis(int? value) =>
    value != null && value > 0 && value < _secondsCeiling
    ? value * 1000
    : value;

/// The `configurations` row recording that this database file has had
/// [normalizeLegacyTimestamps]. Device-only: it describes one file, not the
/// caver's data, so it is outside the synced keys and is removed from the
/// database copies an export hands out.
const String legacyTimestampsNormalizedKey = 'legacy_timestamps_normalized';

/// Runs [normalizeLegacyTimestamps] on [db] unless the database records
/// having done so. For every open: the pass scans every table, and once it
/// has run only a merge of older data or a replaced file can bring seconds
/// back, and those call [renormalizeLegacyTimestamps].
Future<void> normalizeLegacyTimestampsOnce(GeneratedDatabase db) async {
  if (await _hasConfigurations(db)) {
    final marked = await db
        .customSelect(
          'SELECT 1 FROM configurations WHERE title = ? LIMIT 1',
          variables: [Variable.withString(legacyTimestampsNormalizedKey)],
        )
        .get();
    if (marked.isNotEmpty) return;
  }
  await renormalizeLegacyTimestamps(db);
}

/// Runs [normalizeLegacyTimestamps] on [db] whether or not it ran before,
/// and records that it has. For a merge that brought rows in seconds, and
/// for a replaced database file, whose record may come from another device
/// or from before rows were added to it.
Future<void> renormalizeLegacyTimestamps(GeneratedDatabase db) async {
  await normalizeLegacyTimestamps(db);
  // A file upgraded from one that held only some tables may still lack
  // `configurations`; with nowhere to keep the record, it is converted at
  // every open, as before the record existed.
  if (!await _hasConfigurations(db)) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  await db.customStatement(
    'INSERT INTO configurations (title, value, created_at, updated_at) '
    'VALUES (?, ?, ?, ?) '
    'ON CONFLICT(title) DO UPDATE SET value = excluded.value, '
    'updated_at = excluded.updated_at',
    [legacyTimestampsNormalizedKey, '$now', now, now],
  );
}

Future<bool> _hasConfigurations(GeneratedDatabase db) async =>
    (await db
            .customSelect(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' "
              "AND name = 'configurations'",
            )
            .get())
        .isNotEmpty;

/// Removes [legacyTimestampsNormalizedKey] from the database file at [path],
/// a copy of [db]'s file about to leave the device, through [db]'s own
/// connection. Whoever opens the copy then runs the pass itself instead of
/// relying on a record made elsewhere.
Future<void> dropLegacyTimestampsMarkerFrom(
  GeneratedDatabase db,
  String path,
) async {
  await db.customStatement('ATTACH DATABASE ? AS outgoing', [path]);
  try {
    await db.customStatement(
      'DELETE FROM outgoing.configurations WHERE title = ?',
      [legacyTimestampsNormalizedKey],
    );
  } finally {
    await db.customStatement('DETACH DATABASE outgoing');
  }
}

/// Rewrites every legacy seconds value of [legacyTimestampColumns] in [db]
/// to milliseconds. Only such values change, so running it again does
/// nothing. Not a schema step, so a database file restored from an older
/// app later is converted too: a replaced file always runs it again.
/// Nothing is change-logged, so it does not by itself cause an upload.
///
/// Columns are taken from the file itself, not from the declared schema: a
/// database brought up from an old version need not have every declared
/// column.
Future<void> normalizeLegacyTimestamps(GeneratedDatabase db) async {
  for (final table in db.allTables) {
    final present = await db
        .customSelect('PRAGMA table_info(${table.actualTableName})')
        .get();
    for (final row in present) {
      final c = row.read<String>('name');
      if (!legacyTimestampColumns.contains(c)) continue;
      await db.customStatement(
        'UPDATE ${table.actualTableName} SET $c = $c * 1000 '
        'WHERE $c > 0 AND $c < $_secondsCeiling',
      );
    }
  }
}
