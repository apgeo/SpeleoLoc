import 'dart:async';
import 'dart:io';

import 'package:ftpconnect/ftpconnect.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// [IFtpTransport] over plain FTP using the `ftpconnect` package.
///
/// `ftpconnect`'s upload/download APIs already take a progress callback; we
/// wrap them so the sync engine can speak a transport-agnostic progress
/// vocabulary. Pause semantics: the transport cannot actually pause an
/// in-flight FTP transfer — per the design decision (pause = cancel current
/// step, keep progress state; resume restarts the step), pause is mapped to
/// cancel at the transport layer and the engine restarts the step on resume.
class FtpTransportFtp implements IFtpTransport {
  @override
  final FtpProfile profile;

  final _log = AppLogger.of('FtpTransportFtp');
  FTPConnect? _client;

  /// Moves on at every [disconnect]. A connect that finds it moved was
  /// given up on and closes what it opened instead of keeping it.
  int _generation = 0;

  FtpTransportFtp(this.profile);

  @override
  Future<void> connect({required String password}) async {
    switch (profile.protocol) {
      case FtpProtocol.ftp:
        break;
      // ftpconnect accepts any server certificate (it passes
      // `onBadCertificate: (_) => true`) with no option to change that, so
      // the password would go to whoever answers. Refuse before dialling.
      case FtpProtocol.ftps:
        throw const FtpsUnsupportedException();
      case FtpProtocol.sftp:
        throw const FtpTransportException(
          'SFTP profiles must use FtpTransportSftp, not FtpTransportFtp',
        );
    }
    final client = FTPConnect(
      profile.host,
      port: profile.effectivePort,
      user: profile.username,
      pass: password,
      securityType: SecurityType.ftp,
      timeout: 30,
    );
    if (profile.passiveMode) {
      client.transferMode = TransferMode.passive;
    } else {
      client.transferMode = TransferMode.active;
    }
    final generation = _generation;
    // ftpconnect's connect cannot be interrupted, so a [disconnect] while
    // it runs is seen only between its steps.
    void stillWanted() {
      if (generation != _generation) throw const TransferCancelledException();
    }

    try {
      final ok = await client.connect();
      stillWanted();
      if (!ok) {
        throw const FtpAuthException('FTP server rejected the connection');
      }
      await client.setTransferType(TransferType.binary);
      stillWanted();
      // Navigate to remote folder; create if missing.
      await client.createFolderIfNotExist(profile.remoteFolder);
      stillWanted();
      await client.changeDirectory(profile.remoteFolder);
      stillWanted();
      _client = client;
    } catch (e) {
      // Nothing holds a connection that did not get this far; left open it
      // would count against the server's limit until its idle timeout.
      _closeUnfinished(client);
      if (generation != _generation) throw const TransferCancelledException();
      // Map known auth-ish phrases.
      final msg = e.toString().toLowerCase();
      if (msg.contains('530') ||
          msg.contains('login') ||
          msg.contains('password')) {
        throw FtpAuthException(e.toString());
      }
      throw FtpTransportException('FTP connect failed', e);
    }
  }

  @override
  Future<void> disconnect() async {
    _generation++;
    final c = _client;
    _client = null;
    if (c == null) return;
    try {
      await c.disconnect();
    } catch (e) {
      _log.warning('FTP disconnect error ignored: $e');
    }
  }

  /// Closes [client] without waiting: on a dead link the answer to QUIT
  /// takes the whole reply timeout. ftpconnect closes the socket after it.
  void _closeUnfinished(FTPConnect client) {
    unawaited(
      client.disconnect().then<void>(
        (_) {},
        onError: (Object e, StackTrace st) =>
            _log.fine('closing an unfinished connect failed', e, st),
      ),
    );
  }

