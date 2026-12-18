import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/editors/document_load_error_view.dart';
import 'package:speleoloc/screens/documents/viewers/text_file_view.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/text_file_preview.dart';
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

  /// Stored documents larger than this open read-only. A text field lays out
  /// its whole content on every keystroke, so a multi-megabyte CSV would
  /// freeze the screen; the viewer shows the same amount and no more.
  static const int maxEditableBytes = TextFilePreview.defaultMaxBytes;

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
    const TourStepDef(
      keyId: 'title_field',
      titleLocKey: 'tour_text_doc_editor_title_field_title',
      bodyLocKey: 'tour_text_doc_editor_title_field_body',
    ),
    const TourStepDef(
      keyId: 'content',
      titleLocKey: 'tour_text_doc_editor_content_title',
      bodyLocKey: 'tour_text_doc_editor_content_body',
    ),
    const TourStepDef(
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

  /// The stored document is shown read-only, for the reason this
  /// localization key gives; null while it can be edited.
  String? _readOnlyReason;
  File? _readOnlyFile;

  /// Snapshots captured after initial load for dirty-state detection.
  String _initialTitle = '';
  String _initialContent = '';

  bool get _isEditing => widget.existingDoc != null;

  bool get _canSave => !_isLoading && !_loadFailed && _readOnlyReason == null;

  bool get _isModified =>
      _canSave &&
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
    String? readOnlyReason;
    File? file;
    try {
      file = await getDocumentsFile(widget.existingDoc!.fileName);
      if (file == null) {
        failed = true;
      } else if (await file.length() >
          TextDocumentEditorPage.maxEditableBytes) {
        readOnlyReason = 'text_document_read_only_too_large';
      } else {
        final bytes = await file.readAsBytes();
        try {
          _contentCtrl.text = utf8.decode(bytes);
        } on FormatException {
          // Exports from older tools use a legacy code page; saving from
          // here would write it back as UTF-8 with its letters replaced.
          readOnlyReason = 'text_document_read_only_not_utf8';
        }
      }
    } catch (e) {
      log.warning('Error loading file', e);
      failed = true;
    }
    if (mounted) {
      _loadFailed = failed;
      _readOnlyReason = readOnlyReason;
      _readOnlyFile = readOnlyReason == null ? null : file;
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
    if (_isSaving || !_canSave) return;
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

        final files = ref.read(documentationFileServiceProvider);
        final savedFile = await files.saveText(
          baseName: baseName,
          content: content,
        );

        // Check for duplicates
        final dupes = await files.findDuplicates(
          fileSize: savedFile.fileSize,
          fileHash: savedFile.fileHash,
        );
        if (dupes.isNotEmpty && mounted) {
          SnackBarService.showWarning(LocServ.inst.t('similar_files_present'));
        }

        final parentLink = await ref
            .read(documentationRepositoryProvider)
            .getDocumentationParentLink(
              cavePlaceUuid: widget.cavePlaceUuid,
              caveUuid: widget.caveUuid,
              caveAreaUuid: widget.caveAreaUuid,
            );

        await files.insertRecord(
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
            _readOnlyReason != null
                ? widget.existingDoc!.title
                : _isEditing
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
            else if (_canSave)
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
            : _readOnlyReason != null
            ? _buildReadOnly(_readOnlyReason!, _readOnlyFile!)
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

  Widget _buildReadOnly(String reason, File file) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Row(
            children: [
              Icon(Icons.info_outline, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  LocServ.inst.t(reason, {
                    'limit':
                        '${TextDocumentEditorPage.maxEditableBytes ~/ 1024}',
                  }),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: TextFileView(path: file.path)),
      ],
    );
  }
}
