import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/screens/settings/settings_qr_generation_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';

/// The size fields keep only values the generator can draw.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;

  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    await SettingsHelper.saveStringConfig('tour_auto_disabled', 'true');
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<Map<String, dynamic>> stored(WidgetTester tester) async =>
      (await tester.runAsync(
            () => SettingsHelper.loadJsonConfig(
              qrGenerationConfigKey,
              () => <String, dynamic>{},
            ),
          ))
          as Map<String, dynamic>;

  Finder field(String labelKey) =>
      find.widgetWithText(TextFormField, LocServ.inst.t(labelKey));

  testWidgets('a size the generator cannot draw is flagged and not saved', (
    tester,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsQrGenerationPage()),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();

    await tester.enterText(field('qr_size_px'), '0');
    await tester.pumpAndSettle();
    expect(
      find.text(LocServ.inst.t('value_between', {'min': '32', 'max': '4000'})),
      findsOneWidget,
    );
    expect((await stored(tester))['qrSizePx'], isNot(0));

    await tester.enterText(field('qr_size_px'), '800');
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    expect((await stored(tester))['qrSizePx'], 800);
  });

  testWidgets('a decimal comma is read as a decimal point', (tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsQrGenerationPage()),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();

    await tester.enterText(field('label_font_size'), '10,5');
    await tester.pumpAndSettle();
    expect(
      find.text(LocServ.inst.t('value_between', {'min': '4', 'max': '120'})),
      findsNothing,
    );
    await tester.scrollUntilVisible(
      field('pdf_qr_padding_h'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field('pdf_qr_padding_h'), '1,5');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      field('pdf_qr_padding_v'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field('pdf_qr_padding_v'), '3,25');
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );

    final saved = await stored(tester);
    expect(saved['labelFontSize'], 10.5);
    expect(saved['pdfQrPaddingH'], 1.5);
    expect(saved['pdfQrPaddingV'], 3.25);

    await tester.scrollUntilVisible(
      field('label_font_size'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field('label_font_size'), '1,5');
    await tester.pumpAndSettle();
    expect(
      find.text(LocServ.inst.t('value_between', {'min': '4', 'max': '120'})),
      findsOneWidget,
    );
    expect((await stored(tester))['labelFontSize'], 10.5);
  });
}
