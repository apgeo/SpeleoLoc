import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/scanner_page.dart';
import 'package:speleoloc/widgets/qr_scanner_launcher.dart';

import '../support/scan_flow_harness.dart';

typedef H = ScanFlowHarness;

/// A gloved double tap on any scan button opens one scanner, not two
/// stacked ones that each have to be backed out of.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(H.setUpChannels);

  final h = ScanFlowHarness()
    ..homeActions['open'] = ((c) => openQrScanner(c))
    // Both taps land before the first scanner is up: asking the system
    // about the camera takes a moment.
    ..homeActions['double tap'] = ((c) async {
      unawaited(openQrScanner(c));
      unawaited(openQrScanner(c));
    });
  setUp(h.open);
  tearDown(h.close);

  testWidgets('a second tap while the scanner is opening opens nothing', (
    tester,
  ) async {
    await h.seed(tester);
    await h.host(tester);

    await H.tap(tester, find.text('double tap'));
    expect(find.byType(ScannerPage, skipOffstage: false), findsOneWidget);

    H.back(tester);
    await H.settle(tester);
    expect(find.byType(ScannerPage, skipOffstage: false), findsNothing);

    await H.tap(tester, find.text('open'));
    expect(
      find.byType(ScannerPage),
      findsOneWidget,
      reason: 'once closed, it opens again',
    );
    H.back(tester);
    await H.settle(tester);
    await H.drain(tester);
  });

  testWidgets('a page opened over the scanner can still start a scan', (
    tester,
  ) async {
    await h.seed(tester);
    await h.host(tester);

    await H.tap(tester, find.text('open'));
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => ScanFlowPage(
                label: 'documents',
                actions: {'scan here': (c) => openQrScanner(c)},
              ),
            ),
          ),
    );
    await H.settle(tester);

    await H.tap(tester, find.text('scan here'));
    expect(find.byType(ScannerPage, skipOffstage: false), findsNWidgets(2));
    for (var i = 0; i < 3; i++) {
      H.back(tester);
      await H.settle(tester);
    }
    expect(find.text('open'), findsOneWidget);
    await H.drain(tester);
  });
}
