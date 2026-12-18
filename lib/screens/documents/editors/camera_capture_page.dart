import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/documents/editors/image_editor_page.dart';
import 'package:speleoloc/screens/documents/editors/recovered_photo_note.dart';
import 'package:speleoloc/services/pending_capture_memory.dart';
import 'package:speleoloc/services/saved_file_info.dart';
import 'package:speleoloc/services/trip_readiness/camera_permission_gate.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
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
    @visibleForTesting this.picker,
    @visibleForTesting this.cameraPermission,
  });

  final Uuid? cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? caveAreaUuid;

  /// The camera and gallery; the plugin's when null.
  final ImagePicker? picker;

  /// Tells a refusal for good from one the next attempt may still ask about.
  final CameraPermissionGate? cameraPermission;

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

  late final ImagePicker _picker = widget.picker ?? ImagePicker();
  late final CameraPermissionGate _cameraPermission =
      widget.cameraPermission ?? const PermissionHandlerCameraGate();
  bool _isSaving = false;
  File? _capturedFile;

  /// What went wrong opening the camera, as a localization key; the waiting
  /// view shows it instead of the "opening" line.
  String? _cameraProblem;

  /// The camera permission is refused for good: only the system settings
  /// can grant it now, so the waiting view offers them.
  bool _cameraBlocked = false;

  late final PendingCaptureMemory _pending;

  /// Set while the photo shown is one recovered from a run Android stopped:
  /// it is saved where that run was taking it for, not where this screen
  /// was opened from.
  PendingCapture? _recoveredFor;

  Uuid? get _cavePlaceUuid => _recoveredFor != null
      ? _recoveredFor!.cavePlaceUuid
      : widget.cavePlaceUuid;
  Uuid? get _caveUuid =>
      _recoveredFor != null ? _recoveredFor!.caveUuid : widget.caveUuid;
  Uuid? get _caveAreaUuid =>
      _recoveredFor != null ? _recoveredFor!.caveAreaUuid : widget.caveAreaUuid;

  @override
  void initState() {
    super.initState();
    _pending = ref.read(pendingCaptureMemoryProvider);
    // Launch camera immediately, unless a photo from a stopped run is
    // waiting to be saved.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (await _recoverLostPhoto() || !mounted) return;
      await _takePhoto();
    });
  }

  // Only Android stops the app behind the camera and keeps the result.
  bool get _canLoseCaptures => defaultTargetPlatform == TargetPlatform.android;

  /// Shows the photo a stopped run was waiting for, if there is one.
  ///
  /// Only a photo this screen asked for is taken up: without its marker the
  /// lost result belongs to another screen's picker.
  Future<bool> _recoverLostPhoto() async {
    if (!_canLoseCaptures) return false;
    try {
      final pending = await _pending.read();
      if (pending == null) return false;
      final lost = await _picker.retrieveLostData();
      await _pending.clear();
      final path = lost.file?.path;
      if (lost.isEmpty || path == null || !await File(path).exists()) {
        return false;
      }
      if (!mounted) return false;
      setState(() {
        _capturedFile = File(path);
        _recoveredFor = pending;
      });
      return true;
    } catch (e, st) {
      log.warning('recovering a photo from a stopped run failed', e, st);
      return false;
    }
  }

  // A marker that cannot be written only costs the recovery; the camera
  // still opens.
  Future<void> _rememberCapture() async {
    if (!_canLoseCaptures) return;
    try {
      await _pending.remember(
        PendingCapture(
          caveUuid: widget.caveUuid,
          cavePlaceUuid: widget.cavePlaceUuid,
          caveAreaUuid: widget.caveAreaUuid,
        ),
      );
    } catch (e, st) {
      log.warning('writing the capture marker failed', e, st);
    }
  }

  Future<void> _forgetCapture() async {
    if (!_canLoseCaptures) return;
    try {
      await _pending.clear();
    } catch (e, st) {
      log.warning('clearing the capture marker failed', e, st);
    }
  }

  Future<void> _takePhoto() async {
    if (_cameraProblem != null) setState(() => _cameraProblem = null);
    try {
      await _rememberCapture();
      final xFile = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 90,
      );
      await _forgetCapture();
      if (!mounted) return;
      if (xFile == null) {
        // Cancelling the first shot leaves; cancelling a retake keeps the
        // photo already taken.
        if (_capturedFile == null) Navigator.pop(context);
        return;
      }
      setState(() {
        _capturedFile = File(xFile.path);
        _recoveredFor = null;
        _cameraBlocked = false;
      });
    } on PlatformException catch (e, st) {
      await _forgetCapture();
      log.warning('Camera error', e, st);
      if (!mounted) return;
      if (e.code == 'camera_access_denied') {
        await _onCameraRefused();
      } else {
        _showCameraProblem('camera_error');
      }
    } catch (e, st) {
      await _forgetCapture();
      log.warning('Camera error', e, st);
      if (mounted) _showCameraProblem('camera_error');
    }
  }

  // The page stays open on a camera failure: the gallery button below the
  // camera one is the way on when the camera cannot be used.
  void _showCameraProblem(String key) {
    SnackBarService.showError(LocServ.inst.t(key));
    setState(() => _cameraProblem = key);
  }

  Future<void> _onCameraRefused() async {
    final readiness = await _cameraPermission.status();
    if (!mounted) return;
    if (readiness != CameraReadiness.blocked) {
      SnackBarService.showWarning(LocServ.inst.t('camera_permission_denied'));
      setState(() => _cameraProblem = 'camera_permission_denied');
      return;
    }
    setState(() {
      _cameraProblem = 'camera_permission_required';
      _cameraBlocked = true;
    });
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('permission_required')),
        content: Text(LocServ.inst.t('camera_permission_required')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _openSettings();
            },
            child: Text(LocServ.inst.t('open_settings')),
          ),
        ],
      ),
    );
  }

  void _openSettings() {
    unawaited(_cameraPermission.openSystemSettings());
  }

  Future<void> _pickFromGallery() async {
    try {
      await _rememberCapture();
      final xFile = await _picker.pickImage(source: ImageSource.gallery);
      await _forgetCapture();
      if (xFile == null || !mounted) return;
      setState(() {
        _capturedFile = File(xFile.path);
        _recoveredFor = null;
      });
    } catch (e, st) {
      await _forgetCapture();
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
            cavePlaceUuid: _cavePlaceUuid,
            caveUuid: _caveUuid,
            caveAreaUuid: _caveAreaUuid,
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
          cavePlaceUuid: _cavePlaceUuid,
          caveUuid: _caveUuid,
          caveAreaUuid: _caveAreaUuid,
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
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      LocServ.inst.t(_cameraProblem ?? 'waiting_for_camera'),
                      textAlign: TextAlign.center,
                    ),
                  ),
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
                  if (_cameraBlocked) ...[
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: _openSettings,
                      icon: const Icon(Icons.settings),
                      label: Text(LocServ.inst.t('open_settings')),
                    ),
                  ],
                ],
              ),
            )
          : Column(
              children: [
                if (_recoveredFor != null)
                  RecoveredPhotoNote(contextLost: _recoveredFor!.contextLost),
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
