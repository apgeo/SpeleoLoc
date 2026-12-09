import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/beacon/ruuvi_detection_scan.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';

/// Stands in for the shared Ruuvi scan. A subscription counts as open from
/// its listen until its cancel has finished, which [closeGate] can hold.
class _FakeScanner {
  int listens = 0;
  int open = 0;
  int mostOpen = 0;
  Completer<void>? closeGate;

  Stream<RuuviSighting> sightings() {
    final controller = StreamController<RuuviSighting>(
      onListen: () {
        listens++;
        open++;
        if (open > mostOpen) mostOpen = open;
      },
      onCancel: () async {
        await closeGate?.future;
        open--;
      },
    );
    return controller.stream;
  }
}

void main() {
  late _FakeScanner scanner;
  late List<Object> errors;

  const every = Duration(seconds: 30);
  const burst = Duration(seconds: 5);

  // Built inside each test body: under testWidgets, futures created outside
  // its fake-time zone would not run when it pumps.
  RuuviDetectionScan build() => RuuviDetectionScan(
    sightings: scanner.sightings,
    onSighting: (_) {},
    onError: (e, _) => errors.add(e),
  );

  setUp(() {
    scanner = _FakeScanner();
    errors = [];
  });

  // The burst timers need fake time, which testWidgets provides.
  testWidgets('bursts open the scan for each burst and close it between', (
    tester,
  ) async {
    final scan = build();
    unawaited(scan.bursts(every: every, burst: burst));
    await tester.pump();
    expect(scanner.open, 1);

    await tester.pump(const Duration(seconds: 5));
    expect(scanner.open, 0);
    await tester.pump(const Duration(seconds: 25));
    expect(scanner.open, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(scanner.open, 0);
    expect(scanner.listens, 2);

    unawaited(scan.off());
    await tester.pump();
  });

  // Cut at each burst's end, the scan would sit idle until the tick after
  // next: five seconds on and five off.
  testWidgets('an interval no longer than a burst keeps the scan open', (
    tester,
  ) async {
    final scan = build();
    unawaited(scan.bursts(every: burst, burst: burst));
    await tester.pump();
    await tester.pump(const Duration(seconds: 31));

    expect(scanner.open, 1);
    expect(scanner.listens, 1);

    unawaited(scan.off());
    await tester.pump();
  });

  testWidgets('a burst left from an earlier spell off screen does not cut '
      'the current one short', (tester) async {
    final scan = build();
    unawaited(scan.bursts(every: every, burst: burst));
    await tester.pump(const Duration(seconds: 2));
    unawaited(scan.continuous());
    await tester.pump(const Duration(seconds: 1));
    unawaited(scan.bursts(every: every, burst: burst));
    await tester.pump(const Duration(milliseconds: 2500));

    expect(scanner.open, 1, reason: 'the first burst ended this one');

    await tester.pump(const Duration(seconds: 3));
    expect(scanner.open, 0);

    unawaited(scan.off());
    await tester.pump();
  });

  testWidgets('asking for the running bursts again keeps their cycle', (
    tester,
  ) async {
    final scan = build();
    unawaited(scan.bursts(every: every, burst: burst));
    await tester.pump(const Duration(seconds: 3));
    unawaited(scan.bursts(every: every, burst: burst));
    await tester.pump(const Duration(milliseconds: 2500));

    expect(scanner.open, 0);
    expect(scanner.listens, 1);

    unawaited(scan.off());
    await tester.pump();
  });

  test('overlapping requests end in the last one, with one subscription '
      'at a time', () async {
    final scan = build();
    final gate = scanner.closeGate = Completer<void>();
    unawaited(scan.continuous());
    unawaited(scan.off());
    unawaited(scan.bursts(every: every, burst: burst));
    unawaited(scan.off());
    final last = scan.continuous();
    await pumpEventQueue();
    gate.complete();
    await last;
    await pumpEventQueue();

    expect(scanner.open, 1);
    expect(scanner.mostOpen, 1);
    expect(errors, isEmpty);

    await scan.off();
    expect(scanner.open, 0);
  });

  test('a subscription opens only once the previous one has closed', () async {
    final scan = build();
    await scan.continuous();
    final gate = scanner.closeGate = Completer<void>();

    unawaited(scan.off());
    await pumpEventQueue();
    final reopened = scan.continuous();
    await pumpEventQueue();
    expect(scanner.listens, 1, reason: 'opened while the last was closing');

    gate.complete();
    await reopened;
    expect(scanner.listens, 2);
    expect(scanner.open, 1);
    expect(scanner.mostOpen, 1);

    await scan.off();
  });
}
