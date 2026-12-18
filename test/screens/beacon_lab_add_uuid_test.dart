import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/beacon_lab_page.dart';
import 'package:speleoloc/services/beacon/beacon_scan_helper.dart';
import 'package:speleoloc/services/beacon/bp1003_advertisement_parser.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/pump_app.dart';

/// Adding a region UUID in the beacon lab closes its dialog cleanly — the
/// field stays alive through the closing animation — and the UUID is kept.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  const invented = 'E2C56DB5-DFFB-48D2-B060-D0F5A71096E0';

  Future<void> openAddDialog(WidgetTester tester) async {
    await pumpScreen(tester, container, const BeaconLabPage());
    await tester.tap(find.byTooltip(LocServ.inst.t('beacon_lab_add_uuid')));
    await tester.pumpAndSettle();
  }

  testWidgets('the example UUID is a hint, not a label', (tester) async {
    await openAddDialog(tester);

    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
    );
    expect(field.decoration?.hintText, honeyCommDefaultProximityUuid);
    expect(field.decoration?.labelText, isNull);
  });

  testWidgets('confirmed, the UUID is added and the dialog closes cleanly', (
    tester,
  ) async {
    await openAddDialog(tester);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      ' ${invented.toLowerCase()} ',
    );
    await tester.tap(find.text(LocServ.inst.t('ok')));
    await tester.pumpAndSettle();
    await settleWithRealTime(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    final stored = await tester.runAsync(
      () => ConfigurationRepository(db).readString(beaconRegionUuidsKey),
    );
    expect(stored, contains(invented));
  });

  testWidgets('cancelled, the dialog closes cleanly and nothing is added', (
    tester,
  ) async {
    await openAddDialog(tester);

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      invented,
    );
    await tester.tap(find.text(LocServ.inst.t('cancel')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    final stored = await tester.runAsync(
      () => ConfigurationRepository(db).readString(beaconRegionUuidsKey),
    );
    expect(stored ?? '', isNot(contains(invented)));
  });
}
