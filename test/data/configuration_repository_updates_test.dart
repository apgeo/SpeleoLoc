import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';

/// A write to a configuration row reaches whatever watches the table.
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a string write is told to the table\'s watchers', () async {
    final updates = db.tableUpdates(
      TableUpdateQuery.onTable(db.configurations),
    );
    final first = updates.first;

    await ConfigurationRepository(db).writeString('some_key', 'v');

    await expectLater(
      first.timeout(const Duration(seconds: 2)),
      completion(isNotEmpty),
    );
  });
}
