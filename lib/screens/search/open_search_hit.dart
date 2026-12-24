import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/document_format_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/viewers/documentation_file_viewer.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Opens what [hit] stands for, and completes when it is closed again.
Future<void> openSearchHit(
  BuildContext context,
  WidgetRef ref,
  SearchHit hit,
) async {
  switch (hit.kind) {
    case SearchKind.place:
      await AppRoutes.pushCavePlace(
        context,
        caveUuid: hit.caveUuid!,
        cavePlaceUuid: hit.uuid,
      );
    // An area has no page of its own; its cave lists the places by area.
    case SearchKind.cave || SearchKind.area:
      await AppRoutes.pushCave(context, hit.caveUuid!);
    case SearchKind.trip:
      await AppRoutes.pushCaveTrip(context, hit.uuid);
    case SearchKind.document:
      await _openDocument(context, ref, hit);
  }
}

Future<void> _openDocument(
  BuildContext context,
  WidgetRef ref,
  SearchHit hit,
) async {
  final documents = ref.read(documentationRepositoryProvider);
  final doc = await documents.findById(hit.uuid);
  final file = doc == null ? null : await getDocumentsFile(doc.fileName);
  if (doc == null || file == null) {
    SnackBarService.showWarning(LocServ.inst.t('search_file_missing'));
    return;
  }
  final links = await documents.geofeatureLinksOf(doc.uuid);
  if (!context.mounted) return;
  final Widget page;
  if (hit.page case final number?) {
    page = DocumentationFileViewer(file: file, doc: doc, initialPage: number);
  } else {
    page =
        ref
            .read(documentFormatRegistryProvider)
            .handlerForDoc(doc)
            ?.buildEditableViewer(
              file: file,
              doc: doc,
              geofeatureLink: links.firstOrNull,
            ) ??
        DocumentationFileViewer(file: file, doc: doc);
  }
  await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => page));
}
