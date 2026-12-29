import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/silexgis_sync_settings_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/silexgis/silexgis_protected_caves_consent.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/fake_silexgis_server.dart';
import '../support/protection_marks.dart';
import '../support/pump_app.dart';
import '../support/silexgis_test_device.dart';
import '../support/toast_host.dart';

/// The server page asking before a cave another installation protects goes
/// there, and what it shows of the answer. Every cave is invented.
void main() {
  final clock = FakeClock(DateTime.utc(2026, 11, 1, 9));

  late FakeSilexgisServer server;
  late SilexgisTestDevice phone;
  late ProviderContainer container;
  late Uuid cave;

  String t(String key) => LocServ.inst.t(key);

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  Future<void> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    server = FakeSilexgisServer(clock: clock);
    await tester.runAsync(() async {
      phone = await SilexgisTestDevice.create(server, clock: clock);
      cave = await phone.caves.addCave('Invented cave');
      await markProtection(phone.db, cave);
    });
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(phone.db),
        silexgisTokenStoreProvider.overrideWithValue(phone.tokens),
        // The phone disposes its controller itself, so the container, which
        // would do it again, is left alone.
        silexgisSyncControllerProvider.overrideWith((ref) => phone.controller),
      ],
    );
    initRootContainer(container);
    addTearDown(() => tester.runAsync(phone.dispose));
    await pumpScreenWithToasts(
      tester,
      container,
      const SilexgisSyncSettingsPage(),
    );
    await settleWithRealTime(tester, rounds: 10);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settleWithRealTime(tester, rounds: 20);
  }

  Future<void> sync(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.text(t('silexgis_sync_now')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, find.text(t('silexgis_sync_now')));
  }

  Future<bool?> answer(WidgetTester tester) async {
    late bool? stored;
    await tester.runAsync(
      () async => stored = await SilexgisProtectedCavesConsent(
        phone.db,
      ).answerFor(phone.profile.profileUuid),
    );
    return stored;
  }

  Future<void> leave(WidgetTester tester) async {
    await drainToasts(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    await settleWithRealTime(tester, rounds: 2);
  }

  testWidgets('a sync asks, goes on without the cave, and the answer can be '
      'changed on the page', (tester) async {
    await openPage(tester);
    expect(find.text(t('ftp_protected_change')), findsNothing);

    await sync(tester);
    expect(find.text(t('ftp_protected_title')), findsOneWidget);
    expect(server.liveFeatures, isEmpty);
    await tap(tester, find.text(t('protected_show_names')));
    expect(find.text('Invented cave'), findsOneWidget);

    await tap(tester, find.text(t('silexgis_protected_keep')));
    expect(phone.controller.progress.phase, SilexgisSyncPhase.completed);
    expect(server.liveFeatures, isEmpty);
    expect(await answer(tester), isFalse);

    await tester.scrollUntilVisible(
      find.text(t('silexgis_protected_note_keep')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, find.text(t('ftp_protected_change')));
    await tap(tester, find.text(t('ftp_protected_send')));
    expect(find.text(t('silexgis_protected_note_send')), findsOneWidget);
    expect(await answer(tester), isTrue);

    await sync(tester);
    expect(find.text(t('ftp_protected_title')), findsNothing);
    expect(server.feature('$cave'), isNotNull);
    await leave(tester);
  });

  testWidgets('a question put aside keeps the cave and is not taken for an '
      'answer', (tester) async {
    await openPage(tester);
    await sync(tester);
    await tester.tapAt(const Offset(5, 5));
    await settleWithRealTime(tester, rounds: 20);

    expect(phone.controller.progress.phase, SilexgisSyncPhase.completed);
    expect(server.liveFeatures, isEmpty);
    expect(await answer(tester), isNull);
    final note = find.text(t('silexgis_protected_undecided_desc'));
    await tester.scrollUntilVisible(
      note,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(note, findsOneWidget);
    await leave(tester);
  });
}
