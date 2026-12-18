import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_host_key_store.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport_factory.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport_guard.dart';

/// FTPS is refused before a socket is opened: ftpconnect cannot check the
/// server's certificate, so the password must never be sent over it.
void main() {
  late ServerSocket server;
  late List<Socket> accepted;

  setUp(() async {
    accepted = <Socket>[];
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    // Answers like a server turning clients away, so a client that does
    // dial gives up at once instead of waiting for its timeout.
    server.listen((s) {
      accepted.add(s);
      s.write('421 Service not available\r\n');
      s.close().ignore();
    });
  });
  tearDown(() => server.close());

  FtpProfile profileFor(FtpProtocol protocol) => FtpProfile(
    profileUuid: 'ftps-uuid',
    displayName: 'Old FTPS',
    protocol: protocol,
    host: InternetAddress.loopbackIPv4.address,
    port: server.port,
    username: 'caver',
    remoteFolder: '/',
  );

  test('an FTPS profile is refused without opening a connection', () async {
    final transport = ftpTransportBuilder(hostKeys: FtpHostKeyStore())(
      profileFor(FtpProtocol.ftps),
    );

    await expectLater(
      transport.connect(password: 'secret').timeout(const Duration(seconds: 5)),
      throwsA(isA<FtpsUnsupportedException>()),
    );
    await transport.disconnect();
    // Give a connection attempt, had one been made, time to be accepted.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(accepted, isEmpty);
  });

  test('a plain FTP profile still dials the server', () async {
    final transport = ftpTransportBuilder(hostKeys: FtpHostKeyStore())(
      profileFor(FtpProtocol.ftp),
    );

    await expectLater(
      transport
          .connect(password: 'secret')
          .timeout(const Duration(seconds: 10)),
      throwsA(isNot(isA<FtpsUnsupportedException>())),
    );
    await transport.disconnect();
    expect(accepted, isNotEmpty);
  });

  group('a download', () {
    late _FakeFtpServer ftp;
    late Directory scratch;

    setUp(() async {
      ftp = await _FakeFtpServer.start();
      scratch = await Directory.systemTemp.createTemp('ftp_transport_test_');
    });
    tearDown(() async {
      await ftp.close();
      await scratch.delete(recursive: true);
    });

    Future<IFtpTransport> connected() async {
      final transport = ftpTransportBuilder(hostKeys: FtpHostKeyStore())(
        FtpProfile(
          profileUuid: 'ftp-uuid',
          displayName: 'Invented FTP',
          protocol: FtpProtocol.ftp,
          host: InternetAddress.loopbackIPv4.address,
          port: ftp.port,
          username: 'caver',
          remoteFolder: '/',
        ),
      );
      await transport.connect(password: 'invented');
      return transport;
    }

    test('arrives whole', () async {
      final transport = await connected();
      final local = File('${scratch.path}/a.zip');

      await transport.downloadFile('a.zip', local);

      expect(await local.readAsBytes(), ftp.payload);
      await transport.disconnect();
    });

    // ftpconnect hides the data connection, so the bytes already on their
    // way still arrive; the download must still stop reporting and say it
    // was cancelled, without an uncaught error per chunk.
    test('cancelled part-way asks the server to close, reports nothing '
        'more, and raises no stray errors', () async {
      final transport = await connected();
      final token = CancelToken();
      var progressAfterCancel = 0;

      final download = transport.downloadFile(
        'a.zip',
        File('${scratch.path}/a.zip'),
        onProgress: (bytes, _) {
          if (token.cancelled) progressAfterCancel++;
          token.cancel();
        },
        cancelToken: token,
      );

      await expectLater(
        download.timeout(const Duration(seconds: 5)),
        throwsA(isA<TransferCancelledException>()),
      );
      await ftp.quitAsked.future.timeout(const Duration(seconds: 10));
      // The chunks already sent still arrive after the cancel; any report
      // or stray error they caused would show by the end of the transfer.
      await ftp.transferEnded.future.timeout(const Duration(seconds: 10));
      await pumpEventQueue();
      expect(progressAfterCancel, 0);
      await transport.disconnect();
    });
  });

  group('a connect', () {
    late _FakeFtpServer ftp;

    setUp(() async => ftp = await _FakeFtpServer.start());
    tearDown(() => ftp.close());

    // The guard gives the caller back at once; the login it gave up on
    // still finishes later, on a transport nobody holds any more.
    test('cancelled while the server is still signing in closes the session '
        'once the sign-in completes', () async {
      final login = ftp.holdLogin = Completer<void>();
      final token = CancelToken();
      final transport = FtpTransportGuard(
        ftpTransportBuilder(hostKeys: FtpHostKeyStore())(
          FtpProfile(
            profileUuid: 'ftp-uuid',
            displayName: 'Invented FTP',
            protocol: FtpProtocol.ftp,
            host: InternetAddress.loopbackIPv4.address,
            port: ftp.port,
            username: 'caver',
            remoteFolder: '/',
          ),
        ),
        cancelToken: token,
      );

      final connecting = transport.connect(password: 'invented');
      await ftp.loginAsked.future.timeout(const Duration(seconds: 10));
      token.cancel();
      await expectLater(
        connecting.timeout(const Duration(seconds: 2)),
        throwsA(isA<TransferCancelledException>()),
      );

      login.complete();
      await ftp.sessionGone.future.timeout(const Duration(seconds: 10));
    });
  });
}

