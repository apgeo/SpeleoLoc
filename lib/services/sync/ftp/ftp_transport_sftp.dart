import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_silence_watch.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/sftp_file_transfer.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key_verifier.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// [IFtpTransport] implementation over SFTP (SSH) using `dartssh2`.
///
/// Password authentication only for now; public-key auth is a sensible
/// follow-up but adds a key-management UI out of scope for Phase A.
///
/// The server's host key is checked by [hostKeyVerifier] during the
/// handshake, before the password is sent. Without that check dartssh2
/// accepts any key, so the verifier is required.
class FtpTransportSftp implements IFtpTransport {
  @override
  final FtpProfile profile;

  final SftpHostKeyVerifier hostKeyVerifier;

  final _log = AppLogger.of('FtpTransportSftp');
  SSHClient? _ssh;
  SftpClient? _sftp;

  /// The connection [connect] is still setting up, so [disconnect] can end
  /// it too.
  SSHClient? _connecting;

  /// Moves on at every [disconnect]. A connect that finds it moved was
  /// given up on: nobody holds this transport for it any more, and a
  /// connection it kept would stay open, held by dartssh2's keep-alive,
  /// until the app ends.
  int _generation = 0;

  /// How long the server may stay silent between the socket opening and
  /// SFTP being ready: handshake, login, subsystem start and the folder
  /// check. dartssh2 sets no limit on any of them, and its own handshake
  /// timer would also run while the user reads a new host key, so the
  /// clock here stops for that question instead.
  final Duration connectTimeout;

  static const Duration defaultConnectTimeout = Duration(seconds: 30);

  FtpTransportSftp(
    this.profile, {
    required this.hostKeyVerifier,
    this.connectTimeout = defaultConnectTimeout,
  });

  @override
  Future<void> connect({required String password}) async {
    if (profile.protocol != FtpProtocol.sftp) {
      throw const FtpTransportException(
        'FtpTransportSftp requires an SFTP profile',
      );
    }
    final generation = _generation;
    SSHClient? client;
    try {
      final socket = await SSHSocket.connect(
        profile.host,
        profile.effectivePort,
        timeout: const Duration(seconds: 30),
      );
      if (generation != _generation) {
        socket.destroy();
        throw const TransferCancelledException();
      }
      final silence = FtpSilenceWatch(connectTimeout);
      final ssh = client = _connecting = SSHClient(
        socket,
        username: profile.username,
        onPasswordRequest: () => password,
        onVerifyHostKey: (type, fingerprint) => silence.stoppedDuring(
          () => hostKeyVerifier.verify(type, fingerprint),
        ),
      );
      final sftp = await silence.race(_openSftp(ssh));
      if (generation != _generation) throw const TransferCancelledException();
      _ssh = ssh;
      _sftp = sftp;
    } catch (e) {
      _closeQuietly(client);
      // Closed under the handshake by [disconnect]: whatever dartssh2 made
      // of that, the caller gave up.
      if (generation != _generation) throw const TransferCancelledException();
      if (e is FtpConnectionLostException) rethrow;
      if (e is SSHAuthFailError) throw FtpAuthException(e.toString());
      final rejection = hostKeyVerifier.rejection;
      if (rejection != null) throw rejection;
      throw FtpTransportException('SFTP connect failed', e);
    } finally {
      if (identical(_connecting, client)) _connecting = null;
    }
  }

  Future<SftpClient> _openSftp(SSHClient ssh) async {
    await ssh.authenticated;
    final sftp = await ssh.sftp();
    // Ensure remote folder exists.
    try {
      await sftp.stat(profile.remoteFolder);
    } on SftpStatusError {
      try {
        await sftp.mkdir(profile.remoteFolder);
      } catch (e) {
        _log.warning('SFTP mkdir failed for ${profile.remoteFolder}: $e');
      }
    }
    return sftp;
  }

  void _closeQuietly(SSHClient? client) {
    try {
      client?.close();
    } catch (e, st) {
      _log.fine('best-effort ssh.close of an unfinished connect failed', e, st);
    }
  }

  @override
  Future<void> disconnect() async {
    _generation++;
    final connecting = _connecting;
    _connecting = null;
    _closeQuietly(connecting);
    final sftp = _sftp;
    final ssh = _ssh;
    _sftp = null;
    _ssh = null;
    try {
      sftp?.close();
    } catch (e, st) {
      _log.fine('best-effort sftp.close failed', e, st);
    }
    try {
      ssh?.close();
    } catch (e, st) {
      _log.fine('best-effort ssh.close failed', e, st);
    }
  }

