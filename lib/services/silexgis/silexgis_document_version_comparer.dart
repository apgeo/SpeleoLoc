import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison_service.dart';

/// Compares the phone's photo or document with the server's.
class SilexgisDocumentVersionComparer implements SilexgisVersionComparer {
  const SilexgisDocumentVersionComparer(this._db);

  final AppDatabase _db;

  @override
  Set<SyncUploadSection> get sections => const <SyncUploadSection>{
    SyncUploadSection.documents,
  };

  @override
  Future<List<SilexgisFieldDifference>?> differences(
    SilexgisHeldItem held,
    Map<String, Object?> current,
  ) async {
    final file = await (_db.select(
      _db.documentationFiles,
    )..where((t) => t.uuid.equalsValue(held.entityUuid))).getSingleOrNull();
    return file == null
        ? null
        : SilexgisDocumentVersionFields.forDocument(file, current);
  }
}
