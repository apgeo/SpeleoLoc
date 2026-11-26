import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_documents.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_title.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';

/// What differs between the phone's photo or document and the server's.
///
/// Only the title and description: going back to the server's version never
/// replaces the file itself.
class SilexgisDocumentVersionFields {
  const SilexgisDocumentVersionFields._();

  static List<SilexgisFieldDifference> forDocument(
    DocumentationFile file,
    Map<String, Object?> current,
  ) {
    final server = SyncDocument.fromJson(current);
    return silexgisDifferences(
      <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(file.title),
        SilexgisComparedField.description: SilexgisTextValue.of(
          file.description,
        ),
      },
      <SilexgisComparedField, SilexgisFieldValue?>{
        // The phone keeps a shorter title than the server may; the server's
        // whole title is shown, and only what the phone would keep of it is
        // compared.
        SilexgisComparedField.name: SilexgisTextValue.of(
          server.title,
          matchAs: SilexgisDocumentTitle.local(server.title),
        ),
        SilexgisComparedField.description: SilexgisTextValue.of(
          server.description,
        ),
      },
    );
  }
}
