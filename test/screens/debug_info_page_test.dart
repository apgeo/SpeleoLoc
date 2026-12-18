import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/debug_info_page.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/pump_app.dart';

/// Adding and editing a configuration row on the debug page closes each
/// dialog cleanly — its text fields outlive the closing animation — and
/// stores what was typed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late ProviderContainer container;
  late Directory documents;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('debug_info_page_test');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    documents.deleteSync(recursive: true);
  });

  Future<String?> valueOf(WidgetTester tester, String key) async {
    final rows = await tester.runAsync(
      () => (db.select(
        db.configurations,
      )..where((c) => c.title.equals(key))).get(),
    );
    return rows!.single.value;
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text(LocServ.inst.t('save')));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
  }

  testWidgets('a row added, then edited, is stored as typed', (tester) async {
    mockPathProvider(documents: documents);
    await pumpScreen(tester, container, const DebugInfoPage());

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, '  invented_key ');
    await tester.enterText(fields.last, 'first value');
    await save(tester);

    expect(tester.takeException(), isNull);
    expect(await valueOf(tester, 'invented_key'), 'first value');

    final tile = find.widgetWithText(ListTile, 'invented_key');
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: tile, matching: find.byIcon(Icons.edit)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      ' second value',
    );
    await save(tester);

    expect(tester.takeException(), isNull);
    expect(await valueOf(tester, 'invented_key'), ' second value');
  });
}
