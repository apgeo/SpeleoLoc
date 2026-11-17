import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';

/// Each tag's history page opens its own watch on the readings table; one
/// left behind after the page closes keeps a query and every row it read.
void main() {
  test('the history of a tag is let go once nothing watches it', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final history = ruuviHistoryStreamProvider('AA:BB:CC:DD:EE:01');

    final watching = container.listen(history, (_, _) {});
    expect(container.exists(history), isTrue);
    watching.close();
    await container.pump();

    expect(container.exists(history), isFalse);
  });
}
