import 'dart:async';

/// Runs one async action at a time and folds the requests that arrive while
/// it runs into a single follow-up run, so a burst of N requests costs at
/// most two runs rather than N overlapping ones that could finish out of
/// order.
///
/// Every request's future completes once a run that started after the
/// request has finished, so a caller that awaits it sees state at least as
/// new as the moment it asked.
class CoalescingRunner {
  CoalescingRunner(this._action);

  final Future<void> Function() _action;
  bool _running = false;
  Completer<void>? _followUp;

  bool get busy => _running;

  Future<void> request() {
    if (_running) return (_followUp ??= Completer<void>()).future;
    return _run();
  }

  Future<void> _run() async {
    _running = true;
    try {
      await _action();
    } finally {
      _running = false;
      final followUp = _followUp;
      _followUp = null;
      if (followUp != null) followUp.complete(_run());
    }
  }
}