  @override
  Future<void> verifyReadWriteAccess() async {
    final sftp = _requireConnected();
    final probeName =
        'speleo_loc_probe_${DateTime.now().millisecondsSinceEpoch}.tmp';
    final remotePath = _joinRemote(probeName);
    final handle = await sftp.open(
      remotePath,
      mode:
          SftpFileOpenMode.create |
          SftpFileOpenMode.write |
          SftpFileOpenMode.truncate,
    );
    try {
      await handle.writeBytes(makeProbeBytes());
    } finally {
      await handle.close();
    }
    try {
      await sftp.remove(remotePath);
    } catch (e) {
      _log.warning('SFTP probe cleanup failed for $remotePath: $e');
    }
  }

  @override
  Future<List<RemoteFileEntry>> listFolder({void Function()? onAlive}) async {
    final sftp = _requireConnected();
    try {
      final names = <SftpName>[];
      await for (final batch in sftp.readdir(profile.remoteFolder)) {
        names.addAll(batch);
        onAlive?.call();
      }
      return names
          .where((n) => n.filename != '.' && n.filename != '..')
          // Exclude directories when attrs expose the type (size-only is fine
          // — directories commonly report null size, which is still acceptable
          // for filename-based filtering done upstream).
          .map(
            (n) => RemoteFileEntry(
              name: n.filename,
              size: n.attr.size ?? 0,
              modifiedAt: n.attr.modifyTime != null
                  ? DateTime.fromMillisecondsSinceEpoch(
                      n.attr.modifyTime! * 1000,
                      isUtc: true,
                    )
                  : null,
            ),
          )
          .toList();
    } catch (e) {
      throw FtpTransportException('SFTP list failed', e);
    }
  }

  @override
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final sftp = _requireConnected();
    cancelToken?.throwIfCancelled();
    final total = await localFile.length();
    final remotePath = _joinRemote(remoteName);
    final handle = await sftp.open(
      remotePath,
      mode:
          SftpFileOpenMode.create |
          SftpFileOpenMode.write |
          SftpFileOpenMode.truncate,
    );
    try {
      await sftpWriteAndClose(
        handle,
        localFile,
        onProgress: (bytes) => onProgress?.call(bytes, total),
        cancelToken: cancelToken,
      );
    } on TransferCancelledException {
      rethrow;
    } catch (e) {
      cancelToken?.throwIfCancelled();
      throw FtpTransportException('SFTP upload failed', e);
    }
  }

  @override
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final sftp = _requireConnected();
    cancelToken?.throwIfCancelled();
    final remotePath = _joinRemote(remoteName);
    int? total;
    try {
      total = (await sftp.stat(remotePath)).size;
    } catch (e, st) {
      _log.fine('best-effort sftp.stat failed for $remotePath', e, st);
    }
    final SftpFile file;
    try {
      file = await sftp.open(remotePath, mode: SftpFileOpenMode.read);
    } catch (e) {
      throw FtpTransportException('SFTP download failed', e);
    }
    final sink = localFile.openWrite();
    var complete = false;
    try {
      await sftpReadInto(
        file,
        sink,
        onProgress: (bytesRead) {
          if (cancelToken?.cancelled ?? false) return;
          if (onProgress != null) {
            onProgress(bytesRead, total);
          }
        },
        cancelToken: cancelToken,
      );
      complete = true;
      cancelToken?.throwIfCancelled();
    } on TransferCancelledException {
      rethrow;
    } catch (e) {
      throw FtpTransportException('SFTP download failed', e);
    } finally {
      await sink.close();
      if (complete) {
        await file.close();
      } else {
        // The server answers the close only after the reads still in
        // flight, and on a dead link not at all.
        unawaited(
          file.close().catchError(
            (Object e, StackTrace st) =>
                _log.fine('SFTP close after a stopped download failed', e, st),
          ),
        );
      }
    }
  }

  @override
  Future<void> rename(String fromName, String toName) async {
    final sftp = _requireConnected();
    try {
      await sftp.rename(_joinRemote(fromName), _joinRemote(toName));
    } catch (e) {
      throw FtpTransportException('SFTP rename failed', e);
    }
  }

  @override
  Future<void> deleteFile(String remoteName) async {
    final sftp = _requireConnected();
    try {
      await sftp.remove(_joinRemote(remoteName));
    } catch (e) {
      throw FtpTransportException('SFTP delete failed', e);
    }
  }

  // ---- internal helpers ----

  SftpClient _requireConnected() {
    final s = _sftp;
    if (s == null) {
      throw const FtpTransportException('SFTP transport not connected');
    }
    return s;
  }

  String _joinRemote(String name) {
    final folder = profile.remoteFolder.endsWith('/')
        ? profile.remoteFolder
        : '${profile.remoteFolder}/';
    return p.posix.join(folder, name);
  }
}
