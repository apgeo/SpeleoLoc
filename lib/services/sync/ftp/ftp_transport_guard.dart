import 'dart:async';
import 'dart:io';

import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_silence_watch.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Keeps every step of a transport from holding its caller forever, so a
/// sync run always ends and gives its connection back:
///
/// - cancelling [cancelToken] drops the connection and fails the step in
///   flight at once with [TransferCancelledException]. A stalled transfer
///   reports no progress, so a token read only from progress callbacks is
///   never seen;
/// - a step during which nothing comes from the server for [silenceLimit]
///   drops the connection and fails with [FtpConnectionLostException].
///   Each progress report of a transfer counts as a sign of life; any other
///   step gets [silenceLimit] in all.
///
/// [connect] is only made cancellable: the transports bound it themselves,
/// with the clock stopped while the user reads a new host key.
///
/// A step given up on may still settle later against the dropped
/// connection; what it reports then is ignored.
class FtpTransportGuard implements IFtpTransport {
  FtpTransportGuard(
    this._inner, {
    CancelToken? cancelToken,
    this.silenceLimit = defaultSilenceLimit,
  }) : _cancelToken = cancelToken {
    if (cancelToken != null) unawaited(cancelToken.whenCancelled.then(_drop));
  }

  /// Long enough for a mobile link to recover from a short drop-out, short
  /// enough that a caver at the cave entrance is not left waiting.
  static const Duration defaultSilenceLimit = Duration(seconds: 60);

  /// A polite goodbye is not worth waiting for on a dead link: FTP waits up
  /// to its 30 s reply timeout for the answer to QUIT.
  static const Duration _disconnectGrace = Duration(seconds: 5);

  final IFtpTransport _inner;
  final CancelToken? _cancelToken;
  final Duration silenceLimit;

  final _log = AppLogger.of('FtpTransportGuard');

  @override
  FtpProfile get profile => _inner.profile;

  @override
  Future<void> connect({required String password}) =>
      _guard((_) => _inner.connect(password: password), timed: false);

  @override
  Future<void> disconnect() => _inner.disconnect().timeout(
    _disconnectGrace,
    onTimeout: () => _log.fine('disconnect did not finish; left behind'),
  );

  @override
  Future<void> verifyReadWriteAccess() =>
      _guard((_) => _inner.verifyReadWriteAccess());

  @override
  Future<List<RemoteFileEntry>> listFolder() =>
      _guard((_) => _inner.listFolder());

  @override
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) => _guard(
    (alive) => _inner.uploadFile(
      localFile,
      remoteName,
      onProgress: (bytes, total) {
        alive();
        onProgress?.call(bytes, total);
      },
      cancelToken: cancelToken,
    ),
  );

  @override
  Future<void> rename(String fromName, String toName) =>
      _guard((_) => _inner.rename(fromName, toName));

  @override
  Future<void> deleteFile(String remoteName) =>
      _guard((_) => _inner.deleteFile(remoteName));

  @override
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) => _guard(
    (alive) => _inner.downloadFile(
      remoteName,
      localFile,
      onProgress: (bytes, total) {
        alive();
        onProgress?.call(bytes, total);
      },
      cancelToken: cancelToken,
    ),
  );

  Future<T> _guard<T>(
    Future<T> Function(void Function() alive) step, {
    bool timed = true,
  }) {
    final token = _cancelToken;
    if (token != null && token.cancelled) {
      return Future<T>.error(const TransferCancelledException());
    }
    final silence = timed ? FtpSilenceWatch(silenceLimit) : null;
    final work = Future<T>.sync(() => step(() => silence?.beat()));
    return Future.any<T>([
      work,
      if (silence != null)
        silence.expired.then<T>((_) {
          _log.warning('nothing from the server for $silenceLimit');
          _drop();
          throw FtpConnectionLostException(silenceLimit);
        }),
      if (token != null)
        token.whenCancelled.then<T>(
          (_) => throw const TransferCancelledException(),
        ),
    ]).whenComplete(() => silence?.stop());
  }

  void _drop([void _]) {
    unawaited(
      disconnect().catchError(
        (Object e, StackTrace st) =>
            _log.fine('dropping the connection failed', e, st),
      ),
    );
  }
}
