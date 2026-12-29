import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip/trip_media_points_page.dart';
import 'package:speleoloc/screens/cave_trip/trip_media_tile.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_media/picker_only_media_access.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/trip_point_time_dialog.dart';

class _Picker extends ImagePicker {
  List<XFile> next = const [];
  int calls = 0;

  @override
  Future<List<XFile>> pickMultipleMedia({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    calls++;
    return next;
  }
}

/// On Android the app cannot see the photo library: the caver picks the
/// trip's pictures, and is told which trip and when it was.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late _Picker picker;
  late Directory dir;
  late Uuid tripUuid;

  setUp(() async {
    LocServ.inst.installStrings(
      'en',
      (jsonDecode(File('assets/i18n/en.json').readAsStringSync())
              as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, '$v')),
    );
    dir = Directory.systemTemp.createTempSync('picker_only_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    picker = _Picker();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        tripMediaAccessResolverProvider.overrideWithValue(
          PickerOnlyMediaAccess(picker),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// An invented picture taken at [at], or one that does not say when.
  XFile photo(String name, DateTime? at) {
    final image = img.Image(width: 4, height: 4)
      ..setPixelRgb(0, 0, name.hashCode % 256, 1, 2);
    if (at != null) {
      String two(int v) => v.toString().padLeft(2, '0');
      image.exif.exifIfd['DateTimeOriginal'] =
          '${at.year}:${two(at.month)}:${two(at.day)} '
          '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
    }
    final file = File('${dir.path}/$name')
      ..writeAsBytesSync(img.encodeJpg(image));
    return XFile(file.path);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.runAsync(() async {
      final cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      await container
          .read(cavePlaceRepositoryProvider)
          .addCavePlace(cave, 'Invented hall');
      final service = container.read(caveTripServiceProvider);
      tripUuid = await service.startTrip(cave, 'Invented trip');
      await service.stopTrip();
      await (db.update(
        db.caveTrips,
      )..where((t) => t.uuid.equalsValue(tripUuid))).write(
        CaveTripsCompanion(
          tripStartedAt: Value(
            DateTime(2026, 10, 13, 9, 5).millisecondsSinceEpoch,
          ),
          tripEndedAt: Value(
            DateTime(2026, 10, 13, 17, 40).millisecondsSinceEpoch,
          ),
        ),
      );
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: TripMediaPointsPage(tripUuid: tripUuid)),
      ),
    );
    await settle(tester);
  }

  Future<void> pick(WidgetTester tester) async {
    await tester.tap(find.text(LocServ.inst.t('trip_media_pick')));
    await tester.pump();
    // Reading the files takes many turns of the real event loop.
    for (
      var i = 0;
      i < 100 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await settle(tester);
  }

  testWidgets('it says which trip before opening the picker', (tester) async {
    await open(tester);
    expect(picker.calls, 0);
    expect(
      find.textContaining('from 2026/10/13 09:05 to 2026/10/13 17:40'),
      findsOneWidget,
    );
    // Nothing here offers an access the app cannot be given.
    for (final key in [
      'trip_media_allow_full_access',
      'trip_media_use_library',
    ]) {
      expect(find.text(LocServ.inst.t(key)), findsNothing);
    }

    picker.next = [photo('a.jpg', DateTime(2026, 10, 13, 11))];
    await pick(tester);
    expect(picker.calls, 1);
    expect(find.byType(TripMediaTile), findsOneWidget);
    expect(find.text('2026/10/13 11:00:00'), findsOneWidget);
    expect(find.text(LocServ.inst.t('trip_media_add_files')), findsOneWidget);
    for (final key in [
      'trip_media_allow_full_access',
      'trip_media_use_library',
    ]) {
      expect(find.text(LocServ.inst.t(key)), findsNothing);
    }
  });

  testWidgets('files from other days are counted, not silently left out', (
    tester,
  ) async {
    await open(tester);
    picker.next = [
      photo('a.jpg', DateTime(2026, 10, 11, 11)),
      photo('b.jpg', DateTime(2026, 10, 12, 11)),
    ];
    await pick(tester);
    expect(find.byType(TripMediaTile), findsNothing);
    expect(
      find.text(LocServ.inst.plural('trip_media_other_days', 2, {'n': '2'})),
      findsOneWidget,
    );
  });

  testWidgets('a picture with no date is ticked only once it has a time', (
    tester,
  ) async {
    await open(tester);
    picker.next = [photo('chat.jpg', null)];
    await pick(tester);
    expect(find.text(LocServ.inst.t('trip_media_no_date')), findsOneWidget);
    Checkbox box() => tester.widget<Checkbox>(find.byType(Checkbox));

    await tester.tap(find.byType(TripMediaTile));
    await settle(tester);
    await tester.tap(find.text('Invented hall'));
    await settle(tester);
    // The time is asked for right after the place; refusing it leaves the
    // picture out.
    expect(find.byType(TripPointTimeDialog), findsOneWidget);
    await tester.tap(find.text(LocServ.inst.t('cancel')));
    await settle(tester);
    expect(find.text('Invented hall'), findsOneWidget);
    expect(box().value, isFalse);
    expect(box().onChanged, isNull);

    await tester.tap(find.byType(TripMediaTile));
    await settle(tester);
    await tester.tap(find.text('Invented hall').last);
    await settle(tester);
    await tester.tap(find.text(LocServ.inst.t('ok')));
    await settle(tester);
    expect(find.text('2026/10/13 09:05:00'), findsOneWidget);
    expect(box().value, isTrue);
  });

  test('only Android takes the picker as its one way in', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      final plain = ProviderContainer();
      addTearDown(plain.dispose);
      expect(
        plain.read(tripMediaAccessResolverProvider) is PickerOnlyMediaAccess,
        platform == TargetPlatform.android,
      );
    }
  });
}
