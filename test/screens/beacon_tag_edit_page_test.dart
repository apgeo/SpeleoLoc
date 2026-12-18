import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/beacon_tag_edit_page.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The editor of one tag: what it shows of the tag, what saving stores, and
/// what happens to the tag's photo.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;
  late bool saveFails;

  // A 1x1 image: the editor decodes a stored photo to draw it.
  final onePixelPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGA'
    'hKmMIQAAAABJRU5ErkJggg==',
  );

  setUp(() {
    saveFails = false;
    root = Directory.systemTemp.createTempSync('beacon_tag_edit_page_test');
    mockPathProvider(documents: root);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        beaconRepositoryProvider.overrideWith(
          (ref) => _UnstableBeacons(
            () => saveFails,
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  /// Opens the editor over a host page, so leaving it can be seen.
  Future<void> open(WidgetTester tester, Uuid tag) async {
    final item = await run(tester, () async {
      final all = await container
          .read(beaconRepositoryProvider)
          .getAllBeacons();
      return all.firstWhere((b) => b.beacon.uuid == tag);
    });
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => BeaconTagEditPage(item: item)),
            ),
            child: const Text('open'),
          ),
        ),
      ),
      routes: {
        cavePlaceRoute: (_) => const Scaffold(body: Text('place opened')),
      },
    );
    await tester.tap(find.text('open'));
    await settleWithRealTime(tester);
  }

  Future<Uuid> seedTag(
    WidgetTester tester, {
    bool ruuvi = false,
    String? title,
    String? notes,
  }) => run(tester, () async {
    final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
    final tag = ruuvi
        ? await seedRuuvi(container, cave: cave, place: place, model: 'RuuviX')
        : await seedIBeacon(container, cave: cave, place: place, major: 21);
    if (title != null || notes != null) {
      await container
          .read(beaconRepositoryProvider)
          .updateTagInfo(tag, title: title, notes: notes);
    }
    return tag;
  });

  File photoOf(Uuid tag) =>
      File(p.join(root.path, 'beacon_photos', '$tag.jpg'));

  testWidgets('shows an iBeacon\'s texts, identity and place', (tester) async {
    final tag = await seedTag(
      tester,
      title: 'Left door',
      notes: 'Near the rope',
    );

    await open(tester, tag);

    expect(find.text('Left door'), findsOneWidget);
    expect(find.text('Near the rope'), findsOneWidget);
    expect(
      find.text('major 21 / minor 1 · $inventedProximityUuid'),
      findsOneWidget,
    );
    expect(
      find.text(
        '${LocServ.inst.t('beacon_last_seen')}: '
        '${LocServ.inst.t('beacon_never_seen')}',
      ),
      findsOneWidget,
    );
    expect(find.text('Invented Cave · Hall'), findsOneWidget);
    expect(find.byIcon(Icons.wifi_tethering), findsWidgets);
    expect(
      find.byTooltip(LocServ.inst.t('tag_photo_remove')),
      findsNothing,
      reason: 'there is no photo to remove',
    );
  });

  testWidgets('shows a Ruuvi tag\'s model, MAC and battery', (tester) async {
    final tag = await seedTag(tester, ruuvi: true);
    await run(
      tester,
      () => container
          .read(beaconRepositoryProvider)
          .updateHealth(tag, batteryMv: 2810),
    );

    await open(tester, tag);

    expect(find.text('RuuviX · AA:BB:CC:00:00:01'), findsOneWidget);
    expect(find.textContaining('2810 mV'), findsOneWidget);
    expect(find.byIcon(Icons.sensors), findsWidgets);
  });

  testWidgets('saving stores the trimmed texts and closes the editor', (
    tester,
  ) async {
    final tag = await seedTag(tester);
    await open(tester, tag);

    await tester.enterText(find.byType(TextField).at(0), '  Right door  ');
    await tester.enterText(find.byType(TextField).at(1), ' Behind the ladder ');
    await tester.tap(find.byTooltip(LocServ.inst.t('save')));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();

    expect(find.byType(BeaconTagEditPage), findsNothing);
    expect(find.text(LocServ.inst.t('tag_saved')), findsOneWidget);
    final stored = await run(tester, () => registrationOf(container, tag));
    expect(stored.title, 'Right door');
    expect(stored.notes, 'Behind the ladder');
    await drainToasts(tester);
  });

  testWidgets('clearing the fields stores no title and no notes', (
    tester,
  ) async {
    final tag = await seedTag(tester, title: 'Old', notes: 'Old notes');
    await open(tester, tag);

    await tester.enterText(find.byType(TextField).at(0), '   ');
    await tester.enterText(find.byType(TextField).at(1), '');
    await tester.tap(find.byTooltip(LocServ.inst.t('save')));
    await settleWithRealTime(tester);

    final stored = await run(tester, () => registrationOf(container, tag));
    expect(stored.title, isNull);
    expect(stored.notes, isNull);
    await drainToasts(tester);
  });

  testWidgets('a save that fails says so and keeps the editor and the text', (
    tester,
  ) async {
    final tag = await seedTag(tester);
    saveFails = true;
    await open(tester, tag);

    await tester.enterText(find.byType(TextField).at(0), 'Typed title');
    await tester.tap(find.byTooltip(LocServ.inst.t('save')));
    await settleWithRealTime(tester);

    expect(find.text(LocServ.inst.t('tag_save_failed')), findsOneWidget);
    expect(find.byType(BeaconTagEditPage), findsOneWidget);
    expect(find.text('Typed title'), findsOneWidget);
    expect(
      (await run(tester, () => registrationOf(container, tag))).title,
      isNull,
    );
    await drainToasts(tester);
  });

  testWidgets('the place row opens the tag\'s cave place', (tester) async {
    final tag = await seedTag(tester);
    await open(tester, tag);

    await tester.tap(find.text(LocServ.inst.t('tag_open_place')));
    await settleWithRealTime(tester);

    expect(find.text('place opened'), findsOneWidget);
  });

  group('the photo', () {
    Future<Uuid> openWithPhoto(WidgetTester tester) async {
      final tag = await seedTag(tester);
      await run(tester, () async {
        photoOf(tag).parent.createSync(recursive: true);
        photoOf(tag).writeAsBytesSync(onePixelPng);
      });
      await open(tester, tag);
      return tag;
    }

    testWidgets('a stored photo is shown and can be removed', (tester) async {
      final tag = await openWithPhoto(tester);
      expect(find.byType(Image), findsOneWidget);

      await tester.tap(find.byTooltip(LocServ.inst.t('tag_photo_remove')));
      await tester.pumpAndSettle();
      expect(
        find.text(LocServ.inst.t('tag_photo_remove_confirm')),
        findsOneWidget,
      );
      await tester.tap(find.text(LocServ.inst.t('yes')));
      await settleWithRealTime(tester);

      expect(find.byType(Image), findsNothing);
      expect(find.byTooltip(LocServ.inst.t('tag_photo_remove')), findsNothing);
      expect(photoOf(tag).existsSync(), isFalse);
    });

    testWidgets('declining the question keeps the photo', (tester) async {
      final tag = await openWithPhoto(tester);

      await tester.tap(find.byTooltip(LocServ.inst.t('tag_photo_remove')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(LocServ.inst.t('cancel')));
      await settleWithRealTime(tester);

      expect(find.byType(Image), findsOneWidget);
      expect(photoOf(tag).existsSync(), isTrue);
    });

    testWidgets('without a photo the camera and gallery are offered', (
      tester,
    ) async {
      final tag = await seedTag(tester);
      await open(tester, tag);

      expect(find.byTooltip(LocServ.inst.t('tag_photo_take')), findsOneWidget);
      expect(
        find.byTooltip(LocServ.inst.t('tag_photo_gallery')),
        findsOneWidget,
      );
      expect(find.byType(Image), findsNothing);
    });
  });
}

/// Saving a tag fails as it would on a locked database while [_failing].
class _UnstableBeacons extends BeaconRepository {
  _UnstableBeacons(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<void> updateTagInfo(
    Uuid beaconUuid, {
    required String? title,
    required String? notes,
  }) async {
    if (_failing()) throw StateError('invented failure');
    return super.updateTagInfo(beaconUuid, title: title, notes: notes);
  }
}
