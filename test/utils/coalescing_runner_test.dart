import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/coalescing_runner.dart';

/// A list that reloads on every change must not run one reload per change,
/// and must not let an older reload land after a newer one.
void main() {
  test('a burst while a run is going costs one follow-up run', () async {
    final gates = <Completer<void>>[];
    var runs = 0;
    final runner = CoalescingRunner(() {
      runs++;
      final gate = Completer<void>();
      gates.add(gate);
      return gate.future;
    });

    final first = runner.request();
    final burst = [for (var i = 0; i < 20; i++) runner.request()];
    expect(runs, 1);

    gates[0].complete();
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(runs, 2, reason: 'the burst folds into a single follow-up');

    gates[1].complete();
    await Future.wait(burst);
    expect(runs, 2);
    expect(runner.busy, isFalse);
  });

  test('runs never overlap, and the last state read is the newest', () async {
    var source = 0;
    var shown = -1;
    var concurrent = 0;
    var maxConcurrent = 0;
    final rng = [3, 0, 5, 1, 4, 2];
    var call = 0;
    final runner = CoalescingRunner(() async {
      concurrent++;
      maxConcurrent = concurrent > maxConcurrent ? concurrent : maxConcurrent;
      final read = source;
      // Uneven durations: without serialising, a slow early run would
      // finish after a fast later one and overwrite it.
      await Future<void>.delayed(
        Duration(milliseconds: rng[call++ % rng.length]),
      );
      shown = read;
      concurrent--;
    });

    final pending = <Future<void>>[];
    for (var i = 1; i <= 30; i++) {
      source = i;
      pending.add(runner.request());
      if (i % 7 == 0) await Future<void>.delayed(Duration.zero);
    }
    await Future.wait(pending);

    expect(maxConcurrent, 1);
    expect(shown, 30);
    expect(call, lessThan(30));
  });

  test('a request made during a run waits for a run that started after '
      'it', () async {
    final gate = Completer<void>();
    final order = <String>[];
    var n = 0;
    final runner = CoalescingRunner(() async {
      final mine = ++n;
      order.add('start $mine');
      if (mine == 1) await gate.future;
      order.add('end $mine');
    });

    unawaited(runner.request());
    final later = runner.request().then((_) => order.add('later done'));
    gate.complete();
    await later;

    expect(order, ['start 1', 'end 1', 'start 2', 'end 2', 'later done']);
  });

  test('a failed run reaches its caller and does not stall the next', () async {
    var runs = 0;
    final runner = CoalescingRunner(() async {
      final first = ++runs == 1;
      await Future<void>.delayed(Duration.zero);
      if (first) throw StateError('gone');
    });

    final failing = runner.request();
    final followUp = runner.request();
    await expectLater(failing, throwsStateError);
    await followUp;
    expect(runs, 2);
    expect(runner.busy, isFalse);
  });
}
