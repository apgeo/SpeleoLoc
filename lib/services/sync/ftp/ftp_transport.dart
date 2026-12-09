import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key.dart';

/// Minimal remote-entry description for listing archive folders.
class RemoteFileEntry {
  final String name;
  final int size;
  final DateTime? modifiedAt;

  const RemoteFileEntry({
    required this.name,
    required this.size,
    this.modifiedAt,
  });
}

/// Byte-progress callback for up/down transfers. [bytesTransferred] is
/// cumulative, [totalBytes] is the file size when known (otherwise null for
/// streaming sources).
typedef TransferProgressCallback =
    void Function(int bytesTransferred, int? totalBytes);

/// Transport-agnostic interface over an archive-exchange backend.
///
/// The sync engine speaks only this interface. Adding a new transport
/// (HTTPS, WebDAV, …) is just another implementation — the sync engine, the
/// archive format, and conflict resolution are unaffected.
abstract class IFtpTransport {
  FtpProfile get profile;

  /// Establish a connection using [password] for authentication. Implementations
  /// MUST NOT retain the password beyond the lifetime of the connection.
  Future<void> connect({required String password});

  /// Release the underlying connection. Safe to call after a failed connect.
  Future<void> disconnect();

  /// Verifies [profile.remoteFolder] is reachable and writable. Used by the
  /// "Test connection" button. Creates a tiny file, reads it back, deletes it.
  /// Throws on any failure so the caller can surface the message.
  Future<void> verifyReadWriteAccess();

  /// Lists files in [profile.remoteFolder]. Returned entries are NOT guaranteed
  /// to be sorted; callers should sort by filename-embedded timestamp.
  ///
  /// [onAlive] is called each time a part of the listing arrives, by a
  /// transport that can see the parts; a long listing over a slow link is
  /// then told apart from a dead one.
  Future<List<RemoteFileEntry>> listFolder({void Function()? onAlive});

  /// Uploads [localFile] to [profile.remoteFolder] with the given [remoteName].
  ///
  /// [onProgress] is invoked with (bytesTransferred, totalBytes) as the upload
  /// proceeds. [cancelToken] is polled periodically; when [CancelToken.cancelled]
  /// flips to true, the upload aborts as soon as possible and throws
  /// [TransferCancelledException].
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  });

  /// Renames [fromName] to [toName] inside [profile.remoteFolder]. Used to
  /// publish an upload only once it is complete.
  Future<void> rename(String fromName, String toName);

  /// Deletes [remoteName] from [profile.remoteFolder].
  Future<void> deleteFile(String remoteName);

  /// Downloads [remoteName] from [profile.remoteFolder] into [localFile],
  /// with the same progress/cancel semantics as [uploadFile].
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  });
}

/// Flag passed through the transport to let long-running transfers abort
/// cooperatively. A single token may be checked across multiple steps.
class CancelToken {
  bool _cancelled = false;
  bool _paused = false;
  Completer<void>? _whenCancelled;

  bool get cancelled => _cancelled;
  bool get paused => _paused;

  /// Completes on [cancel], for waits that cannot poll [cancelled]: a
  /// transfer on a dead link reports no progress to poll it from.
  Future<void> get whenCancelled {
    final done = _whenCancelled ??= Completer<void>();
    if (_cancelled && !done.isCompleted) done.complete();
    return done.future;
  }

  void cancel() {
    _cancelled = true;
    final done = _whenCancelled;
    if (done != null && !done.isCompleted) done.complete();
  }

  void pause() => _paused = true;
  void resume() => _paused = false;

  /// Utility used inside tight transfer loops.
  void throwIfCancelled() {
    if (_cancelled) {
      throw const TransferCancelledException();
    }
  }
}

class TransferCancelledException implements Exception {
  final String message;
  const TransferCancelledException([this.message = 'Transfer cancelled']);
  @override
  String toString() => 'TransferCancelledException: $message';
}

/// Thrown by transports when the remote rejects credentials.
class FtpAuthException implements Exception {
  final String message;
  const FtpAuthException(this.message);
  @override
  String toString() => 'FtpAuthException: $message';
}

/// Thrown when a transport-level IO error occurs (network, socket, etc.).
class FtpTransportException implements Exception {
  final String message;
  final Object? cause;
  const FtpTransportException(this.message, [this.cause]);
  @override
  String toString() =>
      'FtpTransportException: $message'
      '${cause != null ? ' (cause: $cause)' : ''}';
}

/// Thrown when nothing came from the server for [silence]: the link dropped
/// or the server stopped answering, and the connection was given up.
class FtpConnectionLostException extends FtpTransportException {
  final Duration silence;
  FtpConnectionLostException(this.silence)
    : super(
        'Nothing came from the server for ${silence.inSeconds} s; '
        'the connection was given up',
      );

  @override
  String toString() => 'FtpConnectionLostException: $message';
}

/// Thrown for a profile stored with [FtpProtocol.ftps], before any socket is
/// opened. The FTP library accepts every server certificate and offers no way
/// to check it, so FTPS would send the password to whoever answers.
class FtpsUnsupportedException implements Exception {
  const FtpsUnsupportedException();

  String get message =>
      'FTPS is no longer supported: the server certificate cannot be '
      'checked. Switch the profile to SFTP in Settings > FTP / SFTP sync.';

  @override
  String toString() => 'FtpsUnsupportedException: $message';
}

/// Thrown when an SFTP server presents a host key other than the one the
/// profile trusts. The connection is refused before the password is sent.
class FtpHostKeyMismatchException implements Exception {
  final SftpHostKey expected;
  final SftpHostKey received;
  const FtpHostKeyMismatchException({
    required this.expected,
    required this.received,
  });

  String get message =>
      'The server at ${received.endpoint} presented host key '
      '${received.display}, but this profile trusts ${expected.display} '
      '(recorded for ${expected.endpoint}). Someone may be impersonating the '
      'server, or its key was replaced. If the server administrator confirms '
      'the new key, open the profile in Settings > FTP / SFTP sync and press '
      'Forget host key.';

  @override
  String toString() => 'FtpHostKeyMismatchException: $message';
}

/// Thrown when the user declines to trust a server's host key on first use.
class FtpHostKeyNotTrustedException implements Exception {
  final SftpHostKey presented;
  const FtpHostKeyNotTrustedException(this.presented);

  String get message =>
      'Host key ${presented.display} of ${presented.endpoint} was not trusted';

  @override
  String toString() => 'FtpHostKeyNotTrustedException: $message';
}

/// Convenience: generate a 16-byte random payload for a write-read-delete
/// probe in [IFtpTransport.verifyReadWriteAccess].
Uint8List makeProbeBytes() {
  final now = DateTime.now().microsecondsSinceEpoch;
  final bytes = Uint8List(16);
  for (var i = 0; i < 8; i++) {
    bytes[i] = (now >> (i * 8)) & 0xff;
  }
  for (var i = 8; i < 16; i++) {
    bytes[i] = (i * 37 + (now & 0xff)) & 0xff;
  }
  return bytes;
}
