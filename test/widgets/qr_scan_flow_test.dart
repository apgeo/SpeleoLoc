import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/scanner_page.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/scan_flow_harness.dart';

typedef H = ScanFlowHarness;

/// A scan that finds nothing leaves the caver at the camera, and a scan
/// from a map viewer replaces it rather than stacking another.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(H.setUpChannels);

  final h = ScanFlowHarness();
  setUp(h.open);
  tearDown(h.close);

  testWidgets('a label that matches nothing keeps the scanner open with '
      'Retry', (tester) async {
    await h.seed(tester);
    await h.host(tester);

    await H.tap(tester, find.text('scan'));
    await H.read(tester, 'zz');

    expect(find.byType(ScannerPage), findsOneWidget);
    expect(find.text(LocServ.inst.t('retry')), findsOneWidget);
    expect(
      find.textContaining(LocServ.inst.t('cave_place_not_found')),
      findsOneWidget,
    );

    await H.tap(tester, find.text(LocServ.inst.t('retry')));
    await H.read(tester, 'c1');

    expect(find.byType(ScannerPage), findsNothing);
    expect(find.text('viewer ${h.places['c1']}'), findsOneWidget);
    await H.drain(tester);
  });

  testWidgets('a scan started from a map viewer replaces that viewer', (
    tester,
  ) async {
    await h.seed(tester);
    await h.host(tester);

    await H.tap(tester, find.text('scan'));
    await H.read(tester, 'c1');
    expect(find.text('viewer ${h.places['c1']}'), findsOneWidget);

    await H.tap(tester, find.text('scan'));
    await H.read(tester, 'c2');
    expect(find.text('viewer ${h.places['c2']}'), findsOneWidget);

    H.back(tester);
    await H.settle(tester);
    expect(find.text('home'), findsOneWidget);
    await H.drain(tester);
  });

  testWidgets('two lookups in a row, the second from the viewer the first '
      'opened, leave one viewer', (tester) async {
    await h.seed(tester);
    await h.host(tester);

    await H.tap(tester, find.text('lookup c1'));
    await H.tap(tester, find.text('lookup c2'));
    expect(find.text('viewer ${h.places['c2']}'), findsOneWidget);
    expect(
      find.text('viewer ${h.places['c1']}', skipOffstage: false),
      findsNothing,
    );

    H.back(tester);
    await H.settle(tester);
    expect(find.text('home'), findsOneWidget);
    await H.drain(tester);
  });
}
