import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport_guard.dart';

const _profile = FtpProfile(
  profileUuid: 'guard-uuid',
  displayName: 'Invented server',
  protocol: FtpProtocol.ftp,
  host: 'ftp.example.test',
  port: 21,
  username: 'caver',
  remoteFolder: '/',
);

/// A transport whose steps run [step] and otherwise never finish, as on a
/// link that went silent.
class _ScriptedTransport implements IFtpTransport {
  _ScriptedTransport([this.profile = _profile]);

  Future<void> Function(TransferProgressCallback? onProgress)? step;
  int disconnects = 0;

  Future<void> _run(TransferProgressCallback? onProgress) =>
      step?.call(onProgress) ?? Completer<void>().future;

  @override
  final FtpProfile profile;

  @override
  Future<void> connect({required String password}) => _run(null);

  @override
  Future<void> disconnect() async => disconnects++;

  @override
  Future<void> verifyReadWriteAccess() => _run(null);

  @override
  Future<List<RemoteFileEntry>> listFolder({void Function()? onAlive}) async {
    await _run(onAlive == null ? null : (_, _) => onAlive());
    return const [];
  }

  @override
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) => _run(onProgress);

  @override
  Future<void> rename(String fromName, String toName) => _run(null);

  @override
  Future<void> deleteFile(String remoteName) => _run(null);

  @override
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) => _run(onProgress);
}

void main() {
  const limit = Duration(milliseconds: 150);
  final file = File('${Directory.systemTemp.path}/never_written.zip');

  late _ScriptedTransport inner;
  late CancelToken token;
  late FtpTransportGuard guard;

  setUp(() {
    inner = _ScriptedTransport();
    token = CancelToken();
    guard = FtpTransportGuard(inner, cancelToken: token, silenceLimit: limit);
  });

  test('cancel gives up a connect that never finishes and drops the '
      'connection', () async {
    final connecting = guard.connect(password: 'invented');
    await Future<void>.delayed(limit * 2);
    token.cancel();

    await expectLater(
      connecting.timeout(const Duration(seconds: 2)),
      throwsA(isA<TransferCancelledException>()),
    );
    expect(inner.disconnects, 1);
  });

  test('a connect is not timed here: the transports bound it, and a person '
      'may be reading a host key', () async {
    var connected = false;
    inner.step = (_) async {
      await Future<void>.delayed(limit * 3);
      connected = true;
    };

    await guard.connect(password: 'invented');

    expect(connected, isTrue);
    expect(inner.disconnects, 0);
  });

  test('a download with no sign of life fails as a lost connection and '
      'drops the connection', () async {
    await expectLater(
      guard.downloadFile('a.zip', file).timeout(const Duration(seconds: 2)),
      throwsA(
        isA<FtpConnectionLostException>().having(
          (e) => e.silence,
          'silence',
          limit,
        ),
      ),
    );
    expect(inner.disconnects, 1);
  });

  test('a download that keeps reporting progress outlives the limit', () async {
    final reported = <int>[];
    inner.step = (onProgress) async {
      for (var i = 1; i <= 6; i++) {
        await Future<void>.delayed(limit ~/ 3);
        onProgress?.call(i, 6);
      }
    };

    await guard.downloadFile(
      'a.zip',
      file,
      onProgress: (bytes, _) => reported.add(bytes),
    );

    expect(reported, [1, 2, 3, 4, 5, 6]);
    expect(inner.disconnects, 0);
  });

  test('an upload stalled after some progress fails as a lost '
      'connection', () async {
    inner.step = (onProgress) async {
      onProgress?.call(1, 10);
      await Completer<void>().future;
    };

    await expectLater(
      guard.uploadFile(file, 'a.zip.part').timeout(const Duration(seconds: 2)),
      throwsA(isA<FtpConnectionLostException>()),
    );
  });

  test('a listing that never answers fails as a lost connection', () async {
    await expectLater(
      guard.listFolder().timeout(const Duration(seconds: 2)),
      throwsA(isA<FtpConnectionLostException>()),
    );
  });

  test('an SFTP listing that keeps arriving in parts outlives the '
      'limit', () async {
    inner = _ScriptedTransport(_profile.copyWith(protocol: FtpProtocol.sftp));
    guard = FtpTransportGuard(inner, cancelToken: token, silenceLimit: limit);
    var parts = 0;
    inner.step = (onPart) async {
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(limit ~/ 3);
        onPart?.call(i, null);
      }
    };

    await guard.listFolder(onAlive: () => parts++);

    expect(parts, 6);
    expect(inner.disconnects, 0);
  });

  test('an SFTP listing whose parts stop fails as a lost connection', () async {
    inner = _ScriptedTransport(_profile.copyWith(protocol: FtpProtocol.sftp));
    guard = FtpTransportGuard(inner, cancelToken: token, silenceLimit: limit);
    inner.step = (onPart) async {
      onPart?.call(0, null);
      await Completer<void>().future;
    };

    await expectLater(
      guard.listFolder().timeout(limit * 3),
      throwsA(
        isA<FtpConnectionLostException>().having(
          (e) => e.silence,
          'silence',
          limit,
        ),
      ),
    );
  });

  test('a plain FTP listing, which shows no parts, may take longer than '
      'the limit', () async {
    inner.step = (_) => Future<void>.delayed(limit * 3);

    await guard.listFolder();

    expect(inner.disconnects, 0);
  });

  test('a step settling after it was given up reports nothing', () async {
    final late = Completer<void>();
    inner.step = (_) => late.future;
    final listing = guard.listFolder();
    token.cancel();
    await expectLater(listing, throwsA(isA<TransferCancelledException>()));

    late.completeError(const FtpTransportException('socket closed'));
    await Future<void>.delayed(Duration.zero);
  });

  test('a step started after cancel fails at once', () async {
    token.cancel();
    inner.step = (_) async {};

    await expectLater(
      guard.deleteFile('a.zip'),
      throwsA(isA<TransferCancelledException>()),
    );
  });
}
