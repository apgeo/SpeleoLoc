import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/editors/document_load_error_view.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Rich-text editor powered by `flutter_quill`.
///
/// Documents are stored as JSON (Quill Delta format) with a `.qldoc` extension.
///
/// * **Edit mode** (`existingDoc != null`): loads the existing `.qldoc` file,
///   parses its Delta JSON, and overwrites on save.
/// * **Create mode**: starts with an empty document.
class RichTextEditorPage extends ConsumerStatefulWidget {
  const RichTextEditorPage({
    super.key,
    this.cavePlaceUuid,
    this.caveUuid,
    this.caveAreaUuid,
    this.existingDoc,
  });

  final Uuid? cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? caveAreaUuid;
  final DocumentationFile? existingDoc;

  @override
  ConsumerState<RichTextEditorPage> createState() => _RichTextEditorPageState();
}

class _RichTextEditorPageState extends ConsumerState<RichTextEditorPage>
    with
        AppBarMenuMixin<RichTextEditorPage>,
        ProductTourMixin<RichTextEditorPage> {
  @override
  String get tourId => 'rich_text_editor';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'title_field',
      titleLocKey: 'tour_rich_text_editor_title_field_title',
      bodyLocKey: 'tour_rich_text_editor_title_field_body',
    ),
    const TourStepDef(
      keyId: 'quill',
      titleLocKey: 'tour_rich_text_editor_quill_title',
      bodyLocKey: 'tour_rich_text_editor_quill_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_rich_text_editor_menu_title',
      bodyLocKey: 'tour_rich_text_editor_menu_body',
    ),
  ];

  final _titleCtrl = TextEditingController();
  late QuillController _quillController;
  final FocusNode _editorFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  bool _isSaving = false;
  bool _isLoading = false;

  /// The stored document could not be read; the page shows why and offers
  /// no Save, so the empty editor never replaces the real file.
  bool _loadFailed = false;

  /// Snapshot of title and delta JSON captured after initial load.
  /// Used to detect unsaved modifications.
  String _initialTitle = '';
  String? _initialDeltaJson;

  bool get _isEditing => widget.existingDoc != null;

  bool get _isModified {
    if (_isLoading || _loadFailed) return false;
    if (_titleCtrl.text.trim() != _initialTitle) return true;
    final currentJson = jsonEncode(
      _quillController.document.toDelta().toJson(),
    );
    return currentJson != _initialDeltaJson;
  }

  @override
  void initState() {
    super.initState();
    _quillController = QuillController.basic();

    if (_isEditing) {
      _titleCtrl.text = widget.existingDoc!.title;
      _loadExistingContent();
    } else {
      // Capture initial empty-document snapshot for dirty detection.
      _initialTitle = '';
      _initialDeltaJson = jsonEncode(
        _quillController.document.toDelta().toJson(),
      );
    }
  }

  Future<void> _loadExistingContent() async {
    setState(() => _isLoading = true);
    var failed = false;
    try {
      final file = await getDocumentsFile(widget.existingDoc!.fileName);
      if (file == null) {
        failed = true;
      } else {
        final jsonStr = await file.readAsString();
        final deltaJson = jsonDecode(jsonStr) as List;
        _quillController.document = Document.fromJson(deltaJson);
      }
    } catch (e) {
      log.warning('Error loading file', e);
      failed = true;
    }
    if (mounted) {
      _loadFailed = failed;
      // Capture initial snapshot now that the document is loaded.
      _initialTitle = widget.existingDoc!.title;
      _initialDeltaJson = jsonEncode(
        _quillController.document.toDelta().toJson(),
      );
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _quillController.dispose();
    _editorFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Called when the user tries to navigate back. If there are unsaved
  /// modifications, prompts the user to save, discard, or cancel.
  /// Returns `true` if navigation should proceed.
  Future<bool> _onWillPop() async {
    // The save in flight closes the page itself; a dialog opened now would
    // be the route its pop removes.
    if (_isSaving) return false;
    if (!_isModified) return true;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('unsaved_changes')),
        content: Text(LocServ.inst.t('unsaved_changes_message')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: Text(LocServ.inst.t('discard')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: Text(LocServ.inst.t('save')),
          ),
        ],
      ),
    );
    if (result == 'save') {
      await _save();
      return false; // _save() already pops on success
    }
    return result == 'discard';
  }

  Future<void> _save() async {
    if (_isSaving || _isLoading || _loadFailed) return;
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      SnackBarService.showWarning(LocServ.inst.t('title_required'));
      return;
    }

    setState(() => _isSaving = true);

    try {
      final deltaJson = jsonEncode(
        _quillController.document.toDelta().toJson(),
      );

      if (_isEditing) {
        // ---- UPDATE ----
        await ref
            .read(documentationByteEditServiceProvider)
            .save(
              widget.existingDoc!,
              Uint8List.fromList(utf8.encode(deltaJson)),
              title: title,
            );
      } else {
        // ---- CREATE ----
        final sanitised = title
            .replaceAll(RegExp(r'[^\w\s\-.]'), '_')
            .replaceAll(RegExp(r'\s+'), '_');
        final baseName = '$sanitised.qldoc';

        final files = ref.read(documentationFileServiceProvider);
        final saved = await files.saveText(
          baseName: baseName,
          content: deltaJson,
        );

        final parentLink = await ref
            .read(documentationRepositoryProvider)
            .getDocumentationParentLink(
              cavePlaceUuid: widget.cavePlaceUuid,
              caveUuid: widget.caveUuid,
              caveAreaUuid: widget.caveAreaUuid,
            );

        await files.insertRecord(
          title: title,
          savedFile: saved,
          fileType: 'text_document',
          parentLink: parentLink,
        );
      }

      if (mounted) Navigator.pop(context, true);
    } catch (e, st) {
      log.warning('saving the text document failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('document_save_failed'));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _onWillPop()) {
          if (context.mounted) Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        key: appMenuScaffoldKey,
        endDrawer: buildAppMenuEndDrawer(),
        appBar: AppBar(
          title: Text(
            _isEditing
                ? LocServ.inst.t('edit_rich_text')
                : LocServ.inst.t('new_rich_text'),
          ),
          actions: [
            if (_isSaving)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else if (!_isLoading && !_loadFailed)
              IconButton(
                icon: const Icon(Icons.save),
                tooltip: LocServ.inst.t('save'),
                onPressed: _save,
              ),
            KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
          ],
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed
            ? const DocumentLoadErrorView()
            : Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    // ---- Title field ----
                    TextField(
                      key: tourKeys['title_field'],
                      controller: _titleCtrl,
                      decoration: InputDecoration(
                        labelText: LocServ.inst.t('title'),
                        border: const OutlineInputBorder(),
                      ),
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 12),

                    // ---- Quill toolbar ----
                    QuillSimpleToolbar(
                      controller: _quillController,
                      config: const QuillSimpleToolbarConfig(),
                    ),
                    const Divider(height: 1),

                    // ---- Quill editor ----
                    Expanded(
                      key: tourKeys['quill'],
                      child: QuillEditor(
                        controller: _quillController,
                        focusNode: _editorFocusNode,
                        scrollController: _scrollController,
                        config: QuillEditorConfig(
                          padding: const EdgeInsets.all(8),
                          placeholder: LocServ.inst.t('rich_text_placeholder'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
