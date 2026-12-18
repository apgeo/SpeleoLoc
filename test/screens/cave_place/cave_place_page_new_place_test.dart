import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_place/cave_place_form_utils.dart';
import 'package:speleoloc/screens/cave_place/cave_place_saved_actions.dart';
import 'package:speleoloc/screens/cave_place_page.dart';
import 'package:speleoloc/screens/documents/editors/camera_capture_page.dart';
import 'package:speleoloc/screens/documents/editors/sound_recorder_page.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../../support/pump_app.dart';

/// A new place stays open after Save, offering a photo, a recording or Done;
/// an existing place still closes. The coordinates row is there from the
/// start for an entrance and in a cave that already has a position.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late Uuid caveUuid;
  Object? popResult;
  var popped = false;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => _HoldableInserts(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    popResult = null;
    popped = false;
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> openFor(WidgetTester tester, {Uuid? placeUuid}) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  popResult = await Navigator.push<Object?>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CavePlacePage(
                        caveUuid: caveUuid,
                        cavePlaceUuid: placeUuid,
                      ),
                    ),
                  );
                  popped = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(milliseconds: 400));
    await settleWithRealTime(tester);
  }

  /// Holds inserts of new places until [_HoldableInserts.release].
  _HoldableInserts holdInserts() {
    final places =
        container.read(cavePlaceRepositoryProvider) as _HoldableInserts;
    places.hold();
    // A failing test must not leave an insert waiting forever.
    addTearDown(places.release);
    return places;
  }

  Future<void> open(WidgetTester tester, {Uuid? placeUuid}) async {
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
    });
    await openFor(tester, placeUuid: placeUuid);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.save));
    await tester.pump();
    await settleWithRealTime(tester);
  }

  Future<void> enterTitle(WidgetTester tester, String title) async {
    await tester.enterText(find.byType(TextFormField).first, title);
    await tester.pump();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('saving a new place keeps the page open and offers photo, '
      'audio and Done', (tester) async {
    await open(tester);
    expect(find.byType(CavePlaceSavedActions), findsNothing);
    expect(find.byTooltip(LocServ.inst.t('open_documents')), findsNothing);

    await enterTitle(tester, 'Invented side passage');
    await save(tester);

    expect(popped, isFalse);
    expect(find.byType(CavePlacePage), findsOneWidget);
    expect(find.text(LocServ.inst.t('new_photo')), findsOneWidget);
    expect(find.text(LocServ.inst.t('new_audio_recording')), findsOneWidget);
    expect(find.text(LocServ.inst.t('done')), findsOneWidget);
    expect(find.byTooltip(LocServ.inst.t('open_documents')), findsOneWidget);
    final saved = await tester.runAsync(
      () => container
          .read(cavePlaceRepositoryProvider)
          .findCavePlaceByTitle(caveUuid, 'Invented side passage'),
    );
    expect(saved, isNotNull);

    await unmount(tester);
  });

  testWidgets('a second Save while the first is still saving creates no '
      'second place', (tester) async {
    await open(tester);
    final places = holdInserts();
    await enterTitle(tester, 'Invented side passage');

    await tester.tap(find.byIcon(Icons.save));
    await tester.pump();
    await settleWithRealTime(tester);
    await tester.tap(find.byIcon(Icons.save), warnIfMissed: false);
    await tester.pump();
    await settleWithRealTime(tester);
    places.release();
    await settleWithRealTime(tester);

    final rows = await tester.runAsync(() => places.getCavePlaces(caveUuid));
    expect(rows, hasLength(1));
    expect(find.byType(CavePlaceSavedActions), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Save is disabled while saving', (tester) async {
    await open(tester);
    final places = holdInserts();
    await enterTitle(tester, 'Invented side passage');

    await tester.tap(find.byIcon(Icons.save));
    await tester.pump();
    await settleWithRealTime(tester);
    final save = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.save),
        matching: find.byType(IconButton),
      ),
    );
    expect(save.onPressed, isNull);

    places.release();
    await settleWithRealTime(tester);
    final saved = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.save),
        matching: find.byType(IconButton),
      ),
    );
    expect(saved.onPressed, isNotNull);
    await unmount(tester);
  });

  testWidgets('the three actions are at least 48 dp high', (tester) async {
    await open(tester);
    await enterTitle(tester, 'Invented side passage');
    await save(tester);

    for (final key in ['new_photo', 'new_audio_recording', 'done']) {
      final button = find.ancestor(
        of: find.text(LocServ.inst.t(key)),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    }
    await unmount(tester);
  });

  testWidgets('Take photo and Record audio open the capture pages linked to '
      'the new place', (tester) async {
    await open(tester);
    await enterTitle(tester, 'Invented side passage');
    await save(tester);
    final saved = await tester.runAsync(
      () => container
          .read(cavePlaceRepositoryProvider)
          .findCavePlaceByTitle(caveUuid, 'Invented side passage'),
    );

    await tester.tap(find.text(LocServ.inst.t('new_photo')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CameraCapturePage>(find.byType(CameraCapturePage))
          .cavePlaceUuid,
      saved!.uuid,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text(LocServ.inst.t('new_audio_recording')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SoundRecorderPage>(find.byType(SoundRecorderPage))
          .cavePlaceUuid,
      saved.uuid,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(CavePlaceSavedActions), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Done leaves the page and tells the list to reload', (
    tester,
  ) async {
    await open(tester);
    await enterTitle(tester, 'Invented side passage');
    await save(tester);

    await tester.tap(find.text(LocServ.inst.t('done')));
    await tester.pumpAndSettle();

    expect(popped, isTrue);
    expect(popResult, isTrue);
    await unmount(tester);
  });

  testWidgets('Back after the save also tells the list to reload', (
    tester,
  ) async {
    await open(tester);
    await enterTitle(tester, 'Invented side passage');
    await save(tester);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(popped, isTrue);
    expect(popResult, isTrue);
    await unmount(tester);
  });

  testWidgets('saving an existing place still closes the page', (tester) async {
    late Uuid placeUuid;
    await tester.runAsync(() async {
      caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
      final places = container.read(cavePlaceRepositoryProvider);
      await places.addCavePlace(caveUuid, 'Invented chamber');
      placeUuid = (await places.findCavePlaceByTitle(
        caveUuid,
        'Invented chamber',
      ))!.uuid;
    });
    await tester.runAsync(() => setAutoToursDisabled(true));
    await openFor(tester, placeUuid: placeUuid);
    await enterTitle(tester, 'Invented chamber renamed');

    await save(tester);
    await tester.pumpAndSettle();

    expect(popped, isTrue);
    expect(popResult, isTrue);
    expect(find.byType(CavePlaceSavedActions), findsNothing);
    await unmount(tester);
  });

  group('coordinates row', () {
    Finder latitude() => find.text(LocServ.inst.t('latitude'));

    testWidgets('is hidden for an ordinary place in a cave without a '
        'position', (tester) async {
      await open(tester);

      expect(latitude(), findsNothing);
      await unmount(tester);
    });

    testWidgets('shows without the menu once the place is an entrance', (
      tester,
    ) async {
      await open(tester);

      final entrance = find.text(LocServ.inst.t('is_cave_entrance'));
      await tester.ensureVisible(entrance);
      await tester.tap(entrance);
      await tester.pumpAndSettle();
      await tester.tap(find.text(LocServ.inst.t('yes')));
      await settleWithRealTime(tester);

      expect(latitude(), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('shows from the start when the cave has an entrance with a '
        'position', (tester) async {
      await tester.runAsync(() async {
        caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
        await container
            .read(cavePlaceRepositoryProvider)
            .addCavePlaceFromCompanion(
              CavePlacesCompanion.insert(
                uuid: Uuid.v7(),
                title: 'Invented entrance',
                caveUuid: caveUuid,
                isEntrance: const Value(1),
                latitude: const Value(45.1),
                longitude: const Value(25.2),
              ),
            );
        await setAutoToursDisabled(true);
      });
      await openFor(tester);

      expect(latitude(), findsOneWidget);
      await unmount(tester);
    });

    test('the menu choice wins over the default', () {
      bool show(bool? choice, bool entrance, bool cave) =>
          shouldShowCoordinates(
            userChoice: choice,
            isEntrance: entrance,
            caveHasCoordinates: cave,
          );
      expect(show(null, false, false), isFalse);
      expect(show(null, true, false), isTrue);
      expect(show(null, false, true), isTrue);
      expect(show(false, true, true), isFalse);
      expect(show(true, false, false), isTrue);
    });
  });
}

/// Holds the insert of a new place while the test says so, as a slow phone
/// would.
class _HoldableInserts extends CavePlaceRepository {
  _HoldableInserts(super.db, super.currentUser, super.changeLogger);

  Completer<void>? _gate;

  void hold() => _gate = Completer<void>();

  void release() {
    final gate = _gate;
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  @override
  Future<Uuid> addCavePlaceFromCompanion(CavePlacesCompanion companion) async {
    await _gate?.future;
    return super.addCavePlaceFromCompanion(companion);
  }
}
