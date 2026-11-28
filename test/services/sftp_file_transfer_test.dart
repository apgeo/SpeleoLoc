import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/sftp_file_transfer.dart';

/// A remote file whose read stream the test feeds by hand.
class _FakeRemoteFile implements SftpFile {
  final StreamController<Uint8List> chunks = StreamController<Uint8List>();
  bool readStopped = false;

  /// Cancelling the read never completes, as when the read in flight waits
  /// on a dead link.
  bool deadLink = false;

  /// Requests still in flight when the read stops fail later, unawaited,
  /// as dartssh2's read-ahead does once the connection closes.
  bool strayFailureAfterStop = false;

  _FakeRemoteFile() {
    chunks.onCancel = () {
      readStopped = true;
      if (strayFailureAfterStop) {
        // ignore: discarded_futures
        Future<void>.delayed(
          const Duration(milliseconds: 10),
          () => throw SftpAbortError('Connection closed'),
        );
      }
      return deadLink ? Completer<void>().future : null;
    };
  }

  void Function(int bytesRead)? _onProgress;
  int _sent = 0;

  void send(int length) {
    chunks.add(Uint8List(length));
    _sent += length;
    _onProgress?.call(_sent);
  }

  @override
  Stream<Uint8List> read({
    int? length,
    int offset = 0,
    void Function(int bytesRead)? onProgress,
    int chunkSize = 0,
    int maxPendingRequests = 0,
  }) {
    _onProgress = onProgress;
    return chunks.stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sink implements StreamSink<List<int>> {
  int bytes = 0;

  @override
  void add(List<int> data) => bytes += data.length;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('an SFTP download', () {
    test('reads every chunk into the sink', () async {
      final file = _FakeRemoteFile();
      final sink = _Sink();
      final progress = <int>[];

      final reading = sftpReadInto(file, sink, onProgress: progress.add);
      file
        ..send(10)
        ..send(5);
      await file.chunks.close();
      await reading;

      expect(sink.bytes, 15);
      expect(progress, [10, 15]);
    });

    test('cancelled part-way stops reading at once, even when the read in '
        'flight never answers', () async {
      final file = _FakeRemoteFile()..deadLink = true;
      final sink = _Sink();
      final token = CancelToken();

      final reading = sftpReadInto(file, sink, cancelToken: token);
      file.send(10);
      await Future<void>.delayed(Duration.zero);
      token.cancel();

      await expectLater(
        reading.timeout(const Duration(seconds: 2)),
        throwsA(isA<TransferCancelledException>()),
      );
      expect(file.readStopped, isTrue);
      expect(sink.bytes, 10);
    });

    test('requests that fail after it stopped raise no uncaught '
        'error', () async {
      final file = _FakeRemoteFile()
        ..deadLink = true
        ..strayFailureAfterStop = true;
      final token = CancelToken();

      final reading = sftpReadInto(file, _Sink(), cancelToken: token);
      token.cancel();
      await expectLater(reading, throwsA(isA<TransferCancelledException>()));

      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('a failing read fails the download', () async {
      final file = _FakeRemoteFile();

      final reading = sftpReadInto(file, _Sink());
      file.chunks.addError(SftpStatusError(4, 'Failure'));

      await expectLater(reading, throwsA(isA<SftpStatusError>()));
      expect(file.readStopped, isTrue);
    });
  });
}
