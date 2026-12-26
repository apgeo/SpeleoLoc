import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/settings/settings_database_page.dart';
import 'package:speleoloc/screens/settings/settings_main_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

/// The settings list is grouped by when an entry is used, and the Database
/// page puts the safe action first and marks the two that replace data.
void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    await setAutoToursDisabled(true);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> open(
    WidgetTester tester,
    Widget page, {
    ProviderContainer? on,
  }) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: on ?? container,
        child: MaterialApp(home: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  String t(String key) => LocServ.inst.t(key);

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(t(text))).dy;

  testWidgets('the settings list reads in use order under five headers', (
    tester,
  ) async {
    await open(tester, const SettingsMainPage());

    final order = [
      'settings_group_field',
      'settings_beacons',
      'trip_log_settings_title',
      'settings_group_data_exchange',
      'sync_dashboard_title',
      'ftp_sync_title',
      'data_export_import',
      'settings_group_codes',
      'settings_place_codes',
      'settings_qr_generation',
      'settings_pdf_output',
      'image_compression',
      'settings_group_device',
      'settings_general',
      'settings_map',
      'settings_users',
      'settings_group_danger',
      'settings_database',
    ];
    final tops = [for (final key in order) top(tester, key)];
    for (var i = 1; i < tops.length; i++) {
      expect(
        tops[i],
        greaterThan(tops[i - 1]),
        reason: '${order[i]} should come after ${order[i - 1]}',
      );
    }
  });

  testWidgets('terrain areas are listed only where the 3D terrain can be '
      'opened', (tester) async {
    for (final offered in [false, true]) {
      final device = ProviderContainer(
        parent: container,
        overrides: [terrainViewOfferedProvider.overrideWith((_) => offered)],
      );
      addTearDown(device.dispose);
      await tester.pumpWidget(const SizedBox());
      await open(tester, const SettingsMainPage(), on: device);
      expect(
        find.text(t('settings_terrain_areas')),
        offered ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('every group header is announced as a heading', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester, const SettingsMainPage());

    for (final key in [
      'settings_group_field',
      'settings_group_data_exchange',
      'settings_group_codes',
      'settings_group_device',
      'settings_group_danger',
    ]) {
      expect(
        tester.getSemantics(find.text(t(key))),
        matchesSemantics(label: t(key), isHeader: true),
      );
    }
    handle.dispose();
  });

  group('Database page', () {
    OutlinedButton outlined(WidgetTester tester, String key) =>
        tester.widget<OutlinedButton>(
          find.ancestor(
            of: find.text(t(key)),
            matching: find.byType(OutlinedButton),
          ),
        );

    testWidgets('lists Export, Restore, Reinitialize in that order', (
      tester,
    ) async {
      await open(tester, const SettingsDatabasePage());

      expect(
        top(tester, 'export_db'),
        lessThan(top(tester, 'restore_db_from_file')),
      );
      expect(
        top(tester, 'restore_db_from_file'),
        lessThan(top(tester, 'reinitialize_db')),
      );
    });

    testWidgets('outlines Restore and Reinitialize in the error colour and '
        'leaves Export plain', (tester) async {
      await open(tester, const SettingsDatabasePage());
      final error = Theme.of(
        tester.element(find.byType(SettingsDatabasePage)),
      ).colorScheme.error;

      for (final key in ['restore_db_from_file', 'reinitialize_db']) {
        final button = outlined(tester, key);
        expect(button.style?.foregroundColor?.resolve({}), error);
        expect(button.style?.side?.resolve({})?.color, error);
      }
      expect(
        find.ancestor(
          of: find.text(t('export_db')),
          matching: find.byType(OutlinedButton),
        ),
        findsNothing,
      );
    });

    testWidgets('Reinitialize asks twice, and both questions offer a copy', (
      tester,
    ) async {
      await open(tester, const SettingsDatabasePage());

      await tester.tap(find.text(t('reinitialize_db')));
      await tester.pumpAndSettle();
      expect(
        find.text(t('confirm_reinitialize_database_empty')),
        findsOneWidget,
      );
      expect(find.text(t('export_copy_first')), findsOneWidget);

      await tester.tap(find.text(t('yes')));
      await tester.pumpAndSettle();
      expect(
        find.text(t('reconfirm_reinitialize_database_empty')),
        findsOneWidget,
      );
      expect(find.text(t('export_copy_first')), findsOneWidget);

      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
    });

    testWidgets('Restore offers a copy before the file is chosen', (
      tester,
    ) async {
      await open(tester, const SettingsDatabasePage());

      await tester.tap(find.text(t('restore_db_from_file')));
      await tester.pumpAndSettle();

      expect(
        find.text(t('confirm_restore_database_from_file')),
        findsOneWidget,
      );
      expect(find.text(t('export_copy_first')), findsOneWidget);
      await tester.tap(find.text(t('cancel')));
      await tester.pumpAndSettle();
    });
  });
}
