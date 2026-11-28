import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/editors/image_editor_page.dart';
import 'package:speleoloc/services/saved_file_info.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Captures a photo using [ImagePicker] (camera) and then optionally opens the
/// [ImageEditorPage] for annotation / cropping before saving.
///
/// If the device has no camera the user sees a friendly message and can fall
/// back to picking from the gallery.
class CameraCapturePage extends ConsumerStatefulWidget {
  const CameraCapturePage({
    super.key,
    this.cavePlaceUuid,
    this.caveUuid,
    this.caveAreaUuid,
  });

  final Uuid? cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? caveAreaUuid;

  @override
  ConsumerState<CameraCapturePage> createState() => _CameraCapturePageState();
}

class _CameraCapturePageState extends ConsumerState<CameraCapturePage>
    with
        AppBarMenuMixin<CameraCapturePage>,
        ProductTourMixin<CameraCapturePage> {
  @override
  String get tourId => 'camera_capture';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'preview',
      titleLocKey: 'tour_camera_capture_preview_title',
      bodyLocKey: 'tour_camera_capture_preview_body',
    ),
    const TourStepDef(
      keyId: 'actions',
      titleLocKey: 'tour_camera_capture_actions_title',
      bodyLocKey: 'tour_camera_capture_actions_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_camera_capture_menu_title',
      bodyLocKey: 'tour_camera_capture_menu_body',
    ),
  ];

  final ImagePicker _picker = ImagePicker();
  bool _isSaving = false;
  File? _capturedFile;

  @override
  void initState() {
    super.initState();
    // Launch camera immediately.
    WidgetsBinding.instance.addPostFrameCallback((_) => _takePhoto());
  }

  Future<void> _takePhoto() async {
    try {
      final xFile = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 90,
      );
      if (!mounted) return;
      if (xFile == null) {
        // Cancelling the first shot leaves; cancelling a retake keeps the
        // photo already taken.
        if (_capturedFile == null) Navigator.pop(context);
        return;
      }
      setState(() => _capturedFile = File(xFile.path));
    } catch (e) {
      log.warning('Camera error', e);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('camera_error'));
        Navigator.pop(context);
      }
    }
  }

  Future<void> _pickFromGallery() async {
    try {
      final xFile = await _picker.pickImage(source: ImageSource.gallery);
      if (xFile == null || !mounted) return;
      setState(() => _capturedFile = File(xFile.path));
    } catch (e, st) {
      log.warning('picking a picture failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('photo_pick_failed'));
      }
    }
  }

  Future<void> _saveDirectly() async {
    if (_capturedFile == null || _isSaving) return;
    setState(() => _isSaving = true);

    // A failed save removes the stored copy, or nothing would ever point at
    // it again.
    SavedFileInfo? stored;
    final files = ref.read(documentationFileServiceProvider);
    try {
      // Compression works on the stored copy only. The picked file is the
      // gallery original on some platforms, and a retry after a failed save
      // would compress an already compressed picture again.
      stored = await files.saveExternalFile(_capturedFile!);
      final compressionSettings = await ImageCompressionSettings.load();
      if (compressionSettings.enabled) {
        stored = await files.compressStoredPhoto(stored, compressionSettings);
      }
      final parentLink = await ref
          .read(documentationRepositoryProvider)
          .getDocumentationParentLink(
            cavePlaceUuid: widget.cavePlaceUuid,
            caveUuid: widget.caveUuid,
            caveAreaUuid: widget.caveAreaUuid,
          );
      await files.insertRecord(
        title: LocServ.inst.t('photo_default_title', {
          'at': DateTime.now().toIso8601String().substring(0, 19),
        }),
        savedFile: stored,
        fileType: 'photo',
        parentLink: parentLink,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e, st) {
      log.warning('saving the photo failed', e, st);
      if (stored != null) await files.discardUnrecorded(stored);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('document_save_failed'));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _openInEditor() async {
    if (_capturedFile == null) return;
    final result = await Navigator.push<bool?>(
      context,
      MaterialPageRoute(
        builder: (_) => ImageEditorPage(
          cavePlaceUuid: widget.cavePlaceUuid,
          caveUuid: widget.caveUuid,
          caveAreaUuid: widget.caveAreaUuid,
          initialFile: _capturedFile,
        ),
      ),
    );
    if (result == true && mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('new_photo')),
        actions: [
          if (_capturedFile != null && !_isSaving)
            IconButton(
              icon: const Icon(Icons.edit),
              tooltip: LocServ.inst.t('edit_in_editor'),
              onPressed: _openInEditor,
            ),
          if (_capturedFile != null && !_isSaving)
            IconButton(
              icon: const Icon(Icons.save),
              tooltip: LocServ.inst.t('save'),
              onPressed: _saveDirectly,
            ),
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
            ),
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: _capturedFile == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.camera_alt, size: 64, color: Colors.grey),
                  const SizedBox(height: 16),
                  Text(LocServ.inst.t('waiting_for_camera')),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _takePhoto,
                    icon: const Icon(Icons.camera_alt),
                    label: Text(LocServ.inst.t('take_photo')),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _pickFromGallery,
                    icon: const Icon(Icons.photo_library),
                    label: Text(LocServ.inst.t('pick_from_gallery')),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                Expanded(
                  key: tourKeys['preview'],
                  child: InteractiveViewer(
                    child: Image.file(_capturedFile!, fit: BoxFit.contain),
                  ),
                ),
                Padding(
                  key: tourKeys['actions'],
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _isSaving ? null : _takePhoto,
                        icon: const Icon(Icons.camera_alt),
                        label: Text(LocServ.inst.t('retake')),
                      ),
                      FilledButton.icon(
                        onPressed: _isSaving ? null : _openInEditor,
                        icon: const Icon(Icons.edit),
                        label: Text(LocServ.inst.t('edit_in_editor')),
                      ),
                      FilledButton.icon(
                        onPressed: _isSaving ? null : _saveDirectly,
                        icon: const Icon(Icons.save),
                        label: Text(LocServ.inst.t('save')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
