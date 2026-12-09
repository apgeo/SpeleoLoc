import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/documentation_repository.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_capabilities.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_survey_models.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_links_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_planner.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_run.dart';
import 'package:speleoloc/services/silexgis/silexgis_documents_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_sending_gate.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_stager.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_http.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_staged_upload_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/silexgis/silexgis_transfer_api.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_runner.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/clock.dart';

import 'scripted_client.dart';
import 'token_source.dart';

/// Photos and documents up: which files go, what each row says, and what is
/// kept of each answer. Rule 13 is the thread through it — a copy the server
/// handed down without its location, or drew smaller, never goes up as bytes.
void main() {
  const profile = 'p-1';
  const setId = 'set-1';
  const transferId = 'transfer-1';
  const capabilities = SilexgisCapabilities(
    contractVersion: 1,
    pageSizeMax: 500,
    uploadRowsMax: 500,
    features: <String>['download', 'upload', 'documents', 'documentUpload'],
  );
  final clock = FakeClock(DateTime.utc(2026, 10, 28, 8));
  final uploadPath = SilexgisContract.uploadPath(setId);

  late Directory base;
  late AppDatabase db;
  late SilexgisLocalStateRepository localState;
  late SilexgisHeldRowRepository heldRows;
  late SilexgisFileCopyRepository copies;
  late SilexgisStagedUploadRepository staged;
  late SilexgisServerLinkRepository serverLinks;
  late SilexgisDocumentCatalogueRepository catalogue;

  final caveId = Uuid.v7();

  setUp(() async {
    base = await Directory.systemTemp.createTemp('silexgis_docs_up_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    localState = SilexgisLocalStateRepository(db, clock: clock);
    heldRows = SilexgisHeldRowRepository(db, clock: clock);
    copies = SilexgisFileCopyRepository(db, clock: clock);
    staged = SilexgisStagedUploadRepository(db, clock: clock);
    serverLinks = SilexgisServerLinkRepository(db, clock: clock);
    catalogue = SilexgisDocumentCatalogueRepository(db);

    // A cave the installation holds, as last agreed.
    final t0 = clock.nowMs();
    await db
        .into(db.caves)
        .insert(Cave(uuid: caveId, title: 'Invented', updatedAt: t0));
    await localState.writeRevision(
      profile,
      caveId,
      entityTable: 'caves',
      wireKind: 'cave',
      revision: '2026-10-27T10:00:00Z',
      localUpdatedAt: t0,
    );
  });
  tearDown(() async {
    await db.close();
    await base.delete(recursive: true);
  });

  /// A documentation file with invented bytes, hung on [target].
  Future<(Uuid, List<int>)> photo(
    String name, {
    Uuid? target,
    String? description,
    String fileType = 'photo',
  }) async {
    final id = Uuid.v7();
    final bytes = utf8.encode('invented picture $name');
    final relPath = 'documentation_files/doc_1761000000000_$name';
    final file = File('${base.path}/$relPath');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    final now = clock.nowMs();
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: id,
            title: name,
            fileName: relPath,
            fileSize: bytes.length,
            fileType: fileType,
          ).copyWith(
            description: Value(description),
            fileHash: Value(sha256.convert(bytes).toString()),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    await db
        .into(db.documentationFilesToGeofeatures)
        .insert(
          DocumentationFilesToGeofeaturesCompanion.insert(
            uuid: Uuid.v7(),
            geofeatureType: 'cave',
            documentationFileUuid: id,
            geofeatureUuid: Value(target ?? caveId),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    return (id, bytes);
  }

  /// [id] as the installation holds it, agreed at the row's current stamp.
  Future<void> agreed(Uuid id, {String revision = 'r-1'}) async {
    final row = await (db.select(
      db.documentationFiles,
    )..where((t) => t.uuid.equalsValue(id))).getSingle();
    await localState.writeRevision(
      profile,
      id,
      entityTable: 'documentation_files',
      wireKind: 'document',
      revision: revision,
      localUpdatedAt: row.updatedAt,
    );
    await serverLinks.record(
      profile,
      SilexgisServerLinkEntry(
        documentUuid: id,
        targetKind: 'feature',
        targetId: caveId,
        linkId: 'link-of-$id',
      ),
    );
  }

  Future<void> editCaption(Uuid id, String caption) async {
    clock.advance(const Duration(minutes: 1));
    await (db.update(
      db.documentationFiles,
    )..where((t) => t.uuid.equalsValue(id))).write(
      DocumentationFilesCompanion(
        description: Value(caption),
        updatedAt: Value(clock.nowMs()),
      ),
    );
  }

  ScriptedResponse answer({
    List<Map<String, Object?>>? documents,
    List<Map<String, Object?>>? links,
  }) => ScriptedResponse.json(
    path: uploadPath,
    json: <String, Object?>{
      'batchId': 'b',
      'importBatchId': 'i',
      'replayed': false,
      'written': 0,
      'refused': 0,
      'rows': const <Object?>[],
      'conflicts': const <Object?>[],
      'duplicates': const <Object?>[],
      'documents': ?documents,
      'documentLinks': ?links,
    },
  );

  Map<String, Object?> verdict(
    String id,
    String status, {
    String? code,
    String? revision,
    String? reviewId,
  }) => <String, Object?>{
    'id': id,
    'status': status,
    'revision': revision ?? (code == null ? '2026-10-28T08:00:00Z' : null),
    'code': code,
    'detail': null,
    'reviewId': ?reviewId,
  };

  /// The transfer routes for one file of [bytes], sent whole.
  List<ScriptedResponse> staging(List<int> bytes, {String id = transferId}) {
    final path = SilexgisContract.fileUploadPath(id);
    return <ScriptedResponse>[
      ScriptedResponse.json(
        path: SilexgisContract.fileUploadsPath,
        status: 201,
        json: <String, Object?>{
          'id': id,
          'receivedBytes': 0,
          'chunkBytes': 8 * 1024 * 1024,
          'expiresAt': '2026-10-29T08:00:00Z',
        },
      ),
      ScriptedResponse.json(
        path: path,
        method: 'PUT',
        json: <String, Object?>{
          'id': id,
          'receivedBytes': bytes.length,
          'chunkBytes': 8 * 1024 * 1024,
        },
      ),
      ScriptedResponse.json(
        path: SilexgisContract.fileUploadCompletePath(id),
        json: <String, Object?>{
          'id': id,
          'sizeBytes': bytes.length,
          'sha256': sha256.convert(bytes).toString(),
          'mimeType': 'image/jpeg',
          'expiresAt': '2026-11-04T08:00:00Z',
        },
      ),
    ];
  }

  ScriptedResponse config() => ScriptedResponse.json(
    path: SilexgisContract.filesConfigPath,
    json: <String, Object?>{
      'maxUploadBytes': 1 << 30,
      'remainingBytes': null,
      'chunkBytes': 8 * 1024 * 1024,
    },
  );

  Future<(SilexgisUploadReport, SilexgisDocumentUploadRun)> run(
    ScriptedClient client, {
    SilexgisFileSendingGate gate = const SilexgisFilesAlwaysGo(),
    bool withPeople = false,
  }) async {
    final http = SilexgisHttp(
      baseUri: Uri.parse('https://club.example.org'),
      tokens: FixedTokenSource(),
      client: client,
    );
    final documents = SilexgisDocumentUploadRun();
    final report = await SilexgisUploadRunner(
      api: SilexgisSyncApi(http),
      builder: SilexgisUploadBuilder(
        db: db,
        localState: localState,
        heldRows: heldRows,
        profileUuid: profile,
      ),
      localState: localState,
      heldRows: heldRows,
      profileUuid: profile,
      parts: [
        SilexgisDocumentsUploadPart(
          planner: SilexgisDocumentUploadPlanner(
            db: db,
            localState: localState,
            heldRows: heldRows,
            copies: copies,
            staged: staged,
            catalogue: catalogue,
            serverLinks: serverLinks,
            profileUuid: profile,
          ),
          run: documents,
          stager: SilexgisFileStager(
            api: SilexgisTransferApi(http),
            staged: staged,
            profileUuid: profile,
            clock: clock,
          ),
          gate: gate,
          staged: staged,
          localState: localState,
          heldRows: heldRows,
          serverLinks: serverLinks,
          baseDir: () async => base,
          profileUuid: profile,
        ),
        SilexgisDocumentLinksUploadPart(
          run: documents,
          serverLinks: serverLinks,
          heldRows: heldRows,
          profileUuid: profile,
        ),
        if (withPeople)
          SilexgisPeopleUploadPart(
            db: db,
            people: SilexgisPeopleRepository(db, clock: clock),
            profileUuid: profile,
          ),
      ],
    ).run(setId, capabilities: capabilities);
    return (report, documents);
  }

  List<Map<String, Object?>> sentSection(
    ScriptedClient client,
    SyncUploadSection section,
  ) => <Map<String, Object?>>[
    for (final r in client.sent.where((r) => r.url.path == uploadPath))
      for (final item in (r.jsonBody[section.wireName] as List? ?? const []))
        item as Map<String, Object?>,
  ];

  bool touchedTransfers(ScriptedClient client) =>
      client.sent.any((r) => r.url.path.startsWith('/api/v1/files/'));

  group('a photo of the caver\'s own', () {
    test('goes with a description of the phone user who took it', () async {
      final author = Uuid.v7();
      await db
          .into(db.users)
          .insert(UsersCompanion.insert(uuid: author, username: 'invented'));
      final (id, bytes) = await photo('IMG_0002.jpg');
      await (db.update(db.documentationFiles)
            ..where((t) => t.uuid.equalsValue(id)))
          .write(DocumentationFilesCompanion(createdByUserUuid: Value(author)));
      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        ScriptedResponse.json(
          path: uploadPath,
          json: <String, Object?>{
            'batchId': 'b',
            'importBatchId': 'i',
            'replayed': false,
            'written': 0,
            'refused': 0,
            'rows': const <Object?>[],
            'conflicts': const <Object?>[],
            'duplicates': const <Object?>[],
            'people': <Map<String, Object?>>[
              verdict(author.toString(), 'created'),
            ],
            'documents': <Map<String, Object?>>[
              verdict(id.toString(), 'created'),
            ],
            'documentLinks': <Map<String, Object?>>[
              verdict('link-9', 'created'),
            ],
          },
        ),
      ]);

      await run(client, withPeople: true);

      final document = sentSection(client, SyncUploadSection.documents).single;
      expect(document['createdByDeviceUserId'], author.toString());
      final person = sentSection(client, SyncUploadSection.people).single;
      expect(person['deviceUserId'], author.toString());
      expect(person.containsKey('caverId'), isFalse);
    });

    test('goes up with its bytes and its link, and is kept as sent', () async {
      final (id, bytes) = await photo('IMG_0001.jpg', description: 'Shaft');
      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'created')],
          links: <Map<String, Object?>>[verdict('link-9', 'created')],
        ),
      ]);

      final (report, documents) = await run(client);

      expect(report.refusals, isEmpty);
      expect(documents.files.staged, 1);
      final row = sentSection(client, SyncUploadSection.documents).single;
      expect(row['id'], id.toString());
      expect(row['stagedUploadId'], transferId);
      expect(row['sha256'], sha256.convert(bytes).toString());
      expect(row['sizeBytes'], bytes.length);
      expect(row['fileName'], 'IMG_0001.jpg');
      expect(row['title'], 'IMG_0001.jpg');
      expect(row['description'], 'Shaft');
      expect(row.containsKey('baseRevision'), isFalse);
      // The row was made when the file came onto the device; that is not
      // when it was captured, so no capture time is claimed.
      expect(row.containsKey('capturedAt'), isFalse);
      final link = sentSection(client, SyncUploadSection.documentLinks).single;
      expect(link, <String, Object?>{
        'documentId': id.toString(),
        'target': <String, Object?>{'kind': 'feature', 'id': caveId.toString()},
        'deleted': false,
      });
      // Its bytes stand for the document now, and the link is the server's.
      expect(
        (await localState.readRevisions(profile))[id]!.revision,
        '2026-10-28T08:00:00Z',
      );
      expect(
        (await staged.read(profile, id))!.state,
        SilexgisStagedState.adopted,
      );
      expect(
        (await serverLinks.readAll(profile))[(id, caveId)]!.linkId,
        'link-9',
      );
    });

    test('whose answer was lost goes again as it went, link and all, under '
        'the same identifier', () async {
      final (id, bytes) = await photo('IMG_0005.jpg', description: 'Shaft');
      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        // Lost on the way back: what answers is not this API.
        ScriptedResponse(path: uploadPath, status: 502, body: '<html>'),
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'created')],
          links: <Map<String, Object?>>[verdict('link-9', 'created')],
        ),
      ]);

      await expectLater(run(client), throwsA(anything));
      final (report, _) = await run(client);

      expect(report.refusals, isEmpty);
      expect(client.isExhausted, isTrue);
      final uploads = client.sent.where((r) => r.url.path == uploadPath);
      expect(uploads, hasLength(2));
      expect(uploads.last.jsonBody, uploads.first.jsonBody);
      expect(
        (await localState.readRevisions(profile))[id]!.revision,
        '2026-10-28T08:00:00Z',
      );
      expect(
        (await staged.read(profile, id))!.state,
        SilexgisStagedState.adopted,
      );
      expect(
        (await serverLinks.readAll(profile))[(id, caveId)]!.linkId,
        'link-9',
      );
      expect(await localState.readUploadAttempts(profile, setId), isEmpty);
    });

    test('a survey model goes up filed as survey data', () async {
      final (id, bytes) = await photo('cave.lox', fileType: 'survey_model');
      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'created')],
          links: <Map<String, Object?>>[verdict('link-9', 'created')],
        ),
      ]);

      await run(client);

      final link = sentSection(client, SyncUploadSection.documentLinks).single;
      expect(link['role'], 'surveyData');
    });

    test('a server\'s survey model held here never goes back up', () async {
      final (id, _) = await photo('cave.lox', fileType: 'survey_model');
      await SilexgisSurveyModelRepository(db).record(
        profile,
        Uuid.v7(),
        caveId,
        id,
        const SyncSurveyModel(
          id: 'unused',
          caveId: 'unused',
          documentId: 'unused',
          format: 'lox',
        ),
      );
      final client = ScriptedClient(<ScriptedResponse>[]);

      final (report, _) = await run(client);

      expect(report.isEmpty, isTrue);
      expect(client.sent, isEmpty);
    });

    test('hung on nothing the installation holds, stays here', () async {
      await photo('elsewhere.jpg', target: Uuid.v7());
      final client = ScriptedClient(<ScriptedResponse>[]);

      final (report, _) = await run(client);

      expect(report.isEmpty, isTrue);
      expect(client.sent, isEmpty);
    });

    test('a caption edit sends no bytes', () async {
      final (id, bytes) = await photo('IMG_0002.jpg');
      await agreed(id);
      await staged.write(
        profile,
        SilexgisStagedFile(
          documentUuid: id,
          sha256: sha256.convert(bytes).toString(),
          sizeBytes: bytes.length,
          state: SilexgisStagedState.adopted,
          transferId: transferId,
        ),
      );
      await editCaption(id, 'Looking down');
      final client = ScriptedClient(<ScriptedResponse>[
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'updated')],
        ),
      ]);

      await run(client);

      expect(touchedTransfers(client), isFalse);
      final row = sentSection(client, SyncUploadSection.documents).single;
      expect(row['baseRevision'], 'r-1');
      expect(row['description'], 'Looking down');
      expect(row.containsKey('stagedUploadId'), isFalse);
      // No revision of the bytes is known here, so the hash says they are
      // the same.
      expect(row['sha256'], sha256.convert(bytes).toString());
      expect(sentSection(client, SyncUploadSection.documentLinks), isEmpty);
    });

    test('a rename goes as an edit of the title, without bytes', () async {
      final (id, bytes) = await photo('IMG_0003.jpg');
      await agreed(id);
      await staged.write(
        profile,
        SilexgisStagedFile(
          documentUuid: id,
          sha256: sha256.convert(bytes).toString(),
          sizeBytes: bytes.length,
          state: SilexgisStagedState.adopted,
          transferId: transferId,
        ),
      );
      late ChangeLogger logger;
      final currentUser = CurrentUserService(
        db,
        UserRepository(db, () => logger),
        ConfigurationRepository(db),
      );
      await currentUser.initialize();
      logger = ChangeLogger(db, currentUser, clock: clock);
      clock.advance(const Duration(minutes: 1));
      await DocumentationRepository(
        db,
        logger,
        currentUser,
        clock: clock,
      ).renameDocumentationFile(uuid: id, title: 'Junction from below');
      final client = ScriptedClient(<ScriptedResponse>[
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'updated')],
        ),
      ]);

      await run(client);

      expect(touchedTransfers(client), isFalse);
      final row = sentSection(client, SyncUploadSection.documents).single;
      expect(row['id'], id.toString());
      expect(row['baseRevision'], 'r-1');
      expect(row['title'], 'Junction from below');
      expect(row.containsKey('stagedUploadId'), isFalse);
      expect(row.containsKey('fileName'), isFalse);
    });

    test('one the server no longer has goes again with its links', () async {
      // Undone on the server, the document took its links with it.
      final (id, bytes) = await photo('IMG_0004.jpg');
      await agreed(id);
      await staged.write(
        profile,
        SilexgisStagedFile(
          documentUuid: id,
          sha256: sha256.convert(bytes).toString(),
          sizeBytes: bytes.length,
          state: SilexgisStagedState.adopted,
          transferId: transferId,
        ),
      );
      await editCaption(id, 'Looking up');
      await run(
        ScriptedClient(<ScriptedResponse>[
          answer(
            documents: <Map<String, Object?>>[
              verdict(
                id.toString(),
                'rejected',
                code: SilexgisCodes.rowNotFound,
              ),
            ],
          ),
        ]),
      );

      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'created')],
          links: <Map<String, Object?>>[verdict('link-2', 'created')],
        ),
      ]);
      await run(client);

      final row = sentSection(client, SyncUploadSection.documents).single;
      expect(row['baseRevision'], isNull);
      final link = sentSection(client, SyncUploadSection.documentLinks).single;
      expect(link['documentId'], id.toString());
      expect((link['target']! as Map)['id'], caveId.toString());
    });

    test(
      'bytes the server lost are staged again and the row sent once more',
      () async {
        final (id, bytes) = await photo('IMG_0003.jpg');
        final client = ScriptedClient(<ScriptedResponse>[
          config(),
          ...staging(bytes),
          answer(
            documents: <Map<String, Object?>>[
              verdict(
                id.toString(),
                'rejected',
                code: SilexgisCodes.fileBytesMissing,
              ),
            ],
            links: <Map<String, Object?>>[
              verdict(
                id.toString(),
                'rejected',
                code: SilexgisCodes.documentUnavailable,
              ),
            ],
          ),
          ...staging(bytes, id: 'transfer-2'),
          answer(
            documents: <Map<String, Object?>>[
              verdict(id.toString(), 'created'),
            ],
            links: <Map<String, Object?>>[verdict('link-9', 'created')],
          ),
        ]);

        final (report, _) = await run(client);

        expect(report.refusals, isEmpty);
        final rows = sentSection(client, SyncUploadSection.documents);
        expect(rows.map((r) => r['stagedUploadId']), <String>[
          transferId,
          'transfer-2',
        ]);
        expect(
          sentSection(client, SyncUploadSection.documentLinks),
          hasLength(2),
        );
        expect(client.isExhausted, isTrue);
      },
    );
  });

  group('rule 13: a copy the server handed down', () {
    test('without location, never goes up as bytes', () async {
      final (id, _) = await photo('location_free.jpg');
      await copies.register(
        SilexgisFileCopyEntry(
          documentUuid: id,
          heldAs: SilexgisHeldAs.locationFree,
          origin: SilexgisCopyOrigin.server,
          versionId: 'version-7',
        ),
      );
      await agreed(id);
      await editCaption(id, 'Renamed here');
      final client = ScriptedClient(<ScriptedResponse>[
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'updated')],
        ),
      ]);

      await run(client);

      expect(touchedTransfers(client), isFalse);
      final row = sentSection(client, SyncUploadSection.documents).single;
      // A metadata edit only: the revision of the bytes, and no hash — the
      // copy's hash was never the stored file's.
      expect(row['baseVersionId'], 'version-7');
      expect(row.containsKey('stagedUploadId'), isFalse);
      expect(row.containsKey('sha256'), isFalse);
      expect(row.containsKey('sizeBytes'), isFalse);
      expect(row['description'], 'Renamed here');
    });

    test('drawn smaller, is never offered as a new document', () async {
      final (id, _) = await photo('rendition_480.jpg');
      await copies.register(
        SilexgisFileCopyEntry(
          documentUuid: id,
          heldAs: SilexgisHeldAs.rendition,
          origin: SilexgisCopyOrigin.server,
          rendition: 480,
        ),
      );
      final client = ScriptedClient(<ScriptedResponse>[]);

      final (report, _) = await run(client);

      expect(report.isEmpty, isTrue);
      expect(client.sent, isEmpty);
    });

    test('with no known revision, is not edited at all', () async {
      final (id, _) = await photo('location_free.jpg');
      await copies.register(
        SilexgisFileCopyEntry(
          documentUuid: id,
          heldAs: SilexgisHeldAs.locationFree,
          origin: SilexgisCopyOrigin.server,
        ),
      );
      await agreed(id);
      await editCaption(id, 'Renamed here');
      final client = ScriptedClient(<ScriptedResponse>[]);

      final (_, documents) = await run(client);

      expect(client.sent, isEmpty);
      expect(documents.keptBack, contains(id));
    });
  });

  group('a title cut to the phone\'s fifty characters', () {
    Future<Uuid> catalogued(String serverTitle) async {
      final (id, _) = await photo('cut.jpg');
      await (db.update(
        db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(id))).write(
        DocumentationFilesCompanion(title: Value(serverTitle.substring(0, 50))),
      );
      await db
          .into(db.silexgisDocument)
          .insert(
            SilexgisDocumentCompanion.insert(
              profileUuid: profile,
              documentId: id,
              title: serverTitle,
              fileKind: 'photo',
              reach: 'original',
              versionId: const Value('version-1'),
              sha256: Value(
                (await (db.select(
                  db.documentationFiles,
                )..where((t) => t.uuid.equalsValue(id))).getSingle()).fileHash,
              ),
            ),
          );
      await copies.register(
        SilexgisFileCopyEntry(
          documentUuid: id,
          heldAs: SilexgisHeldAs.original,
          origin: SilexgisCopyOrigin.server,
          versionId: 'version-1',
        ),
      );
      await agreed(id);
      return id;
    }

    test('is not sent back with a caption edit', () async {
      final id = await catalogued('T' * 70);
      await editCaption(id, 'A caption');
      final client = ScriptedClient(<ScriptedResponse>[
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'updated')],
        ),
      ]);

      await run(client);

      final row = sentSection(client, SyncUploadSection.documents).single;
      expect(row.containsKey('title'), isFalse);
      expect(row['baseVersionId'], 'version-1');
      // The server's own file, unchanged: no bytes and no hash needed.
      expect(row.containsKey('stagedUploadId'), isFalse);
      expect(row.containsKey('sha256'), isFalse);
    });

    test('a title the caver changed is sent', () async {
      final id = await catalogued('T' * 70);
      clock.advance(const Duration(minutes: 1));
      await (db.update(
        db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(id))).write(
        DocumentationFilesCompanion(
          title: const Value('Mine now'),
          updatedAt: Value(clock.nowMs()),
        ),
      );
      final client = ScriptedClient(<ScriptedResponse>[
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'updated')],
        ),
      ]);

      await run(client);

      expect(
        sentSection(client, SyncUploadSection.documents).single['title'],
        'Mine now',
      );
    });
  });

  group('removals', () {
    test(
      'a document removed here goes as a removal, and its link too',
      () async {
        final (id, _) = await photo('gone.jpg');
        await agreed(id);
        await db.delete(db.documentationFilesToGeofeatures).go();
        await db.delete(db.documentationFiles).go();
        final client = ScriptedClient(<ScriptedResponse>[
          answer(
            documents: <Map<String, Object?>>[
              verdict(
                id.toString(),
                'rejected',
                code: SilexgisCodes.rowDeleteForbidden,
              ),
            ],
            links: <Map<String, Object?>>[verdict('link-of-$id', 'deleted')],
          ),
        ]);

        final (report, _) = await run(client);

        expect(
          sentSection(client, SyncUploadSection.documents).single,
          <String, Object?>{
            'id': id.toString(),
            'baseRevision': 'r-1',
            'deleted': true,
          },
        );
        expect(
          sentSection(
            client,
            SyncUploadSection.documentLinks,
          ).single['deleted'],
          isTrue,
        );
        // The removal of the document is refused and reported; the link came
        // down all the same.
        expect(
          report.refusals.single.result.code,
          SilexgisCodes.rowDeleteForbidden,
        );
        expect(await serverLinks.readAll(profile), isEmpty);
      },
    );
  });

  group('a photo taken on a trip', () {
    /// A closed recording in the cave, with one scan, as the installation
    /// holds them — or, with [held] false, new to it.
    Future<(Uuid, Uuid)> trip({bool held = true}) async {
      final trip = Uuid.v7();
      final point = Uuid.v7();
      final now = clock.nowMs();
      await db
          .into(db.caveTrips)
          .insert(
            CaveTripsCompanion.insert(
              uuid: trip,
              caveUuid: caveId,
              title: 'Invented trip',
              tripStartedAt: now,
            ).copyWith(updatedAt: Value(now)),
          );
      await db
          .into(db.caveTripPoints)
          .insert(
            CaveTripPointsCompanion.insert(
              uuid: point,
              caveTripUuid: trip,
              scannedAt: now,
            ).copyWith(updatedAt: Value(now)),
          );
      if (held) {
        for (final (id, table) in <(Uuid, String)>[
          (trip, 'cave_trips'),
          (point, 'cave_trip_points'),
        ]) {
          await localState.writeRevision(
            profile,
            id,
            entityTable: table,
            revision: 'r-trip',
            localUpdatedAt: now,
          );
        }
      }
      return (trip, point);
    }

    /// A photo hung on nothing the installation holds but [trip] and [scan].
    Future<(Uuid, List<int>)> tripPhoto(
      String name, {
      Uuid? trip,
      Uuid? scan,
    }) async {
      final photoOf = await photo(name, target: Uuid.v7());
      if (trip != null) {
        await db
            .into(db.documentationFilesToCaveTrips)
            .insert(
              DocumentationFilesToCaveTripsCompanion.insert(
                uuid: Uuid.v7(),
                documentationFileUuid: photoOf.$1,
                caveTripUuid: trip,
              ).copyWith(createdAt: Value(clock.nowMs())),
            );
      }
      if (scan != null) {
        await db
            .into(db.documentationFilesToCaveTripPoints)
            .insert(
              DocumentationFilesToCaveTripPointsCompanion.insert(
                uuid: Uuid.v7(),
                documentationFileUuid: photoOf.$1,
                caveTripPointUuid: scan,
              ).copyWith(createdAt: Value(clock.nowMs())),
            );
      }
      return photoOf;
    }

    test('hangs on its recording and its scan', () async {
      final (recording, scan) = await trip();
      final (id, bytes) = await tripPhoto(
        'IMG_0002.jpg',
        trip: recording,
        scan: scan,
      );
      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'created')],
          links: <Map<String, Object?>>[
            verdict('link-r', 'created'),
            verdict('link-s', 'created'),
          ],
        ),
      ]);

      final (report, _) = await run(client);

      expect(report.refusals, isEmpty);
      expect(
        sentSection(client, SyncUploadSection.documents).single['id'],
        id.toString(),
      );
      final links = sentSection(client, SyncUploadSection.documentLinks);
      expect(links.map((l) => l['target']), <Object?>[
        <String, Object?>{'kind': 'tripRecording', 'id': recording.toString()},
        <String, Object?>{'kind': 'tripPoint', 'id': scan.toString()},
      ]);
      // No role: the server derives it from where the photo hangs.
      expect(links.every((l) => !l.containsKey('role')), isTrue);
      final held = await serverLinks.readAll(profile);
      expect(held[(id, recording)]!.linkId, 'link-r');
      expect(held[(id, scan)]!.targetKind, 'tripPoint');
    });

    test('goes with a recording sent in the same upload', () async {
      final (recording, _) = await trip(held: false);
      final (id, _) = await tripPhoto('IMG_0003.jpg', trip: recording);
      final planner = SilexgisDocumentUploadPlanner(
        db: db,
        localState: localState,
        heldRows: heldRows,
        copies: copies,
        staged: staged,
        catalogue: catalogue,
        serverLinks: serverLinks,
        profileUuid: profile,
      );

      final alone = await planner.plan(SilexgisUploadContext());
      expect(alone.documents, isEmpty);
      expect(alone.links, isEmpty);

      final withTrip = await planner.plan(
        SilexgisUploadContext()..tripsSent.add(recording),
      );
      expect(withTrip.documents.single.id, id);
      final link = withTrip.links.single;
      expect(link.targetKind, 'tripRecording');
      expect(link.targetId, recording);
      expect(link.local!.table, 'documentation_files_to_cave_trips');
    });
  });

  group('held for a reviewer', () {
    test('a held document and link are not sent again unedited', () async {
      final (id, bytes) = await photo('held.jpg');
      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        answer(
          documents: <Map<String, Object?>>[
            verdict(id.toString(), 'held', revision: '', reviewId: 'rev-1'),
          ],
          links: <Map<String, Object?>>[
            verdict(id.toString(), 'held', revision: '', reviewId: 'rev-2'),
          ],
        ),
      ]);

      final (report, _) = await run(client);
      expect(report.held, 2);
      expect(
        (await heldRows.readSection(
          profile,
          SyncUploadSection.documents,
        ))[id]!.reviewId,
        'rev-1',
      );
      // The staged bytes wait on the server with the proposal.
      expect(
        (await staged.read(profile, id))!.state,
        SilexgisStagedState.staged,
      );

      final again = ScriptedClient(<ScriptedResponse>[]);
      final (second, _) = await run(again);
      expect(second.isEmpty, isTrue);
    });
  });

  group('files kept for another network', () {
    test('wait, while a row with no file still goes', () async {
      final (waiting, _) = await photo('new.jpg');
      final (edited, bytes) = await photo('known.jpg');
      await agreed(edited);
      await staged.write(
        profile,
        SilexgisStagedFile(
          documentUuid: edited,
          sha256: sha256.convert(bytes).toString(),
          sizeBytes: bytes.length,
          state: SilexgisStagedState.adopted,
        ),
      );
      await editCaption(edited, 'Still goes');
      final client = ScriptedClient(<ScriptedResponse>[
        answer(
          documents: <Map<String, Object?>>[
            verdict(edited.toString(), 'updated'),
          ],
        ),
      ]);

      final (_, documents) = await run(client, gate: _NotNow());

      expect(touchedTransfers(client), isFalse);
      expect(
        sentSection(client, SyncUploadSection.documents).map((r) => r['id']),
        <String>[edited.toString()],
      );
      // Its link waits with it.
      expect(sentSection(client, SyncUploadSection.documentLinks), isEmpty);
      expect(documents.keptBack, contains(waiting));
      expect(documents.files.waitingForNetwork, 1);
    });

    test('are weighed by size, before any of them is read', () async {
      // A file that waits is not hashed: on a large video that is seconds of
      // work for nothing. A file not matching its row is only found when
      // read, so here it waits like any other.
      final (id, bytes) = await photo('unread.jpg');
      await (db.update(
        db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(id))).write(
        DocumentationFilesCompanion(
          fileHash: Value(sha256.convert(utf8.encode('other')).toString()),
        ),
      );
      final gate = _NotNow();

      final (_, documents) = await run(
        ScriptedClient(<ScriptedResponse>[]),
        gate: gate,
      );

      expect(gate.asked, <(int, int)>[(1, bytes.length)]);
      expect(documents.files.waitingForNetwork, 1);
      expect(documents.files.notMatching, 0);
      expect(documents.keptBack, contains(id));
    });
  });

  test('bytes staged for a document thrown away here are withdrawn', () async {
    final gone = Uuid.v7();
    await staged.write(
      profile,
      SilexgisStagedFile(
        documentUuid: gone,
        sha256: 'a' * 64,
        sizeBytes: 1,
        state: SilexgisStagedState.staged,
        transferId: transferId,
        expiresAt: '2026-11-04T08:00:00Z',
      ),
    );
    await staged.abandon(profile, gone);
    final client = ScriptedClient(<ScriptedResponse>[
      ScriptedResponse(
        path: SilexgisContract.fileUploadPath(transferId),
        method: 'DELETE',
        status: 204,
      ),
    ]);

    await run(client);

    expect(client.sent.map((r) => r.method), contains('DELETE'));
    expect(await staged.read(profile, gone), isNull);
  });

  group('a row naming a file outside the documentation folder', () {
    test('sends no bytes for it and counts it as missing', () async {
      // Synced rows come from other devices; one naming the live database or
      // a parent folder must never get that file uploaded as a document.
      final (atRoot, _) = await photo('root.jpg');
      final (escaping, _) = await photo('escape.jpg');
      final (backOut, _) = await photo('back.jpg');
      final (absolute, _) = await photo('absolute.jpg');
      final outside = File('${base.path}_outside.sqlite');
      await File('${base.path}/speleo_loc.sqlite').writeAsString('database');
      await outside.writeAsString('outside');
      addTearDown(() async {
        if (await outside.exists()) await outside.delete();
      });
      for (final (id, name) in <(Uuid, String)>[
        (atRoot, 'speleo_loc.sqlite'),
        (escaping, '../${outside.uri.pathSegments.last}'),
        (backOut, 'documentation_files/../speleo_loc.sqlite'),
        (absolute, outside.path),
      ]) {
        await (db.update(db.documentationFiles)
              ..where((t) => t.uuid.equalsValue(id)))
            .write(DocumentationFilesCompanion(fileName: Value(name)));
      }

      final client = ScriptedClient(<ScriptedResponse>[]);
      final (_, documents) = await run(client);

      expect(touchedTransfers(client), isFalse);
      expect(sentSection(client, SyncUploadSection.documents), isEmpty);
      expect(
        documents.keptBack,
        containsAll(<Uuid>[atRoot, escaping, backOut, absolute]),
      );
      expect(documents.files.missing, 4);
    });

    test(
      'sends no bytes for a file that is not the one the row describes',
      () async {
        // A row from another device can name a real documentation file
        // with another document's hash; what goes up should be what the
        // row says it is.
        final (id, _) = await photo('swapped.jpg');
        await (db.update(
          db.documentationFiles,
        )..where((t) => t.uuid.equalsValue(id))).write(
          DocumentationFilesCompanion(
            fileHash: Value(sha256.convert(utf8.encode('other')).toString()),
          ),
        );

        final client = ScriptedClient(<ScriptedResponse>[]);
        final (_, documents) = await run(client);

        expect(touchedTransfers(client), isFalse);
        expect(sentSection(client, SyncUploadSection.documents), isEmpty);
        expect(documents.keptBack, contains(id));
        expect(documents.files.notMatching, 1);
      },
    );

    test('sends a file whose row records no hash', () async {
      final (id, bytes) = await photo('unhashed.jpg');
      await (db.update(db.documentationFiles)
            ..where((t) => t.uuid.equalsValue(id)))
          .write(const DocumentationFilesCompanion(fileHash: Value(null)));
      final client = ScriptedClient(<ScriptedResponse>[
        config(),
        ...staging(bytes),
        answer(
          documents: <Map<String, Object?>>[verdict(id.toString(), 'created')],
        ),
      ]);

      final (_, documents) = await run(client);

      expect(documents.keptBack, isNot(contains(id)));
      expect(documents.files.notMatching, 0);
      expect(
        sentSection(client, SyncUploadSection.documents).single['sha256'],
        sha256.convert(bytes).toString(),
      );
    });
  });
}

class _NotNow implements SilexgisFileSendingGate {
  _NotNow();

  /// The files and bytes of each question, in order.
  final List<(int, int)> asked = <(int, int)>[];

  @override
  Future<bool> mayFilesGo({required int files, required int bytes}) async {
    asked.add((files, bytes));
    return false;
  }
}
