import 'package:speleoloc/data/source/database/app_database.dart';

/// Runs SQL typed into the debug SQL console against the open database,
/// unchecked: the console exists to reach what no screen offers.
class RawSqlRunner {
  final AppDatabase _db;

  RawSqlRunner(this._db);

  /// The rows a query returns, each as column name to value.
  Future<List<Map<String, Object?>>> select(String sql) async => [
    for (final row in await _db.customSelect(sql).get()) row.data,
  ];

  /// Runs a statement that returns no rows.
  Future<void> execute(String sql) => _db.customStatement(sql);
}
