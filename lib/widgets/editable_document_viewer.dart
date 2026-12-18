import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/document_format_registry.dart';
import 'package:speleoloc/utils/localization.dart';

/// A wrapper that adds a floating "edit" button to any document viewer widget.
///
/// The edit button only appears when [handler] can edit the document
/// ([DocumentFormatHandler.canEdit]); [DocumentFormatHandler.buildEditableViewer]
/// builds it.
class EditableDocumentViewer extends StatelessWidget {
  const EditableDocumentViewer({
    super.key,
    required this.handler,
    required this.doc,
    required this.file,
    required this.child,
    this.geofeatureLink,
  });

  /// The handler of [doc]'s format, which builds its editor.
  final DocumentFormatHandler handler;
  final DocumentationFile doc;
  final File file;

  /// The actual viewer widget (must be a full-page [Scaffold]).
  final Widget child;

  /// Optional geofeature link used when opening the editor. When `null` the
  /// editor is opened in pure edit mode (no parent ids).
  final DocumentationGeofeatureLink? geofeatureLink;

  @override
  Widget build(BuildContext context) {
    if (!handler.canEdit(doc)) return child;

    return Stack(
      children: [
        child,
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(
            heroTag: 'editableDocViewer_${doc.uuid}',
            tooltip: LocServ.inst.t('edit'),
            onPressed: () => _openEditor(context),
            child: const Icon(Icons.edit),
          ),
        ),
      ],
    );
  }

  void _openEditor(BuildContext context) {
    final link = geofeatureLink;
    final editor = handler.buildEditor!(
      cavePlaceUuid: link?.type == GeofeatureType.cavePlace
          ? link!.geofeatureUuid
          : null,
      caveUuid: link?.type == GeofeatureType.cave ? link!.geofeatureUuid : null,
      caveAreaUuid: link?.type == GeofeatureType.caveArea
          ? link!.geofeatureUuid
          : null,
      existingDoc: doc,
    );

    Navigator.push<bool?>(
      context,
      MaterialPageRoute(builder: (_) => editor),
    ).then((result) {
      if (result == true && context.mounted) {
        // Pop the viewer too so the list refreshes.
        Navigator.pop(context, true);
      }
    });
  }
}