/// Just enough of an FTP server on the loopback interface to sign in and
/// serve one file slowly, in [chunkCount] chunks, over a passive data
/// connection, dropped when the control connection closes.
class _FakeFtpServer {
  _FakeFtpServer._(this._control);

  static Future<_FakeFtpServer> start() async {
    final server = _FakeFtpServer._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    server._control.listen(server._serve);
    return server;
  }

  final ServerSocket _control;
  ServerSocket? _passive;
  Socket? _data;
  bool _controlGone = false;
  bool _quitReceived = false;

  /// Completes when the client says goodbye.
  final Completer<void> quitAsked = Completer<void>();

  /// Completes once the last chunk has gone out or the transfer was cut.
  final Completer<void> transferEnded = Completer<void>();

  /// When set, the answer to the password waits for it.
  Completer<void>? holdLogin;
  final Completer<void> loginAsked = Completer<void>();

  /// Completes when a client's control connection closes.
  final Completer<void> sessionGone = Completer<void>();

  static const int chunkSize = 4096;
  // Enough chunks that a cancelled transfer goes on well past the client's
  // goodbye, so the goodbye reads the transfer's last reply before the
  // download can.
  static const int chunkCount = 48;
  final List<int> payload = List<int>.generate(
    chunkSize * chunkCount,
    (i) => i % 251,
  );

  int get port => _control.port;

  void _serve(Socket control) {
    control.write('220 Invented FTP server\r\n');
    utf8.decoder
        .bind(control)
        .transform(const LineSplitter())
        .listen(
          (line) => _answer(control, line),
          onDone: () => _gone(control),
          onError: (Object _) => _gone(control),
        );
  }

  void _gone(Socket control) {
    _controlGone = true;
    if (!sessionGone.isCompleted) sessionGone.complete();
    _data?.destroy();
    control.destroy();
  }

  Future<void> _answer(Socket control, String line) async {
    switch (line.split(' ').first.toUpperCase()) {
      case 'USER':
        control.write('331 Password required\r\n');
      case 'PASS':
        if (!loginAsked.isCompleted) loginAsked.complete();
        await holdLogin?.future;
        control.write('230 Logged in\r\n');
      case 'TYPE':
        control.write('200 Type set\r\n');
      case 'CWD':
        control.write('250 Directory changed\r\n');
      case 'SIZE':
        control.write('213 ${payload.length}\r\n');
      case 'PASV':
        final passive = _passive = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final p = passive.port;
        control.write(
          '227 Entering Passive Mode (127,0,0,1,${p >> 8},${p & 255})\r\n',
        );
      case 'RETR':
        control.write('150 Opening data connection\r\n');
        unawaited(_send(control));
      case 'QUIT':
        _quitReceived = true;
        if (!quitAsked.isCompleted) quitAsked.complete();
        control.write('221 Bye\r\n');
        await control.close();
      default:
        control.write('502 Not implemented\r\n');
    }
  }

  Future<void> _send(Socket control) async {
    final data = _data = await _passive!.first;
    try {
      for (var i = 0; i < chunkCount && !_controlGone; i++) {
        data.add(payload.sublist(i * chunkSize, (i + 1) * chunkSize));
        await data.flush();
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      await data.close();
    } finally {
      if (!transferEnded.isCompleted) transferEnded.complete();
    }
    if (_controlGone || _quitReceived) return;
    control.write('226 Transfer complete\r\n');
  }

  Future<void> close() async {
    _data?.destroy();
    await _passive?.close();
    await _control.close();
  }
}
