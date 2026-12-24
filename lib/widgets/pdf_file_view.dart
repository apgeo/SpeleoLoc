import 'dart:io';

import 'package:pdfrx/pdfrx.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';

/// Shows the PDF stored at [path], opened on page [initialPage] (from 1).
class PdfFileView extends StatefulWidget {
  const PdfFileView({super.key, required this.path, this.initialPage = 1});

  final String path;
  final int initialPage;

  @override
  State<PdfFileView> createState() => _PdfFileViewState();
}

class _PdfFileViewState extends State<PdfFileView> {
  // The viewer shares open documents by key. With the file's size and time in
  // it, a file written again under the same name is not shown from the copy
  // still open.
  late final PdfDocumentRef _document = PdfDocumentRefFile(
    widget.path,
    key: PdfDocumentRefKey(widget.path, _fileState()),
  );

  List<Object?> _fileState() {
    final stat = FileStat.statSync(widget.path);
    return [stat.size, stat.modified];
  }

  bool _failureLogged = false;

  @override
  Widget build(BuildContext context) {
    return PdfViewer(
      _document,
      initialPageNumber: widget.initialPage,
      params: PdfViewerParams(
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        loadingBannerBuilder: (context, _, _) =>
            const Center(child: CircularProgressIndicator()),
        errorBannerBuilder: (context, error, stackTrace, _) {
          if (!_failureLogged) {
            _failureLogged = true;
            AppLogger.of(
              'PdfFileView',
            ).warning('Failed to open PDF ${widget.path}', error, stackTrace);
          }
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                LocServ.inst.t('pdf_open_failed'),
                textAlign: TextAlign.center,
              ),
            ),
          );
        },
      ),
    );
  }
}
