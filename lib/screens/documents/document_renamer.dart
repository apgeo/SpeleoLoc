import 'package:speleoloc/material.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/rename_document_dialog.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

final _log = AppLogger.of('DocumentRenamer');

/// Asks for a new title for [doc] and saves it through [documents]. Resolves
/// to the new title once saved, or null when the caver cancelled, kept the
/// title, or the save failed (which is reported here).
///
/// Only the title changes: the stored file keeps its name and content.
Future<String?> renameDocumentInteractively(
  BuildContext context,
  IDocumentationRepository documents,
  DocumentationFile doc,
) async {
  final title = await showRenameDocumentDialog(
    context,
    currentTitle: doc.title,
  );
  if (title == null || title == doc.title) return null;
  try {
    final changed = await documents.renameDocumentationFile(
      uuid: doc.uuid,
      title: title,
    );
    return changed ? title : null;
  } catch (e, st) {
    _log.warning('renaming the document failed', e, st);
    SnackBarService.showError(LocServ.inst.t('document_rename_failed'));
    return null;
  }
}
