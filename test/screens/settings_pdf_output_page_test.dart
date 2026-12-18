import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_pdf_output_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/pump_app.dart';

/// The page edits the PDF grid, which every printed sheet follows: it shows
/// what was stored, steps and typing are stored within the allowed range, and
/// a read that fails says so instead of leaving a spinner.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late _FlakyReads configs;
  late ProviderContainer container;

  String t(String key) => LocServ.inst.t(key);

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    configs = _FlakyReads(db);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        configurationRepositoryProvider.overrideWithValue(configs),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester) =>
      pumpScreen(tester, container, const SettingsPdfOutputPage());

  Future<Map<String, dynamic>> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => configs.readJson(pdfOutputConfigKey)))!;

  Future<void> store(WidgetTester tester, int columns, int rows) async {
    await tester.runAsync(
      () => configs.writeJson(pdfOutputConfigKey, {
        'gridColumns': columns,
        'gridRows': rows,
      }),
    );
  }

  /// The grid field after the label [key].
  Finder field(String key) => find.descendant(
    of: find
        .ancestor(of: find.text(t(key)), matching: find.byType(Column))
        .first,
    matching: find.byType(TextFormField),
  );

  Finder stepper(String key, IconData icon) => find.descendant(
    of: find
        .ancestor(of: find.text(t(key)), matching: find.byType(Column))
        .first,
    matching: find.widgetWithIcon(IconButton, icon),
  );

  String shown(WidgetTester tester, String key) =>
      tester.widget<TextFormField>(field(key)).controller!.text;

  Future<void> afterSave(WidgetTester tester) =>
      settleWithRealTime(tester, rounds: 2);

  testWidgets('with nothing stored, the grid is 4 columns by 5 rows', (
    tester,
  ) async {
    await open(tester);

    expect(shown(tester, 'pdf_grid_columns'), '4');
    expect(shown(tester, 'pdf_grid_rows'), '5');
  });

  testWidgets('shows the stored grid', (tester) async {
    await store(tester, 3, 7);
    await open(tester);

    expect(shown(tester, 'pdf_grid_columns'), '3');
    expect(shown(tester, 'pdf_grid_rows'), '7');
  });

  testWidgets('the steppers store the new value and stop at the limits', (
    tester,
  ) async {
    await store(tester, 2, 19);
    await open(tester);

    await tester.tap(stepper('pdf_grid_columns', Icons.remove_circle_outline));
    await afterSave(tester);
    expect(shown(tester, 'pdf_grid_columns'), '1');
    expect((await stored(tester))['gridColumns'], 1);

    await tester.tap(stepper('pdf_grid_columns', Icons.remove_circle_outline));
    await afterSave(tester);
    expect(shown(tester, 'pdf_grid_columns'), '1');

    await tester.tap(stepper('pdf_grid_rows', Icons.add_circle_outline));
    await tester.tap(stepper('pdf_grid_rows', Icons.add_circle_outline));
    await afterSave(tester);
    expect(shown(tester, 'pdf_grid_rows'), '20');
    final after = await stored(tester);
    expect(after['gridRows'], 20);
    expect(after['gridColumns'], 1);
  });

  testWidgets('a typed number is stored', (tester) async {
    await open(tester);

    await tester.enterText(field('pdf_grid_columns'), '6');
    await afterSave(tester);

    final after = await stored(tester);
    expect(after['gridColumns'], 6);
    expect(after['gridRows'], 5);
  });

  testWidgets('clearing a field to type a new number stores nothing', (
    tester,
  ) async {
    await store(tester, 3, 7);
    await open(tester);

    await tester.enterText(field('pdf_grid_columns'), '');
    await afterSave(tester);

    expect((await stored(tester))['gridColumns'], 3);
  });

  testWidgets('a number past the limit is shown as the limit it is stored '
      'as, once the edit is submitted', (tester) async {
    await open(tester);

    await tester.enterText(field('pdf_grid_columns'), '25');
    await afterSave(tester);
    expect((await stored(tester))['gridColumns'], 10);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(shown(tester, 'pdf_grid_columns'), '10');
  });

  testWidgets('moving to the other field shows the stored value too', (
    tester,
  ) async {
    await store(tester, 3, 7);
    await open(tester);

    await tester.enterText(field('pdf_grid_rows'), '99');
    await afterSave(tester);
    expect(shown(tester, 'pdf_grid_rows'), '99');
    expect((await stored(tester))['gridRows'], 20);

    await tester.tap(field('pdf_grid_columns'));
    await tester.pump();

    expect(shown(tester, 'pdf_grid_rows'), '20');
    expect(shown(tester, 'pdf_grid_columns'), '3');
  });

  testWidgets('a field left empty shows the stored value again', (
    tester,
  ) async {
    await store(tester, 3, 7);
    await open(tester);

    await tester.enterText(field('pdf_grid_columns'), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(shown(tester, 'pdf_grid_columns'), '3');
  });

  testWidgets('a read that fails offers a retry instead of a spinner', (
    tester,
  ) async {
    await store(tester, 3, 7);
    configs.failing = true;
    await open(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);

    configs.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester, rounds: 3);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(shown(tester, 'pdf_grid_columns'), '3');
    expect(shown(tester, 'pdf_grid_rows'), '7');
  });
}

/// Reads of the settings can be made to fail.
class _FlakyReads extends ConfigurationRepository {
  _FlakyReads(super.db);

  bool failing = false;

  @override
  Future<Map<String, dynamic>> readJson(
    String key, {
    Map<String, dynamic> Function()? defaults,
  }) {
    if (failing) throw StateError('invented: unreadable');
    return super.readJson(key, defaults: defaults);
  }
}
