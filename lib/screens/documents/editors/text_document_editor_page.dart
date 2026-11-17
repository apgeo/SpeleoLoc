import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/editors/document_load_error_view.dart';
import 'package:speleoloc/utils/documentation_file_helper.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// A simple plain-text editor that creates a new documentation file record.
///
/// The user provides a title and types (or pastes) text content. On save the
/// text is written to a `.txt` file inside the documentation storage folder
/// and a corresponding DB record is inserted, optionally linked to a
/// geofeature parent.
class TextDocumentEditorPage extends ConsumerStatefulWidget {
  const TextDocumentEditorPage({
    super.key,
    this.cavePlaceUuid,
    this.caveUuid,
    this.caveAreaUuid,
    this.existingDoc,
  });

  final Uuid? cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? caveAreaUuid;

  /// When non-null the editor opens in *edit* mode: it loads the existing file
  /// content and on save overwrites the record instead of inserting a new one.
  final DocumentationFile? existingDoc;

  @override
  ConsumerState<TextDocumentEditorPage> createState() =>
      _TextDocumentEditorPageState();
}

class _TextDocumentEditorPageState extends ConsumerState<TextDocumentEditorPage>
    with
        AppBarMenuMixin<TextDocumentEditorPage>,
        ProductTourMixin<TextDocumentEditorPage> {
  @override
  String get tourId => 'text_document_editor';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    TourStepDef(
      keyId: 'title_field',
      titleLocKey: 'tour_text_doc_editor_title_field_title',
      bodyLocKey: 'tour_text_doc_editor_title_field_body',
    ),
    TourStepDef(
      keyId: 'content',
      titleLocKey: 'tour_text_doc_editor_content_title',
      bodyLocKey: 'tour_text_doc_editor_content_body',
    ),
    TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_text_doc_editor_menu_title',
      bodyLocKey: 'tour_text_doc_editor_menu_body',
    ),
  ];

  final _titleCtrl = TextEditingController();
  final _contentCtrl = TextEditingController();
  bool _isSaving = false;
  bool _isLoading = false;

  /// The stored document could not be read; the page shows why and offers
  /// no Save, so whatever is typed into the empty field never replaces the
  /// real file.
  bool _loadFailed = false;

  /// Snapshots captured after initial load for dirty-state detection.
  String _initialTitle = '';
  String _initialContent = '';

  bool get _isEditing => widget.existingDoc != null;

  bool get _isModified =>
      !_isLoading &&
      !_loadFailed &&
      (_titleCtrl.text.trim() != _initialTitle ||
          _contentCtrl.text != _initialContent);

  @override
  void initState() {
    super.initState();
    if (_isEditing) {
      _titleCtrl.text = widget.existingDoc!.title;
      _loadExistingContent();
    } else {
      _initialTitle = '';
      _initialContent = '';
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
        _contentCtrl.text = await file.readAsString();
      }
    } catch (e) {
      log.warning('Error loading file', e);
      failed = true;
    }
    if (mounted) {
      _loadFailed = failed;
      _initialTitle = widget.existingDoc!.title;
      _initialContent = _contentCtrl.text;
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  /// Returns `true` if navigation should proceed.
  Future<bool> _onWillPop() async {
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
    if (_isLoading || _loadFailed) return;
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      SnackBarService.showWarning(LocServ.inst.t('title_required'));
      return;
    }

    final content = _contentCtrl.text;
    if (content.isEmpty) {
      SnackBarService.showWarning(LocServ.inst.t('text_content_required'));
      return;
    }

    setState(() => _isSaving = true);

    try {
      if (_isEditing) {
        // ---- UPDATE existing file & record ----
        await ref
            .read(documentationByteEditServiceProvider)
            .save(
              widget.existingDoc!,
              Uint8List.fromList(utf8.encode(content)),
              title: title,
            );
      } else {
        // ---- CREATE new file & record ----
        final sanitised = title
            .replaceAll(RegExp(r'[^\w\s\-.]'), '_')
            .replaceAll(RegExp(r'\s+'), '_');
        final baseName = '$sanitised.txt';

        final savedFile = await DocumentationFileHelper.saveText(
          baseName: baseName,
          content: content,
        );

        // Check for duplicates
        final dupes = await DocumentationFileHelper.findDuplicates(
          fileSize: savedFile.fileSize,
          fileHash: savedFile.fileHash,
        );
        if (dupes.isNotEmpty && mounted) {
          SnackBarService.showWarning(
            'Similar file(s) already present (size+hash match).',
          );
        }

        final parentLink = await ref
            .read(documentationRepositoryProvider)
            .getDocumentationParentLink(
              cavePlaceUuid: widget.cavePlaceUuid,
              caveUuid: widget.caveUuid,
              caveAreaUuid: widget.caveAreaUuid,
            );

        await DocumentationFileHelper.insertRecord(
          title: title,
          description: null,
          savedFile: savedFile,
          fileType: 'text_document',
          parentLink: parentLink,
          textContent: content,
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
                ? LocServ.inst.t('edit_text_document')
                : LocServ.inst.t('new_text_document'),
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
                    Expanded(
                      key: tourKeys['content'],
                      child: TextField(
                        controller: _contentCtrl,
                        decoration: InputDecoration(
                          hintText: LocServ.inst.t('text_content_hint'),
                          border: const OutlineInputBorder(),
                          alignLabelWithHint: true,
                        ),
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        keyboardType: TextInputType.multiline,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
