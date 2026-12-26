import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:speleoloc/data/source/database/app_database.dart';

/// Rows and files for the search tests, all invented.
class SearchFixture {
  SearchFixture(this.db, this.docs);

  final AppDatabase db;

  /// Stands for the app's documents folder.
  final Directory docs;

  Future<Uuid> cave(String title, {String? description, Uuid? area}) async {
    final uuid = Uuid.v7();
    await db
        .into(db.caves)
        .insert(
          CavesCompanion.insert(
            uuid: uuid,
            title: title,
            description: Value(description),
            surfaceAreaUuid: Value(area),
          ),
        );
    return uuid;
  }

  Future<Uuid> surfaceArea(String title) async {
    final uuid = Uuid.v7();
    await db
        .into(db.surfaceAreas)
        .insert(SurfaceAreasCompanion.insert(uuid: uuid, title: title));
    return uuid;
  }

  Future<Uuid> place(
    Uuid cave,
    String title, {
    String? description,
    String? code,
  }) async {
    final uuid = Uuid.v7();
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: uuid,
            title: title,
            caveUuid: cave,
            description: Value(description),
            placeCodeIdentifier: Value(code),
          ),
        );
    return uuid;
  }

  Future<Uuid> trip(Uuid cave, String title, {String? log}) async {
    final uuid = Uuid.v7();
    await db
        .into(db.caveTrips)
        .insert(
          CaveTripsCompanion.insert(
            uuid: uuid,
            title: title,
            caveUuid: cave,
            tripStartedAt: DateTime(2026, 3, 14).millisecondsSinceEpoch,
            log: Value(log),
          ),
        );
    return uuid;
  }

  Future<void> note(Uuid trip, String text) => db
      .into(db.caveTripPoints)
      .insert(
        CaveTripPointsCompanion.insert(
          uuid: Uuid.v7(),
          caveTripUuid: trip,
          scannedAt: 1,
          notes: Value(text),
        ),
      );

  /// Stores [bytes] under [name]; null leaves the file missing.
  Future<Uuid> document(
    String title,
    String name,
    List<int>? bytes, {
    Uuid? place,
  }) async {
    final uuid = Uuid.v7();
    if (bytes != null) await File(p.join(docs.path, name)).writeAsBytes(bytes);
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: uuid,
            title: title,
            fileName: name,
            fileSize: bytes?.length ?? 1,
            fileType: 'text_document',
          ),
        );
    if (place != null) {
      await db
          .into(db.documentationFilesToGeofeatures)
          .insert(
            DocumentationFilesToGeofeaturesCompanion.insert(
              uuid: Uuid.v7(),
              geofeatureType: GeofeatureType.cavePlace.dbValue,
              geofeatureUuid: Value(place),
              documentationFileUuid: uuid,
            ),
          );
    }
    return uuid;
  }

  /// A PDF with one page per entry of [pages]; an empty entry is a page
  /// with a drawing and no text, as a scan has.
  Future<Uint8List> pdf(List<String> pages) {
    final font = pw.Font.ttf(
      File(
        'assets/fonts/Roboto-Regular.ttf',
      ).readAsBytesSync().buffer.asByteData(),
    );
    final document = pw.Document();
    for (final text in pages) {
      document.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5,
          build: (_) => text.isEmpty
              ? pw.Container(width: 50, height: 50, color: PdfColors.brown)
              : pw.Text(text, style: pw.TextStyle(font: font)),
        ),
      );
    }
    return document.save();
  }
}
