import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/utils/app_logger.dart';

final _log = AppLogger.of('SftpFileTransfer');

/// What dartssh2's own download asks for per read; its read defaults are
/// four times smaller and half as many in flight.
const int _readChunk = 64 * 1024;
const int _readsInFlight = 128;
const int _minReadChunk = 8 * 1024;

/// Reads the whole of [file] into [sink], reporting the bytes read so far to
/// [onProgress]. Fails with [FtpTransportException] when fewer bytes arrive
/// than the server said the file holds.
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
  void fail(Object e, StackTrace st) {
    if (!done.isCompleted) done.completeError(e, st);
  }

  StreamSubscription<Uint8List>? reading;
  var received = 0;

  // dartssh2 asks for every chunk at a fixed offset, so a server that
  // answers a read with less than asked leaves a gap the stream closes up
  // without a word. A short answer restarts the read where the bytes
  // stopped, asking no more per read than the server gave.
  void readFrom(int size, int chunkSize) {
    var askedUpTo = received;
    reading = file
        .read(
          offset: received,
          length: size - received,
          chunkSize: chunkSize,
          maxPendingRequests: _readsInFlight,
        )
        .listen(
          (chunk) {
            if (done.isCompleted) return;
            final asked = (size - askedUpTo).clamp(0, chunkSize);
            askedUpTo += asked;
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(received);
            if (chunk.length < asked) {
              unawaited(reading?.cancel());
              // A server may answer short once for its own reasons; the
              // floor keeps that from slowing the rest of the file to a
              // crawl.
              readFrom(size, max(chunk.length, _minReadChunk));
            }
          },
          onError: fail,
          onDone: () {
            if (done.isCompleted) return;
            if (received < size) {
              fail(
                FtpTransportException(
                  'Incomplete download: received $received of $size bytes',
                ),
                StackTrace.current,
              );
            } else {
              done.complete();
            }
          },
        );
  }

  unawaited(
    file
        .stat()
        .then((attrs) {
          if (done.isCompleted) return;
          final size = attrs.size;
          if (size == null) {
            throw const FtpTransportException(
              'The server did not say how large the file is',
            );
          }
          readFrom(size, _readChunk);
        })
        .catchError(fail),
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
    unawaited(reading?.cancel());
    Error.throwWithStackTrace(e, st);
  });
});

/// Bytes per write, and writes awaiting the server's answer at once: about
/// the megabyte dartssh2's own writer keeps on the wire.
const int _writeBlock = 64 * 1024;
const int _writesInFlight = 16;

/// Writes [source] into [file] from its start, reporting the bytes the
/// server has confirmed to [onProgress], and closes [file].
///
/// Closing a handle under writes still in flight fails them, so [file] is
/// closed only once every write sent has been answered. Cancelling
/// [cancelToken] stops sending at once and throws
/// [TransferCancelledException]; the close then follows in the background,
/// as it does after a failed write: on a dead link it never comes, and
/// nothing waits for it.
Future<void> sftpWriteAndClose(
  SftpFile file,
  File source, {
  void Function(int bytesWritten)? onProgress,
  CancelToken? cancelToken,
}) => _contained(() async {
  final sending = _sendAll(file, source, onProgress, cancelToken);
  try {
    final sent = await Future.any<bool>([
      sending.then((_) => true),
      if (cancelToken != null) cancelToken.whenCancelled.then((_) => false),
    ]);
    if (!sent) throw const TransferCancelledException();
    cancelToken?.throwIfCancelled();
    await file.close();
  } catch (_) {
    unawaited(
      sending
          .then((_) {}, onError: (Object _) {})
          .then((_) => file.close())
          .catchError(
            (Object e, StackTrace st) =>
                _log.fine('SFTP close after a stopped upload failed', e, st),
          ),
    );
    rethrow;
  }
});

/// Sends [source] in blocks, keeping [_writesInFlight] unanswered at most.
/// Completes once every write sent has been answered, with the first
/// failure if there was one; stops sending at the first failure or when
/// [cancelToken] is cancelled.
Future<void> _sendAll(
  SftpFile file,
  File source,
  void Function(int bytesWritten)? onProgress,
  CancelToken? cancelToken,
) async {
  final input = await source.open();
  final inFlight = <Future<void>>{};
  Object? failure;
  StackTrace? failureTrace;
  void fail(Object e, StackTrace st) {
    failure ??= e;
    failureTrace ??= st;
  }

  var offset = 0;
  var written = 0;
  try {
    while (failure == null && !(cancelToken?.cancelled ?? false)) {
      final Uint8List block;
      try {
        block = await input.read(_writeBlock);
      } catch (e, st) {
        fail(e, st);
        break;
      }
      if (block.isEmpty) break;
      final at = offset;
      offset += block.length;
      late final Future<void> write;
      write = file
          .writeBytes(block, offset: at)
          .then((_) {
            written += block.length;
            if (!(cancelToken?.cancelled ?? false)) onProgress?.call(written);
          }, onError: fail)
          .whenComplete(() => inFlight.remove(write));
      inFlight.add(write);
      if (inFlight.length >= _writesInFlight) await Future.any(inFlight);
    }
    await Future.wait(inFlight.toList());
  } finally {
    await input.close();
  }
  final error = failure;
  if (error != null) Error.throwWithStackTrace(error, failureTrace!);
}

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
