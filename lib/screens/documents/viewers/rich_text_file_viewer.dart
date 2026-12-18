import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/quill_document_file.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';

/// Shows a rich-text (`.qldoc`) document read-only, formatted as the
/// rich-text editor shows it.
class RichTextFileViewer extends StatefulWidget {
  const RichTextFileViewer({super.key, required this.file, required this.doc});

  final File file;
  final DocumentationFile doc;

  @override
  State<RichTextFileViewer> createState() => _RichTextFileViewerState();
}

class _RichTextFileViewerState extends State<RichTextFileViewer>
    with AppBarMenuMixin<RichTextFileViewer> {
  late final Future<QuillController> _controller = _load();
  QuillController? _loaded;
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  Future<QuillController> _load() async {
    try {
      final document = await readQuillDocument(widget.file);
      return _loaded = QuillController(
        document: document,
        selection: const TextSelection.collapsed(offset: 0),
        readOnly: true,
      );
    } catch (e, st) {
      AppLogger.of(
        'RichTextFileViewer',
      ).warning('Failed to read ${widget.file.path}', e, st);
      rethrow;
    }
  }

  @override
  void dispose() {
    _loaded?.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(widget.doc.title),
        actions: [buildAppBarMenuButton()],
      ),
      body: FutureBuilder<QuillController>(
        future: _controller,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Text(LocServ.inst.t('text_file_preview_failed')),
            );
          }
          final controller = snapshot.data;
          if (controller == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return QuillEditor(
            controller: controller,
            focusNode: _focusNode,
            scrollController: _scrollController,
            config: const QuillEditorConfig(
              padding: EdgeInsets.all(12),
              showCursor: false,
            ),
          );
        },
      ),
    );
  }
}
