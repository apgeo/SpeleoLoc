import 'dart:async';
import 'dart:io';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:pdfx/pdfx.dart';
import 'package:speleoloc/screens/documents/viewers/file_copy_saver.dart';
import 'package:speleoloc/screens/documents/viewers/text_file_view.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/protected_caves/confirm_protected_export.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Lightweight viewer that handles common file types inline (images, text)
/// and embeds PDF rendering for `.pdf` files using `pdfx`.
class DocumentationFileViewer extends ConsumerStatefulWidget {
  const DocumentationFileViewer({
    super.key,
    required this.file,
    required this.doc,
    this.copySaver = const FileCopySaver(),
  });

  final File file;
  final DocumentationFile doc;
  final FileCopySaver copySaver;

  @override
  ConsumerState<DocumentationFileViewer> createState() =>
      _DocumentationFileViewerState();
}

class _DocumentationFileViewerState
    extends ConsumerState<DocumentationFileViewer>
    with
        AppBarMenuMixin<DocumentationFileViewer>,
        ProductTourMixin<DocumentationFileViewer> {
  @override
  String get tourId => 'doc_file_viewer';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'content',
      titleLocKey: 'tour_doc_file_viewer_content_title',
      bodyLocKey: 'tour_doc_file_viewer_content_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_doc_file_viewer_menu_title',
      bodyLocKey: 'tour_doc_file_viewer_menu_body',
    ),
  ];

  PdfControllerPinch? _pdfController;

  @override
  void initState() {
    super.initState();
    final name = widget.file.path.split(Platform.pathSeparator).last;
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    if (ext == 'pdf') {
      try {
        _pdfController = PdfControllerPinch(
          document: PdfDocument.openFile(widget.file.path),
        );
      } catch (e, st) {
        AppLogger.of(
          'DocFileViewer',
        ).warning('Failed to open PDF ${widget.file.path}', e, st);
        _pdfController = null;
      }
    }
  }

  @override
  void dispose() {
    _pdfController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.file.path.split(Platform.pathSeparator).last;
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';

    Widget body;
    if (['png', 'jpg', 'jpeg', 'gif', 'bmp', 'webp'].contains(ext)) {
      body = Center(child: Image.file(widget.file));
    } else if (['txt', 'md', 'csv', 'rtf'].contains(ext)) {
      body = TextFileView(path: widget.file.path);
    } else if (ext == 'pdf') {
      if (_pdfController == null) {
        body = Center(child: Text(LocServ.inst.t('pdf')));
      } else {
        body = PdfViewPinch(
          controller: _pdfController!,
          scrollDirection: Axis.vertical,
          onDocumentLoaded: (doc) {},
        );
      }
    } else {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.insert_drive_file, size: 64),
            const SizedBox(height: 12),
            Text(ext.isEmpty ? LocServ.inst.t('none') : ext.toUpperCase()),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => unawaited(_saveCopy(name)),
              child: Text(LocServ.inst.t('save')),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(widget.doc.title),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: KeyedSubtree(key: tourKeys['content'], child: body),
    );
  }

  /// Offers a copy of a file this viewer cannot show to wherever the caver
  /// chooses: the app's own temporary folder is not somewhere to look for it.
  Future<void> _saveCopy(String name) async {
    if (!await confirmProtectedExport(
      context,
      ref.read(protectedCavesServiceProvider),
      LeavingDocument(widget.doc.uuid),
    )) {
      return;
    }
    if (!mounted) return;
    try {
      final (outcome, output) = await widget.copySaver.save(
        widget.file,
        fileName: name,
        dialogTitle: LocServ.inst.t('save'),
      );
      if (!mounted) return;
      switch (outcome) {
        case FileCopyOutcome.saved:
          SnackBarService.showSuccess(
            '${LocServ.inst.t('files_saved')}: $output',
          );
        case FileCopyOutcome.tooLarge:
          SnackBarService.showWarning(
            LocServ.inst.t('document_copy_too_large', {
              'limit': '${widget.copySaver.maxInMemoryBytes ~/ (1024 * 1024)}',
            }),
          );
        case FileCopyOutcome.cancelled:
          break;
      }
    } on Exception catch (e) {
      if (mounted) SnackBarService.showError(e);
    }
  }
}
