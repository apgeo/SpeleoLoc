import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/sftp_host_key_tile.dart';
import 'package:speleoloc/screens/settings/theme_mode_tile.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key.dart';
import 'package:speleoloc/state/theme_mode_notifier.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/pump_app.dart';

/// The two small tiles of the settings pages: the theme picker and the SFTP
/// host-key line.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  String t(String key) => LocServ.inst.t(key);

  group('ThemeModeTile', () {
    late AppDatabase db;
    late ProviderContainer container;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      // The tour switch that pumpScreen turns off is stored through it.
      initRootContainer(container);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<void> open(WidgetTester tester) =>
        pumpScreen(tester, container, const Scaffold(body: ThemeModeTile()));

    Future<void> pick(WidgetTester tester, ThemeMode mode) async {
      await tester.tap(find.byType(DropdownButton<ThemeMode>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t(ThemeModeTile.labelKey(mode))).last);
      await settleWithRealTime(tester, rounds: 2);
    }

    testWidgets('shows the light theme until another is picked', (
      tester,
    ) async {
      await open(tester);

      expect(find.text(t('app_theme')), findsOneWidget);
      expect(
        tester
            .widget<DropdownButton<ThemeMode>>(
              find.byType(DropdownButton<ThemeMode>),
            )
            .value,
        ThemeMode.light,
      );
    });

    testWidgets('shows the stored theme', (tester) async {
      await tester.runAsync(
        () => container
            .read(configurationRepositoryProvider)
            .writeString(ConfigKey.themeMode, ThemeMode.dark.name),
      );
      await open(tester);

      expect(find.text(t('app_theme_dark')), findsOneWidget);
    });

    testWidgets('a picked theme applies at once and is stored', (tester) async {
      await open(tester);

      await pick(tester, ThemeMode.system);

      expect(container.read(themeModeProvider).value, ThemeMode.system);
      expect(
        tester
            .widget<DropdownButton<ThemeMode>>(
              find.byType(DropdownButton<ThemeMode>),
            )
            .value,
        ThemeMode.system,
      );
      final raw = await tester.runAsync(
        () => container
            .read(configurationRepositoryProvider)
            .readString(ConfigKey.themeMode),
      );
      expect(raw, ThemeMode.system.name);
    });

    testWidgets('every mode has a text of its own', (tester) async {
      final labels = {
        for (final mode in ThemeMode.values) t(ThemeModeTile.labelKey(mode)),
      };
      expect(labels, hasLength(ThemeMode.values.length));
      expect(labels.any((l) => l.startsWith('app_theme')), isFalse);
    });
  });

  group('SftpHostKeyTile', () {
    final recorded = SftpHostKey(
      host: 'sftp.invented.test',
      port: 22,
      keyType: 'ssh-ed25519',
      fingerprint: 'SHA256:inventedFingerprint',
      recordedAt: DateTime(2026, 11, 3, 14, 5),
    );

    Future<void> show(
      WidgetTester tester, {
      SftpHostKey? key,
      bool unreadable = false,
      VoidCallback? onForget,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SftpHostKeyTile(
              hostKey: key,
              unreadable: unreadable,
              onForget: onForget,
            ),
          ),
        ),
      );
    }

    testWidgets('with no key recorded, says so and offers nothing to forget', (
      tester,
    ) async {
      await show(tester);

      expect(find.text(t('ftp_host_key_title')), findsOneWidget);
      expect(find.text(t('ftp_host_key_none')), findsOneWidget);
      expect(find.text(t('ftp_host_key_forget')), findsNothing);
    });

    testWidgets('a recorded key shows its fingerprint, endpoint and date', (
      tester,
    ) async {
      await show(tester, key: recorded);

      expect(
        find.text('ssh-ed25519 SHA256:inventedFingerprint'),
        findsOneWidget,
      );
      expect(find.textContaining('sftp.invented.test:22'), findsOneWidget);
      expect(find.textContaining('2026/11/03 14:05'), findsOneWidget);
      expect(find.text(t('ftp_host_key_none')), findsNothing);
    });

    testWidgets('Forget calls back', (tester) async {
      var forgotten = 0;
      await show(tester, key: recorded, onForget: () => forgotten++);

      await tester.tap(find.text(t('ftp_host_key_forget')));

      expect(forgotten, 1);
    });

    testWidgets('a record that cannot be read says so and can be forgotten', (
      tester,
    ) async {
      var forgotten = 0;
      await show(tester, unreadable: true, onForget: () => forgotten++);

      expect(find.text(t('ftp_host_key_unreadable')), findsOneWidget);
      expect(find.text(t('ftp_host_key_none')), findsNothing);

      await tester.tap(find.text(t('ftp_host_key_forget')));
      expect(forgotten, 1);
    });
  });
}
