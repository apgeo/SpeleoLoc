import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/raw_sql_runner.dart';

/// The debug SQL console runs what it is given against the database it was
/// built on. The database is empty and in memory.
void main() {
  late AppDatabase db;
  late RawSqlRunner runner;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    runner = RawSqlRunner(db);
  });

  tearDown(() => db.close());

  test('a statement runs and a query returns its rows by column', () async {
    await runner.execute('CREATE TABLE invented (a INTEGER, b TEXT)');
    await runner.execute("INSERT INTO invented VALUES (1, 'x'), (2, 'y')");

    final rows = await runner.select('SELECT a, b FROM invented ORDER BY a');

    expect(rows, [
      {'a': 1, 'b': 'x'},
      {'a': 2, 'b': 'y'},
    ]);
  });
}
