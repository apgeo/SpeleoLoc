import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/editors/image_editor_i18n.dart';
import 'package:speleoloc/screens/documents/editors/image_editor_output_configs.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/edited_image_output.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Full-featured image editor powered by `pro_image_editor`.
///
/// * **Edit mode** (`existingDoc != null`): loads the existing image and
///   overwrites it on save — or, for a server copy without location or a
///   picture the server drew, saves the edit as a new document.
/// * **Create mode**: expects [initialFile] (e.g. from file-picker or camera)
///   so the user can annotate / crop before the first save.
///
/// The result keeps the picture's resolution, its format where the editor
/// can write it, and a photo's EXIF block with its position: a save replaces
/// the stored picture, and sync replaces the server's with it.
class ImageEditorPage extends ConsumerStatefulWidget {
  const ImageEditorPage({
    super.key,
    this.cavePlaceUuid,
    this.caveUuid,
    this.caveAreaUuid,
    this.existingDoc,
    this.initialFile,
  });

  final Uuid? cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? caveAreaUuid;

  /// Non-null when editing an already-persisted image.
  final DocumentationFile? existingDoc;

  /// Non-null for new images that have not been saved yet (e.g. just picked
  /// from gallery or captured from camera).
  final File? initialFile;

  @override
  ConsumerState<ImageEditorPage> createState() => _ImageEditorPageState();
}

class _ImageEditorPageState extends ConsumerState<ImageEditorPage> {
  bool _isEditing = false;
  bool _isLoading = true;
  Uint8List? _imageBytes;
  EditedImageFormat _format = EditedImageFormat.png;

  /// Set to `true` once [_onImageEditingComplete] has successfully popped
  /// the route so that [onCloseEditor] does not issue a second pop.
  bool _savePopped = false;

  bool get _isEditMode => widget.existingDoc != null;

  @override
  void initState() {
    super.initState();
    _loadImage();
  }

  Future<void> _loadImage() async {
    try {
      if (_isEditMode) {
        final file = await getDocumentsFile(widget.existingDoc!.fileName);
        if (file != null) {
          _imageBytes = await file.readAsBytes();
        }
      } else if (widget.initialFile != null) {
        _imageBytes = await widget.initialFile!.readAsBytes();
      }
    } catch (e) {
      log.warning('Error loading image', e);
    }
    final bytes = _imageBytes;
    if (bytes != null) _format = EditedImageFormat.of(bytes);
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _onImageEditingComplete(Uint8List rendered) async {
    if (_isEditing) return;
    // The editor hands back no bytes when it could not render the result;
    // saving them would replace the picture with an empty file.
    if (rendered.isEmpty) {
      SnackBarService.showError(LocServ.inst.t('document_save_failed'));
      return;
    }
    setState(() => _isEditing = true);

    try {
      final editedBytes = withSourceExif(
        source: _imageBytes!,
        edited: rendered,
      );
      if (_isEditMode) {
        // ---- UPDATE existing image ----
        // A server copy that is not the file itself is never written over:
        // the edit becomes a new document beside it.
        final doc = widget.existingDoc!;
        await ref
            .read(documentationByteEditServiceProvider)
            .save(
              doc,
              editedBytes,
              fileExtension: _format.namedBy(doc.fileName)
                  ? null
                  : _format.extension,
            );
      } else {
        // ---- CREATE new image ----
        final baseName =
            'image_${DateTime.now().millisecondsSinceEpoch}.${_format.extension}';
        final files = ref.read(documentationFileServiceProvider);
        final saved = await files.saveBytes(
          baseName: baseName,
          bytes: editedBytes,
        );

        final parentLink = await ref
            .read(documentationRepositoryProvider)
            .getDocumentationParentLink(
              cavePlaceUuid: widget.cavePlaceUuid,
              caveUuid: widget.caveUuid,
              caveAreaUuid: widget.caveAreaUuid,
            );

        await files.insertRecord(
          title: baseName,
          savedFile: saved,
          fileType: 'photo',
          parentLink: parentLink,
        );
      }

      if (mounted) {
        _savePopped = true;
        Navigator.pop(context, true);
      }
    } catch (e, st) {
      log.warning('saving the edited image failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('document_save_failed'));
      }
    } finally {
      if (mounted) setState(() => _isEditing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            _isEditMode
                ? LocServ.inst.t('edit_image')
                : LocServ.inst.t('new_image_edit'),
          ),
        ),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_imageBytes == null || _imageBytes!.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(LocServ.inst.t('edit_image'))),
        body: Center(child: Text(LocServ.inst.t('image_not_found'))),
      );
    }

    return ProImageEditor.memory(
      _imageBytes!,
      configs: ProImageEditorConfigs(
        i18n: buildImageEditorI18n(),
        imageGeneration: imageGenerationConfigsFor(_format),
      ),
      callbacks: ProImageEditorCallbacks(
        onImageEditingComplete: (bytes) async {
          await _onImageEditingComplete(bytes);
        },
        onCloseEditor: () {
          if (mounted && !_savePopped) Navigator.pop(context);
        },
      ),
    );
  }
}
