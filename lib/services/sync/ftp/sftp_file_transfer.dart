import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/utils/app_logger.dart';

final _log = AppLogger.of('SftpFileTransfer');

/// Reads the whole of [file] into [sink], reporting the bytes read so far to
/// [onProgress].
///
/// Cancelling [cancelToken] stops the read at once and throws
/// [TransferCancelledException]; dartssh2's own download cannot be stopped
/// and runs to the end of the file. Read-ahead requests still in flight are
/// left to the server; the caller must not wait on [file]'s close.
Future<void> sftpReadInto(
  SftpFile file,
  StreamSink<List<int>> sink, {
  void Function(int bytesRead)? onProgress,
  CancelToken? cancelToken,
}) => _contained(() {
  final done = Completer<void>();
  final reading = file
      .read(
        onProgress: onProgress,
        // What dartssh2's own download asks for; its read defaults are four
        // times smaller and half as many in flight.
        chunkSize: 64 * 1024,
        maxPendingRequests: 128,
      )
      .listen(
        sink.add,
        onError: (Object e, StackTrace st) {
          if (!done.isCompleted) done.completeError(e, st);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );
  if (cancelToken != null) {
    unawaited(
      cancelToken.whenCancelled.then((_) {
        if (!done.isCompleted) {
          done.completeError(const TransferCancelledException());
        }
      }),
    );
  }
  // Stops reading without waiting for it: that completes only once the
  // read in flight is answered, which on a dead link it never is.
  return done.future.catchError((Object e, StackTrace st) {
    unawaited(reading.cancel());
    Error.throwWithStackTrace(e, st);
  });
});

/// Runs [transfer] in a zone of its own. dartssh2 issues read-ahead and
/// write requests it does not always await; when a transfer stops early and
/// the connection then closes, those fail as uncaught errors. Here they end
/// the transfer if it is still running, and are only logged after.
Future<T> _contained<T>(Future<T> Function() transfer) {
  final result = Completer<T>();
  runZonedGuarded(
    () {
      transfer().then(
        result.complete,
        onError: (Object e, StackTrace st) {
          if (!result.isCompleted) result.completeError(e, st);
        },
      );
    },
    (e, st) {
      if (!result.isCompleted) {
        result.completeError(e, st);
      } else {
        _log.fine('SFTP request failed after its transfer ended', e, st);
      }
    },
  );
  return result.future;
}
