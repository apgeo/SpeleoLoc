import 'dart:async';
import 'dart:isolate';

/// Keeps something of type [S] on a worker isolate, such as an open SQLite
/// file, and runs jobs on it there, one after another.
///
/// A job is sent to the worker with everything it refers to, so write it in
/// a function that has nothing else in scope.
class IsolateWorker<S> {
  IsolateWorker._(this._jobs, this._replies);

  final SendPort _jobs;
  final ReceivePort _replies;
  final _pending = <int, Completer<Object?>>{};
  int _nextId = 0;
  Future<void>? _closing;

  bool get isClosed => _closing != null;

  /// Throws what [open] throws.
  static Future<IsolateWorker<S>> start<S>(
    S Function() open,
    void Function(S state) close, {
    required String name,
  }) async {
    final replies = ReceivePort();
    final ready = Completer<SendPort>();
    late final IsolateWorker<S> worker;
    replies.listen((message) {
      switch (message) {
        case final SendPort jobs:
          ready.complete(jobs);
        case (final int id, final Object? value):
          worker._pending.remove(id)?.complete(value);
        case (final int id, final Object error, final StackTrace stack):
          if (id == _opening) {
            ready.completeError(error, stack);
          } else {
            worker._pending.remove(id)?.completeError(error, stack);
          }
      }
    });
    try {
      await Isolate.spawn(_work<S>, (
        replies.sendPort,
        open,
        close,
      ), debugName: name);
      return worker = IsolateWorker._(await ready.future, replies);
    } catch (_) {
      replies.close();
      rethrow;
    }
  }

  /// Fails with what [job] throws. Throws a [StateError] once closed.
  Future<R> run<R>(R Function(S state) job) async {
    if (isClosed) throw StateError('the worker is closed');
    return await _send(job) as R;
  }

  /// Completes once the jobs sent before are done and the state is closed.
  Future<void> close() => _closing ??= _send(null).whenComplete(_replies.close);

  Future<Object?> _send(Object? Function(S state)? job) {
    final id = _nextId++;
    // Sent first: a job that cannot be sent leaves nothing waiting.
    _jobs.send((id, job));
    return (_pending[id] = Completer<Object?>()).future;
  }

  static const int _opening = -1;

  static Future<void> _work<S>(
    (SendPort, S Function(), void Function(S)) start,
  ) async {
    final (replies, open, close) = start;
    final S state;
    try {
      state = open();
    } catch (e, stack) {
      replies.send((_opening, e, stack));
      return;
    }
    final jobs = ReceivePort();
    replies.send(jobs.sendPort);
    await for (final message in jobs) {
      final (id, job) = message as (int, Object? Function(S)?);
      try {
        if (job == null) {
          jobs.close();
          close(state);
        }
        replies.send((id, job?.call(state)));
      } catch (e, stack) {
        replies.send((id, e, stack));
      }
    }
  }
}
