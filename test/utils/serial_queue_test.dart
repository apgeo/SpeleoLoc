import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/serial_queue.dart';

/// Beacon triggers that arrive back to back are handled one at a time, in
/// arrival order; neither is dropped.
void main() {
  test('two actions added back to back run in order, one at a time', () async {
    final queue = SerialQueue();
    final events = <String>[];
    final releaseFirst = Completer<void>();
    final releaseSecond = Completer<void>();

    final first = queue.add(() async {
      events.add('first started');
      await releaseFirst.future;
      events.add('first done');
    });
    final second = queue.add(() async {
      events.add('second started');
      await releaseSecond.future;
      events.add('second done');
    });

    await pumpEventQueue();
    expect(events, ['first started']);

    releaseFirst.complete();
    await pumpEventQueue();
    expect(events, ['first started', 'first done', 'second started']);

    releaseSecond.complete();
    await Future.wait([first, second]);
    expect(events, [
      'first started',
      'first done',
      'second started',
      'second done',
    ]);
  });

  test('a failing action does not stop the next one', () async {
    final queue = SerialQueue();
    var secondRan = false;

    final first = queue.add(() async => throw StateError('invented failure'));
    final second = queue.add(() async => secondRan = true);

    await expectLater(first, throwsStateError);
    await second;
    expect(secondRan, isTrue);
  });

  test('an action added once the queue is idle runs straight away', () async {
    final queue = SerialQueue();
    await queue.add(() async {});
    var ran = false;
    await queue.add(() async => ran = true);
    expect(ran, isTrue);
  });
}
