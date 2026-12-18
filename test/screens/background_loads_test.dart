import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/beacon_tag_edit_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/widgets/ftp_sync_drawer_card.dart';

import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// Reads that only decorate a screen — a tag's photo, the sync card of the
/// drawer — fail quietly: the screen still works and nothing is reported as
/// an unhandled error.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('background_loads_test');
    mockPathProvider(documents: root);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        ftpProfileRepositoryProvider.overrideWithValue(_UnreadableProfiles()),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  testWidgets('the sync card stays hidden when the profile cannot be read', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      container,
      const Scaffold(body: FtpSyncDrawerCard()),
    );

    expect(find.byType(Card), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tag editor opens when its photo cannot be looked up', (
    tester,
  ) async {
    // A file where the photo folder belongs: looking for a photo throws.
    File('${root.path}/beacon_photos').writeAsStringSync('not a folder');
    final item = await tester.runAsync(() async {
      final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
      final tag = await seedIBeacon(
        container,
        cave: cave,
        place: place,
        major: 21,
      );
      await container
          .read(beaconRepositoryProvider)
          .updateTagInfo(tag, title: 'Left door', notes: null);
      final all = await container
          .read(beaconRepositoryProvider)
          .getAllBeacons();
      return all.firstWhere((b) => b.beacon.uuid == tag);
    });

    await pumpScreen(tester, container, BeaconTagEditPage(item: item!));

    expect(find.text('Left door'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// A profile store whose read fails, as a locked database would.
class _UnreadableProfiles extends Fake implements FtpProfileRepository {
  @override
  Future<FtpProfile?> getDefaultProfile() async =>
      throw StateError('invented failure');
}
