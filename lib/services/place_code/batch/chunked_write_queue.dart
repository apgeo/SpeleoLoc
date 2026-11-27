import 'package:speleoloc/data/source/database/app_database.dart';

/// Runs queued writes in the order they were queued, [chunkSize] to a
/// transaction.
///
/// One transaction per write paid a commit, and an fsync, per write, and
/// woke every watcher of the written tables each time; one transaction for a
/// whole batch would hold the database for as long as the batch runs.
///
/// A write that fails rolls back its whole chunk, so the chunk is then run
/// again one write to a transaction: the writes queued before the failing
/// one are kept, the failing write's error reaches the caller of [add] or
/// [flush], and the writes queued after it are dropped — what committing
/// every write on its own and stopping at the first error left behind.
/// Queued writes must therefore only touch the database, so that running a
/// rolled-back write again is safe.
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
    try {
      await _db.transaction(() async {
        for (final write in chunk) {
          await write();
        }
      });
    } catch (_) {
      for (final write in chunk) {
        await _db.transaction(write);
      }
    }
  }
}
