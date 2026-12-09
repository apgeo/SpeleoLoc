/// Runs async actions one after another, in the order they were added: an
/// action added while another runs waits for it instead of being dropped
/// (compare `OneAtATime`).
///
/// A failing action does not stop the ones queued behind it.
class SerialQueue {
  Future<void> _tail = Future<void>.value();

  /// Completes, or fails, with [action] once it has run.
  Future<void> add(Future<void> Function() action) {
    final run = _tail.then((_) => action());
    _tail = run.catchError((Object _) {
      // The caller of [add] receives the failure; the queue only needs to
      // know that the action is over.
    });
    return run;
  }
}
