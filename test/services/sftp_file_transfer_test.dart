import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/sftp_file_transfer.dart';

const _chunk = 64 * 1024;

/// A remote file of [size] bytes whose read stream the test feeds by hand.
class _FakeRemoteFile implements SftpFile {
  _FakeRemoteFile({this.size = 16 * _chunk}) {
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

  final int size;
  final StreamController<Uint8List> chunks = StreamController<Uint8List>();
  bool readStopped = false;

  /// Cancelling the read never completes, as when the read in flight waits
  /// on a dead link.
  bool deadLink = false;

  /// Requests still in flight when the read stops fail later, unawaited,
  /// as dartssh2's read-ahead does once the connection closes.
  bool strayFailureAfterStop = false;

  void send(int length) => chunks.add(Uint8List(length));

  @override
  Future<SftpFileAttrs> stat() async => SftpFileAttrs(size: size);

  @override
  Stream<Uint8List> read({
    int? length,
    int offset = 0,
    void Function(int bytesRead)? onProgress,
    int chunkSize = 0,
    int maxPendingRequests = 0,
  }) => chunks.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A remote file the upload writes into. Each write waits for the test to
/// answer it, unless [answerAtOnce].
class _FakeUploadTarget implements SftpFile {
  bool answerAtOnce = false;
  final List<(int offset, int length, Completer<void> answer)> writes = [];
  final List<int> received = [];
  int closes = 0;
  int unansweredAtClose = -1;

  int get unanswered => writes.where((w) => !w.$3.isCompleted).length;

  void answerAll() {
    for (final w in writes) {
      if (!w.$3.isCompleted) w.$3.complete();
    }
  }

  @override
  Future<void> writeBytes(Uint8List data, {int offset = 0}) {
    final answer = Completer<void>();
    writes.add((offset, data.length, answer));
    received.addAll(data);
    if (answerAtOnce) answer.complete();
    return answer.future;
  }

  @override
  Future<void> close() async {
    closes++;
    unansweredAtClose = unanswered;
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

/// A remote file read the way dartssh2 reads one: a request per
/// [chunkSize] at fixed offsets, answered in order, each answer cut to
/// [maxAnswer] bytes as a server with a smaller read limit does.
class _OffsetRemoteFile implements SftpFile {
  _OffsetRemoteFile(this.content, {required this.maxAnswer});

  final Uint8List content;
  final int maxAnswer;

  @override
  Future<SftpFileAttrs> stat() async => SftpFileAttrs(size: content.length);

  @override
  Stream<Uint8List> read({
    int? length,
    int offset = 0,
    void Function(int bytesRead)? onProgress,
    int chunkSize = 0,
    int maxPendingRequests = 0,
  }) async* {
    final end = offset + length!;
    for (var at = offset; at < end; at += chunkSize) {
      await Future<void>.delayed(Duration.zero);
      final asked = (end - at).clamp(0, chunkSize);
      yield Uint8List.sublistView(content, at, at + asked.clamp(0, maxAnswer));
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CollectingSink implements StreamSink<List<int>> {
  final BytesBuilder _bytes = BytesBuilder();

  Uint8List get bytes => _bytes.toBytes();

  @override
  void add(List<int> data) => _bytes.add(data);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('an SFTP download', () {
    test('reads every chunk into the sink', () async {
      final file = _FakeRemoteFile(size: _chunk + 5);
      final sink = _Sink();
      final progress = <int>[];

      final reading = sftpReadInto(file, sink, onProgress: progress.add);
      file
        ..send(_chunk)
        ..send(5);
      await file.chunks.close();
      await reading;

      expect(sink.bytes, _chunk + 5);
      expect(progress, [_chunk, _chunk + 5]);
    });

    test('that ends before the size the server gave fails as '
        'incomplete', () async {
      final file = _FakeRemoteFile(size: 3 * _chunk);

      final reading = sftpReadInto(file, _Sink());
      file.send(_chunk);
      await file.chunks.close();

      await expectLater(
        reading,
        throwsA(
          isA<FtpTransportException>().having(
            (e) => e.message,
            'message',
            contains('$_chunk of ${3 * _chunk}'),
          ),
        ),
      );
    });

    // Like a server that caps its reads below what dartssh2 asks for; the
    // second cap is under the smallest read the download falls back to.
    for (final cap in [20000, 3000]) {
      test('from a server that answers at most $cap bytes a read arrives '
          'whole and in order', () async {
        final content = Uint8List.fromList(
          List<int>.generate(5 * _chunk + 123, (i) => (i * 7) % 251),
        );
        final file = _OffsetRemoteFile(content, maxAnswer: cap);
        final sink = _CollectingSink();

        await sftpReadInto(file, sink);

        expect(sink.bytes, content);
      });
    }

    test('cancelled part-way stops reading at once, even when the read in '
        'flight never answers', () async {
      final file = _FakeRemoteFile()..deadLink = true;
      final sink = _Sink();
      final token = CancelToken();

      final reading = sftpReadInto(file, sink, cancelToken: token);
      file.send(_chunk);
      await Future<void>.delayed(Duration.zero);
      token.cancel();

      await expectLater(
        reading.timeout(const Duration(seconds: 2)),
        throwsA(isA<TransferCancelledException>()),
      );
      expect(file.readStopped, isTrue);
      expect(sink.bytes, _chunk);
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

  group('an SFTP upload', () {
    late Directory scratch;
    late File source;
    final bytes = List<int>.generate(300 * 1024, (i) => i % 253);

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('sftp_upload_test_');
      source = File('${scratch.path}/a.zip')..writeAsBytesSync(bytes);
    });
    tearDown(() => scratch.delete(recursive: true));

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    test('sends the whole file in order, then closes it', () async {
      final target = _FakeUploadTarget()..answerAtOnce = true;
      final progress = <int>[];

      await sftpWriteAndClose(target, source, onProgress: progress.add);

      expect(target.received, bytes);
      expect(
        [for (final w in target.writes) w.$1],
        [for (var at = 0; at < bytes.length; at += 64 * 1024) at],
      );
      expect(progress.last, bytes.length);
      expect(target.closes, 1);
      expect(target.unansweredAtClose, 0);
    });

    test('keeps at most 16 writes waiting for an answer', () async {
      final big = File('${scratch.path}/big.zip')
        ..writeAsBytesSync(List<int>.filled(40 * 64 * 1024, 7));
      final target = _FakeUploadTarget();
      final upload = sftpWriteAndClose(target, big);
      await until(() => target.writes.length >= 16);
      await settle();
      expect(target.writes, hasLength(16));

      target.writes.first.$3.complete();
      await until(() => target.writes.length >= 17);
      await settle();
      expect(target.writes, hasLength(17));
      expect(target.unanswered, 16);

      while (target.writes.length < 40 || target.unanswered > 0) {
        target.answerAll();
        await settle();
      }
      await upload;
      expect(target.received, hasLength(40 * 64 * 1024));
    });

    test('cancelled with writes in flight stops at once, sends nothing more, '
        'and closes only once they are answered', () async {
      final target = _FakeUploadTarget();
      final token = CancelToken();
      final upload = sftpWriteAndClose(target, source, cancelToken: token);
      await until(() => target.writes.length >= 5);
      expect(target.unanswered, greaterThan(0));
      final sent = target.writes.length;

      token.cancel();
      await expectLater(
        upload.timeout(const Duration(seconds: 2)),
        throwsA(isA<TransferCancelledException>()),
      );
      await settle();
      expect(target.writes, hasLength(sent));
      expect(target.closes, 0, reason: 'writes are still in flight');

      target.answerAll();
      await settle();
      expect(target.closes, 1);
      expect(target.unansweredAtClose, 0);
    });

    test('a failed write fails the upload once the others are answered, '
        'and closes the file', () async {
      final target = _FakeUploadTarget();
      final upload = sftpWriteAndClose(target, source);
      await until(() => target.writes.length >= 5);
      target.writes.first.$3.completeError(SftpStatusError(4, 'Failure'));
      await settle();
      expect(target.closes, 0);

      target.answerAll();
      await expectLater(upload, throwsA(isA<SftpStatusError>()));
      await settle();
      expect(target.closes, 1);
      expect(target.unansweredAtClose, 0);
    });

    test('writes failing as the connection closes after a cancel raise no '
        'uncaught error', () async {
      final target = _FakeUploadTarget();
      final token = CancelToken();
      final upload = sftpWriteAndClose(target, source, cancelToken: token);
      await settle();

      token.cancel();
      await expectLater(upload, throwsA(isA<TransferCancelledException>()));
      for (final w in target.writes) {
        w.$3.completeError(SftpAbortError('Connection closed'));
      }
      await settle();
    });
  });
}
