/// Decides which of a transfer's progress reports reach the screen.
///
/// The transports report every chunk they move, hundreds of times a second
/// on a fast link, and each report rebuilt every widget listening to the
/// sync's progress. A few updates a second read the same to a person.
class FtpTransferProgressThrottle {
  FtpTransferProgressThrottle({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// The least time between two reports let through.
  static const Duration interval = Duration(milliseconds: 150);

  final DateTime Function() _now;
  DateTime? _lastAdmitted;

  /// Whether the report of [bytes] out of [total] should be shown. The
  /// first report and the one that completes the transfer always are.
  bool admit(int bytes, int? total) {
    final now = _now();
    final last = _lastAdmitted;
    final completes = total != null && total > 0 && bytes >= total;
    if (last != null && !completes && now.difference(last) < interval) {
      return false;
    }
    _lastAdmitted = now;
    return true;
  }
}
