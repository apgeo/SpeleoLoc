import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/place_code/batch/chunked_write_queue.dart';

/// A write that fails rolls back its chunk; the queue must still leave
/// behind what committing each write on its own and stopping at the failure
/// would have left.
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> Function() insert(String title) =>
      () => db.customStatement(
        'INSERT INTO configurations (title, value, created_at, updated_at) '
        "VALUES (?, 'v', 0, 0)",
        [title],
      );

  Future<void> failing() async => throw const _InventedFailure();

  Future<List<String>> titles() async => [
    for (final row
        in await db
            .customSelect(
              "SELECT title FROM configurations WHERE title LIKE 'w%' "
              'ORDER BY title',
            )
            .get())
      row.read<String>('title'),
  ];

  test('a full chunk keeps the writes before the failing one', () async {
    final queue = ChunkedWriteQueue(db, chunkSize: 5);
    await queue.add(insert('w1'));
    await queue.add(insert('w2'));
    await queue.add(failing);
    await queue.add(insert('w4'));

    await expectLater(
      queue.add(insert('w5')),
      throwsA(isA<_InventedFailure>()),
    );
    expect(await titles(), ['w1', 'w2']);

    // The failed chunk is not run a second time by a later flush.
    await queue.flush();
    expect(await titles(), ['w1', 'w2']);
  });

  test('a flush keeps the writes before the failing one', () async {
    final queue = ChunkedWriteQueue(db, chunkSize: 200);
    await queue.add(insert('w1'));
    await queue.add(failing);
    await queue.add(insert('w3'));

    await expectLater(queue.flush(), throwsA(isA<_InventedFailure>()));
    expect(await titles(), ['w1']);
  });

  test('earlier chunks stay committed', () async {
    final queue = ChunkedWriteQueue(db, chunkSize: 2);
    await queue.add(insert('w1'));
    await queue.add(insert('w2'));
    await queue.add(failing);

    await expectLater(queue.flush(), throwsA(isA<_InventedFailure>()));
    expect(await titles(), ['w1', 'w2']);
  });
}

class _InventedFailure implements Exception {
  const _InventedFailure();
}