  @override
  Future<void> verifyReadWriteAccess() async {
    _requireConnected();
    final probeName =
        'speleo_loc_probe_'
        '${DateTime.now().millisecondsSinceEpoch}.tmp';
    final tmpDir = Directory.systemTemp;
    final localProbe = File(p.join(tmpDir.path, probeName))
      ..writeAsBytesSync(makeProbeBytes());
    try {
      final uploaded = await _client!.uploadFile(
        localProbe,
        sRemoteName: probeName,
      );
      if (!uploaded) {
        throw const FtpTransportException('Probe upload returned false');
      }
      try {
        await _client!.deleteFile(probeName);
      } catch (e) {
        _log.warning('Probe cleanup failed (will leave $probeName): $e');
      }
    } finally {
      try {
        if (localProbe.existsSync()) localProbe.deleteSync();
      } catch (e, st) {
        _log.fine(
          'best-effort local probe delete failed: ${localProbe.path}',
          e,
          st,
        );
      }
    }
  }

  // ftpconnect reads the whole listing before it hands anything back, so
  // [onAlive] is never called.
  @override
  Future<List<RemoteFileEntry>> listFolder({void Function()? onAlive}) async {
    _requireConnected();
    try {
      final entries = await _client!.listDirectoryContent();
      return entries
          .where((e) => e.type != FTPEntryType.dir)
          .map(
            (e) => RemoteFileEntry(
              name: e.name,
              size: e.size ?? 0,
              modifiedAt: e.modifyTime,
            ),
          )
          .toList();
    } catch (e) {
      throw FtpTransportException('FTP list failed', e);
    }
  }

  @override
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    _requireConnected();
    cancelToken?.throwIfCancelled();
    final total = await localFile.length();
    try {
      final ok = await _client!.uploadFile(
        localFile,
        sRemoteName: remoteName,
        onProgress: (progressInPercent, totalReceived, fileSize) {
          cancelToken?.throwIfCancelled();
          if (onProgress != null) {
            onProgress(totalReceived, total);
          }
        },
      );
      if (!ok) {
        throw const FtpTransportException('FTP upload returned false');
      }
    } on TransferCancelledException {
      rethrow;
    } catch (e) {
      throw FtpTransportException('FTP upload failed', e);
    }
  }

  @override
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    _requireConnected();
    cancelToken?.throwIfCancelled();
    int? total;
    try {
      total = await _client!.sizeFile(remoteName);
    } catch (e, st) {
      _log.fine('best-effort sizeFile failed for $remoteName', e, st);
      total = null;
    }
    final stopped = Completer<bool>();
    try {
      final download = _client!.downloadFile(
        remoteName,
        localFile,
        // Throwing from here does not stop ftpconnect: the error escapes its
        // socket listener as an uncaught error, once per chunk, while the
        // download goes on. Closing the connection is what ends it.
        onProgress: (progressInPercent, totalReceived, fileSize) {
          if (cancelToken?.cancelled ?? false) {
            if (!stopped.isCompleted) {
              stopped.complete(false);
              unawaited(disconnect());
            }
            return;
          }
          if (onProgress != null) {
            onProgress(totalReceived, total);
          }
        },
      );
      // ftpconnect reads the transfer's closing reply on the connection the
      // goodbye also reads from; when the goodbye takes it, the download waits
      // out the whole reply timeout. Once cancelled, its outcome is moot.
      final ok = await Future.any([download, stopped.future]);
      cancelToken?.throwIfCancelled();
      if (!ok) {
        throw const FtpTransportException('FTP download returned false');
      }
    } on TransferCancelledException {
      rethrow;
    } catch (e) {
      // The connection closed under a cancelled download.
      cancelToken?.throwIfCancelled();
      throw FtpTransportException('FTP download failed', e);
    }
  }

  @override
  Future<void> rename(String fromName, String toName) async {
    _requireConnected();
    try {
      if (!await _client!.rename(fromName, toName)) {
        throw const FtpTransportException('FTP rename returned false');
      }
    } on FtpTransportException {
      rethrow;
    } catch (e) {
      throw FtpTransportException('FTP rename failed', e);
    }
  }

  @override
  Future<void> deleteFile(String remoteName) async {
    _requireConnected();
    try {
      if (!await _client!.deleteFile(remoteName)) {
        throw const FtpTransportException('FTP delete returned false');
      }
    } on FtpTransportException {
      rethrow;
    } catch (e) {
      throw FtpTransportException('FTP delete failed', e);
    }
  }

  void _requireConnected() {
    if (_client == null) {
      throw const FtpTransportException('FTP transport not connected');
    }
  }
}
