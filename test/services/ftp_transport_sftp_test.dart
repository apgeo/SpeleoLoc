import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_host_key_store.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport_guard.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport_sftp.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key_verifier.dart';

class _MemoryHostKeyStore implements FtpHostKeyStore {
  @override
  Future<SftpHostKey?> read(String profileUuid) async => null;

  @override
  Future<void> write(String profileUuid, SftpHostKey hostKey) async {}

  @override
  Future<void> forget(String profileUuid) async {}
}

/// A server that accepts the connection and then never answers stands for
/// a link that died during the handshake.
void main() {
  late ServerSocket server;
  late List<Socket> accepted;
  late Completer<void> clientLeft;

  setUp(() async {
    accepted = <Socket>[];
    clientLeft = Completer<void>();
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((s) {
      accepted.add(s);
      s.listen(
        (_) {},
        onDone: () {
          if (!clientLeft.isCompleted) clientLeft.complete();
        },
        onError: (Object _) {
          if (!clientLeft.isCompleted) clientLeft.complete();
        },
      );
    });
  });
  tearDown(() async {
    for (final s in accepted) {
      s.destroy();
    }
    await server.close();
  });

  FtpTransportSftp transport({
    Duration connectTimeout = const Duration(milliseconds: 300),
  }) {
    final profile = FtpProfile(
      profileUuid: 'silent-uuid',
      displayName: 'Silent server',
      protocol: FtpProtocol.sftp,
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      username: 'caver',
      remoteFolder: '/',
    );
    return FtpTransportSftp(
      profile,
      hostKeyVerifier: SftpHostKeyVerifier(
        profile: profile,
        store: _MemoryHostKeyStore(),
      ),
      connectTimeout: connectTimeout,
    );
  }

  // The guard gives the caller back at once; the handshake it gave up on
  // would otherwise go on, on a transport nobody holds any more, and a
  // session it completed would be kept alive until the app ends.
  test('cancelled during the handshake closes the socket at once', () async {
    final token = CancelToken();
    final sftp = FtpTransportGuard(
      transport(connectTimeout: const Duration(seconds: 30)),
      cancelToken: token,
    );

    final connecting = sftp.connect(password: 'invented');
    while (accepted.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    token.cancel();

    await expectLater(
      connecting.timeout(const Duration(seconds: 2)),
      throwsA(isA<TransferCancelledException>()),
    );
    await clientLeft.future.timeout(const Duration(seconds: 3));
  });

  test('a connect cut short by disconnect says it was cancelled', () async {
    final sftp = transport(connectTimeout: const Duration(seconds: 30));

    final connecting = sftp.connect(password: 'invented');
    while (accepted.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await sftp.disconnect();

    await expectLater(
      connecting.timeout(const Duration(seconds: 3)),
      throwsA(isA<TransferCancelledException>()),
    );
  });

  test('a handshake that never finishes fails as a lost connection and '
      'closes the socket', () async {
    final sftp = transport();

    await expectLater(
      sftp.connect(password: 'invented').timeout(const Duration(seconds: 10)),
      throwsA(isA<FtpConnectionLostException>()),
    );
    await clientLeft.future.timeout(const Duration(seconds: 5));
    await sftp.disconnect();
  });

  test('so does one that stops after the version line', () async {
    server.close().ignore();
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((s) {
      accepted.add(s);
      s.write('SSH-2.0-InventedServer_1.0\r\n');
      s.listen((_) {}, onError: (Object _) {});
    });
    final sftp = transport();

    await expectLater(
      sftp.connect(password: 'invented').timeout(const Duration(seconds: 10)),
      throwsA(isA<FtpConnectionLostException>()),
    );
    await sftp.disconnect();
  });
}
