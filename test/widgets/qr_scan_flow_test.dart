import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/scanner_page.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/scan_flow_harness.dart';

typedef H = ScanFlowHarness;

/// A scan that finds nothing leaves the caver at the camera.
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
}
