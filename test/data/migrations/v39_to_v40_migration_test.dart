import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_stream.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';

import '../../support/schema_snapshots.dart';

/// Functional coverage for the step from 39 to 40: the survey models already
/// recorded stay, with no placement yet, and the stream's position stays too:
/// whether it is to be read again is for the first run against a server that
/// sends placements to find out. Values are invented.
void main() {
  late Directory tmp;
  late AppDatabase db;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('v39_to_v40_');
    final file = createDatabaseAtVersion(
      p.join(tmp.path, 'speleo_loc.sqlite'),
      39,
      seed: (d) => d
        ..execute(
          'INSERT INTO silexgis_survey_model '
          '(profile_uuid, model_id, cave_id, document_id, version_id, name, '
          'format, is_current, size_bytes, sha256, revision, '
          'fetched_version_id) '
          "VALUES ('p-1', randomblob(16), randomblob(16), randomblob(16), 'v-1', 'Invented', 'lox', 1, "
          "29, 'ab', '2026-11-01T12:00:00Z', 'v-1')",
        )
        ..execute(
          'INSERT INTO silexgis_stream_cursor '
          '(profile_uuid, set_id, stream, cursor, set_revision) '
          "VALUES ('p-1', 'set-1', 'survey-models', 'past-them', 4)",
        ),
    );
    db = AppDatabase.forTesting(NativeDatabase(file));
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('keeps the recorded models, with no placement', () async {
    final model = await db.select(db.silexgisSurveyModel).getSingle();
    expect(model.name, 'Invented');
    expect(model.isCurrent, isTrue);
    expect(model.sha256, 'ab');
    expect(model.fetchedVersionId, 'v-1');
    expect([
      model.placementOriginX,
      model.placementOriginY,
      model.placementOriginZ,
      model.placementLongitude,
      model.placementLatitude,
      model.placementAltitudeM,
      model.placementTurnDeg,
      model.placementHorizontalScale,
    ], everyElement(isNull));
  });

  test('leaves the position, and knows that placements are still to be '
      'read', () async {
    final state = SilexgisLocalStateRepository(db);
    final position = await state.readStreamCursor(
      'p-1',
      'set-1',
      SyncStream.surveyModels,
    );
    expect(position.cursor, 'past-them');
    expect(await state.modelPlacementsRead('p-1', 'set-1'), isFalse);
  });
}
