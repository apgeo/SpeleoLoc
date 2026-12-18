import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_general_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../support/pump_app.dart';

/// Settings → General can turn automatic help tours off before a first
/// trip, and back on, with the choice the in-tour button stores.
void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Finder tile() =>
      find.widgetWithText(SwitchListTile, LocServ.inst.t('auto_tours_switch'));

  testWidgets('the switch reads the stored choice and changes it', (
    tester,
  ) async {
    // pumpScreen turns the tours off, as every screen test does.
    await pumpScreen(tester, container, const SettingsGeneralPage());
    // The list builds lazily, so the tile far down it may not exist yet.
    await tester.scrollUntilVisible(tile(), 200);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(tile()).value, isFalse);

    await tester.tap(tile());
    await settleWithRealTime(tester, rounds: 3);
    expect(tester.widget<SwitchListTile>(tile()).value, isTrue);
    expect(await tester.runAsync(areAutoToursDisabled), isFalse);

    await tester.tap(tile());
    await settleWithRealTime(tester, rounds: 3);
    expect(await tester.runAsync(areAutoToursDisabled), isTrue);
  });
}
