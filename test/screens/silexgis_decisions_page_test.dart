import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/silexgis_decisions_page.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/model/sync_documents.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_removed_links.dart';

/// Going back to the server's version gives up the caver's own, so it is
/// asked first.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  final caveId = Uuid.v7();

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> pump(
    WidgetTester tester, {
    Map<String, Object?>? current,
    bool deletedOnServer = false,
    InMemoryRefreshTokenStore? tokens,
  }) async {
    container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        // The real one reaches for the platform keystore, which no test has.
        silexgisTokenStoreProvider.overrideWithValue(
          tokens ?? InMemoryRefreshTokenStore(),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(silexgisProfileRepositoryProvider)
        .save(
          const SilexgisProfile(
            profileUuid: 'p-1',
            displayName: 'Invented club',
            baseUrl: 'https://club.example.org',
            syncSetId: 'set-1',
          ),
        );
    await db
        .into(db.caves)
        .insert(
          CavesCompanion.insert(uuid: caveId, title: 'Edited underground'),
        );
    await container
        .read(silexgisLocalStateProvider)
        .writeRevision(
          'p-1',
          caveId,
          entityTable: 'caves',
          wireKind: 'cave',
          revision: '2026-10-01T08:00:00Z',
        );
    if (deletedOnServer) {
      await container
          .read(silexgisHeldRowsProvider)
          .recordDeletedOnServer('p-1', caveId, entityTable: 'caves');
      await container.read(silexgisLocalStateProvider).forgetRevisions(
        'p-1',
        <Uuid>[caveId],
      );
    } else {
      await container
          .read(silexgisHeldRowsProvider)
          .recordConflicts('p-1', <SilexgisConflictEntry>[
            SilexgisConflictEntry(
              section: SyncUploadSection.rows,
              entityUuid: caveId,
              entityTable: 'caves',
              wireKind: 'cave',
              code: 'sync.conflict',
              current: current,
            ),
          ]);
    }

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SilexgisDecisionsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<bool> stillToDecide() async =>
      (await container.read(silexgisHeldRowsProvider).readAll('p-1')).any(
        (held) => held.awaitsCaver,
      );

  testWidgets('cancelled, nothing changes', (tester) async {
    await pump(tester);

    await tester.tap(find.text('silexgis_decision_reread'));
    await tester.pumpAndSettle();
    expect(find.text('silexgis_review_use_server_title'), findsOneWidget);
    await tester.tap(find.text('cancel'));
    await tester.pumpAndSettle();

    expect(await tester.runAsync(stillToDecide), isTrue);
  });

  testWidgets('confirmed, the caver\'s version is given up', (tester) async {
    await pump(tester);

    await tester.tap(find.text('silexgis_decision_reread'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('silexgis_review_use_server'),
      ),
    );
    await tester.pumpAndSettle();

    expect(await tester.runAsync(stillToDecide), isFalse);
  });

  testWidgets('the confirmation shows what differs, phone against server', (
    tester,
  ) async {
    await pump(
      tester,
      current: <String, Object?>{
        'id': caveId.toString(),
        'kind': 'cave',
        'name': 'Theirs',
        'updatedAt': '2026-10-28T07:30:00Z',
      },
    );

    await tester.tap(find.text('silexgis_review_use_server'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    Finder inDialog(Finder finder) =>
        find.descendant(of: dialog, matching: finder);
    expect(inDialog(find.text('silexgis_compare_heading')), findsOneWidget);
    expect(inDialog(find.text('silexgis_compare_field_name')), findsOneWidget);
    expect(
      inDialog(find.text('silexgis_compare_phone: Edited underground')),
      findsOneWidget,
    );
    expect(
      inDialog(find.text('silexgis_compare_server: Theirs')),
      findsOneWidget,
    );
    // Only what differs: neither side has a description.
    expect(
      inDialog(find.text('silexgis_compare_field_description')),
      findsNothing,
    );
    expect(find.text('silexgis_compare_no_server_copy'), findsNothing);

    await tester.tap(find.text('cancel'));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(stillToDecide), isTrue);
  });

  testWidgets('without the server\'s version, the confirmation says so', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('silexgis_decision_reread'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('silexgis_compare_no_server_copy'),
      ),
      findsOneWidget,
    );
    expect(find.text('silexgis_compare_heading'), findsNothing);
  });

  testWidgets('sending mine anyway says what it overwrites, and asks first', (
    tester,
  ) async {
    await pump(
      tester,
      current: <String, Object?>{
        'id': caveId.toString(),
        'name': 'Theirs',
        'updatedAt': '2026-10-28T07:30:00Z',
      },
    );

    await tester.tap(find.text('silexgis_review_send_mine'));
    await tester.pumpAndSettle();
    expect(find.text('silexgis_review_send_mine_title'), findsOneWidget);
    expect(find.text('silexgis_review_send_mine_body'), findsOneWidget);
    await tester.tap(find.text('cancel'));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(stillToDecide), isTrue);

    await tester.tap(find.text('silexgis_review_send_mine'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('silexgis_review_send_mine'),
      ),
    );
    await tester.pumpAndSettle();
    expect(await tester.runAsync(stillToDecide), isFalse);
  });

  testWidgets('while a sync runs, nothing can be decided', (tester) async {
    // A choice landing between a run's upload and its answers would be
    // undone by them, or undo them.
    final tokens = _HeldTokenStore();
    await tokens.write('p-1', 'refresh-token');
    await pump(tester, tokens: tokens);
    final release = tokens.hold = Completer<void>();
    final controller = container.read(silexgisSyncControllerProvider);
    final run = controller.syncDefault();
    for (var i = 0; i < 40 && !controller.isRunning; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(controller.isRunning, isTrue);

    final reread = find.ancestor(
      of: find.text('silexgis_decision_reread'),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );
    expect(tester.widget<ButtonStyleButton>(reread).onPressed, isNull);
    expect(find.text('silexgis_available_after_sync'), findsOneWidget);

    release.complete();
    await tester.runAsync(() => run);
    await tester.pumpAndSettle();
    expect(tester.widget<ButtonStyleButton>(reread).onPressed, isNotNull);
    expect(find.text('silexgis_available_after_sync'), findsNothing);
  });

  group('a cave deleted on the server', () {
    Future<void> confirm(WidgetTester tester, String action) async {
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(action),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('kept, after being told an edit sends it again as new', (
      tester,
    ) async {
      await pump(tester, deletedOnServer: true);

      await tester.tap(find.text('silexgis_review_keep_mine'));
      await tester.pumpAndSettle();
      expect(find.text('silexgis_decision_keep_title'), findsOneWidget);
      expect(find.text('silexgis_decision_keep_body'), findsOneWidget);
      await confirm(tester, 'silexgis_review_keep_mine');

      expect(await tester.runAsync(stillToDecide), isFalse);
      // Still listed, kept, and it can still be sent again.
      expect(
        find.textContaining('silexgis_decision_kept_here'),
        findsOneWidget,
      );
      expect(find.text('silexgis_review_keep_mine'), findsNothing);
      expect(find.text('silexgis_review_send_again'), findsOneWidget);
    });

    testWidgets('sent again as new, after saying what that does', (
      tester,
    ) async {
      await pump(tester, deletedOnServer: true);

      await tester.tap(find.text('silexgis_review_send_again'));
      await tester.pumpAndSettle();
      expect(find.text('silexgis_review_send_again_title'), findsOneWidget);
      expect(find.text('silexgis_review_send_again_body'), findsOneWidget);
      await confirm(tester, 'silexgis_review_send_again');

      final caves = await tester.runAsync(() => db.select(db.caves).get());
      expect(caves!.single.uuid, isNot(caveId));
      expect(find.text('silexgis_review_none'), findsOneWidget);
    });
  });

  testWidgets('a photo an archive hung again where the server took it off '
      'says what each choice does to it', (tester) async {
    await pump(tester);
    final photo = Uuid.v7();
    await container.read(silexgisHeldRowsProvider).clear(
      'p-1',
      SyncUploadSection.rows,
      <Uuid>[caveId],
    );
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: photo,
            title: 'intrare.jpg',
            fileName: 'documentation_files/intrare.jpg',
            fileSize: 10,
            fileType: 'photo',
          ),
        );
    await db
        .into(db.documentationFilesToGeofeatures)
        .insert(
          DocumentationFilesToGeofeaturesCompanion.insert(
            uuid: Uuid.v7(),
            geofeatureType: GeofeatureType.cave.dbValue,
            documentationFileUuid: photo,
            geofeatureUuid: Value(caveId),
          ),
        );
    await SilexgisRemovedLinks.remember(
      container.read(silexgisHeldRowsProvider),
      'p-1',
      linkId: Uuid.v7().toString(),
      documentUuid: photo,
      targetKind: SyncDocumentLink.targetFeature,
      targetId: caveId,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SilexgisDecisionsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('silexgis_decision_returned'), findsOneWidget);

    await tester.tap(find.text('silexgis_review_send_again'));
    await tester.pumpAndSettle();
    expect(find.text('silexgis_review_send_again_link_body'), findsOneWidget);
    await tester.tap(find.text('cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('silexgis_review_delete'));
    await tester.pumpAndSettle();
    expect(find.text('silexgis_decision_returned_link_body'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('silexgis_review_delete'),
      ),
    );
    await tester.pumpAndSettle();
    final left = await tester.runAsync(
      () async => (
        await db.select(db.documentationFilesToGeofeatures).get(),
        await db.select(db.documentationFiles).get(),
      ),
    );
    expect(left!.$1, isEmpty);
    expect(left.$2, hasLength(1));
  });

  testWidgets('deleting a document says the caver\'s own file stays', (
    tester,
  ) async {
    await pump(tester);
    final id = Uuid.v7();
    await tester.runAsync(() async {
      await db
          .into(db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: id,
              title: 'Invented sketch',
              fileName: 'documentation_files/doc_1_invented.jpg',
              fileSize: 1,
              fileType: 'photo',
            ),
          );
      await container
          .read(silexgisHeldRowsProvider)
          .recordRefused('p-1', <SilexgisRefusedEntry>[
            SilexgisRefusedEntry(
              section: SyncUploadSection.documents,
              entityUuid: id,
              entityTable: 'documentation_files',
              wireKind: 'document',
              code: 'validation.invalid',
            ),
          ]);
    });
    // The page reads its list when it opens.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SilexgisDecisionsPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('silexgis_review_delete'));
    await tester.tap(find.text('silexgis_review_delete'));
    await tester.pumpAndSettle();

    expect(find.text('silexgis_review_delete_document_body'), findsOneWidget);
    expect(find.text('silexgis_review_delete_body'), findsNothing);
  });
}

/// A keystore that holds every read until [hold] completes, so a run stays in
/// progress for as long as a test needs.
class _HeldTokenStore extends InMemoryRefreshTokenStore {
  Completer<void>? hold;

  @override
  Future<String?> read(String profileUuid) async {
    await hold?.future;
    return super.read(profileUuid);
  }
}
