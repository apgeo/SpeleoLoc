import 'package:speleoloc/data/source/database/app_database.dart';

/// Runs queued writes in the order they were queued, [chunkSize] to a
/// transaction.
///
/// One transaction per write paid a commit, and an fsync, per write, and
/// woke every watcher of the written tables each time; one transaction for a
/// whole batch would hold the database for as long as the batch runs. A
/// write that fails rolls back its chunk, and the error reaches the caller
/// of [add] or [flush].
class ChunkedWriteQueue {
  final AppDatabase _db;
  final int chunkSize;
  final List<Future<void> Function()> _pending = [];

  ChunkedWriteQueue(this._db, {required this.chunkSize})
    : assert(chunkSize > 0);

  Future<void> add(Future<void> Function() write) async {
    _pending.add(write);
    if (_pending.length >= chunkSize) await flush();
  }

  Future<void> flush() async {
    if (_pending.isEmpty) return;
    final chunk = List.of(_pending);
    _pending.clear();
    await _db.transaction(() async {
      for (final write in chunk) {
        await write();
      }
    });
  }
}
