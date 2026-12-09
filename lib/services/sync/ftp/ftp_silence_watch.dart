import 'dart:async';

import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';

/// Gives up on a server that has gone silent: [expired] completes once
/// [limit] passes without a [beat].
///
/// A link that drops part-way rarely says so. Neither the SSH nor the FTP
/// library notices a peer that stops answering, so without this a transfer
/// or a handshake waits forever.
class FtpSilenceWatch {
  FtpSilenceWatch(this.limit) {
    beat();
  }

  final Duration limit;

  final Completer<void> _expired = Completer<void>();
  Timer? _timer;
  bool _stopped = false;

  /// Completes when [limit] has passed since the last [beat]. Never completes
  /// once [stop] was called first.
  Future<void> get expired => _expired.future;

  bool get hasExpired => _expired.isCompleted;

  /// Something arrived: the silence starts again from now.
  void beat() {
    if (_stopped || _expired.isCompleted) return;
    _timer?.cancel();
    _timer = Timer(limit, () {
      if (!_stopped && !_expired.isCompleted) _expired.complete();
    });
  }

  /// Runs [wait] with the clock stopped, then restarts it. For a wait that
  /// is not the server's: a person deciding whether to trust a host key.
  Future<T> stoppedDuring<T>(Future<T> Function() wait) async {
    _timer?.cancel();
    _timer = null;
    try {
      return await wait();
    } finally {
      beat();
    }
  }

  /// The watched work is over; [expired] will not complete any more.
  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
  }

  /// [work], or [FtpConnectionLostException] if the silence outlasts it.
  /// Stops the watch when [work] settles.
  Future<T> race<T>(Future<T> work) {
    final lost = expired.then<T>(
      (_) => throw FtpConnectionLostException(limit),
    );
    return Future.any([work, lost]).whenComplete(stop);
  }
}
