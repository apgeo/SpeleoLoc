import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/cave_place_qr_generator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/qr_label_payload.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/qr_generation_defaults.dart';
import 'package:speleoloc/widgets/protected_caves/confirm_protected_export.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Full-featured QR code preview dialog for a [CavePlace].
///
/// Renders the QR image using [QrImageRenderer] with the current generation
/// settings and displays it in a properly sized, zoomable dialog.
class CavePlaceQrPreviewDialog extends ConsumerStatefulWidget {
  final CavePlace cavePlace;

  /// When set, overrides [cavePlace.placeCodeIdentifier] for the preview.
  /// Use this to preview unsaved changes before the user hits save.
  final String? qrIdentifierOverride;

  const CavePlaceQrPreviewDialog({
    super.key,
    required this.cavePlace,
    this.qrIdentifierOverride,
  });

  @override
  ConsumerState<CavePlaceQrPreviewDialog> createState() =>
      _CavePlaceQrPreviewDialogState();

  /// Show the QR preview dialog for [cavePlace].
  /// [qrIdentifierOverride] lets callers preview a code that has not
  /// been saved yet (e.g. an unsaved value in the form field).
  /// Does nothing if there is no code identifier to render.
  static void show(
    BuildContext context,
    CavePlace cavePlace, {
    String? qrIdentifierOverride,
  }) {
    final effectiveQr = qrIdentifierOverride ?? cavePlace.placeCodeIdentifier;
    if (effectiveQr == null || effectiveQr.isEmpty) return;
    showDialog(
      context: context,
      builder: (_) => CavePlaceQrPreviewDialog(
        cavePlace: cavePlace,
        qrIdentifierOverride: qrIdentifierOverride,
      ),
    );
  }
}

class _CavePlaceQrPreviewDialogState
    extends ConsumerState<CavePlaceQrPreviewDialog> {
  GenerationPreferences? _prefs;
  bool _loading = true;
  String? _error;
  bool _exporting = false;
  final _qrRepaintKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final cfg = await SettingsHelper.loadJsonConfig(
        qrGenerationConfigKey,
        () => <String, dynamic>{},
      );
      final prefs = GenerationPreferences(
        includeTitle: cfg['includeTitle'] ?? true,
        qrSizePx: cfg['qrSizePx'] ?? QrGenerationDefaults.qrSizePx,
        imagePaddingPx:
            cfg['imagePaddingPx'] ?? QrGenerationDefaults.imagePaddingPx,
        labelFontSize: (cfg['labelFontSize'] is num)
            ? (cfg['labelFontSize'] as num).toDouble()
            : QrGenerationDefaults.labelFontSize,
        qrBgColor: cfg['qrBgColor'] ?? QrGenerationDefaults.qrBgColor,
        qrFgColor: cfg['qrFgColor'] ?? QrGenerationDefaults.qrFgColor,
        qrErrorCorrectionLevel:
            cfg['qrErrorCorrectionLevel'] ??
            QrGenerationDefaults.errorCorrectionLevel,
        includeDeepLinkPrefix: cfg['includeDeepLinkPrefix'] ?? true,
        labelUrlPrefix: cfg['labelUrlPrefix'] as String?,
      );
      if (mounted) {
        setState(() {
          _prefs = prefs;
          _loading = false;
        });
      }
    } catch (e, st) {
      AppLogger.of(
        'CavePlaceQrPreviewDialog',
      ).warning('QR settings not loaded', e, st);
      if (mounted) {
        setState(() {
          _error = LocServ.inst.t('qr_settings_load_failed');
          _loading = false;
        });
      }
    }
  }

  int _ecLevel(String level) {
    switch (level.toUpperCase()) {
      case 'L':
        return QrErrorCorrectLevel.L;
      case 'Q':
        return QrErrorCorrectLevel.Q;
      case 'H':
        return QrErrorCorrectLevel.H;
      default:
        return QrErrorCorrectLevel.M;
    }
  }

  /// Returns the single-letter code for a [QrErrorCorrectLevel] integer.
  String _ecLevelLetter(int level) {
    switch (level) {
      case QrErrorCorrectLevel.L:
        return 'L';
      case QrErrorCorrectLevel.Q:
        return 'Q';
      case QrErrorCorrectLevel.H:
        return 'H';
      default:
        return 'M';
    }
  }

  /// Returns the localised description for a [QrErrorCorrectLevel] integer.
  String _ecLevelDescription(int level) {
    switch (level) {
      case QrErrorCorrectLevel.L:
        return LocServ.inst.t('qr_ec_low');
      case QrErrorCorrectLevel.Q:
        return LocServ.inst.t('qr_ec_quartile');
      case QrErrorCorrectLevel.H:
        return LocServ.inst.t('qr_ec_high');
      default:
        return LocServ.inst.t('qr_ec_medium');
    }
  }

  void _showQrInfoDialog(BuildContext context, String qrId) {
    if (_prefs == null) return;
    final prefs = _prefs!;
    final payload = QrLabelPayload.compose(
      qrId,
      urlPrefix: prefs.labelUrlPrefix,
      includeDeepLinkPrefix: prefs.includeDeepLinkPrefix,
    );
    final ecLevelInt = _ecLevel(prefs.qrErrorCorrectionLevel);

    // Compute actual QR version and module count using the qr package.
    // QrCode.fromData sets typeNumber and moduleCount as final fields;
    // no separate make() call is needed in qr 3.x.
    int? version;
    int? moduleCount;
    try {
      final code = QrCode.fromData(
        data: payload,
        errorCorrectLevel: ecLevelInt,
      );
      version = code.typeNumber;
      moduleCount = code.moduleCount;
    } catch (e, st) {
      AppLogger.of(
        'CavePlaceQrPreviewDialog',
      ).fine('QR code analysis failed', e, st);
      version = null;
      moduleCount = null;
    }

    final letter = _ecLevelLetter(ecLevelInt);
    final desc = _ecLevelDescription(ecLevelInt);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('qr_code_info')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (version != null) ...[
                _InfoRow(
                  label: LocServ.inst.t('qr_version'),
                  value: version.toString(),
                ),
                _InfoRow(
                  label: LocServ.inst.t('qr_modules'),
                  value: '$moduleCount×$moduleCount',
                ),
              ],
              _InfoRow(
                label: LocServ.inst.t('qr_error_correction_level'),
                value: '$letter – $desc',
              ),
              const SizedBox(height: 8),
              Text(
                LocServ.inst.t('qr_payload'),
                style: Theme.of(ctx).textTheme.labelSmall,
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SelectableText(
                      payload,
                      style: Theme.of(
                        ctx,
                      ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 18),
                    tooltip: LocServ.inst.t('debug_info_copy_value'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: payload));
                      SnackBarService.showSuccess(
                        LocServ.inst.t('debug_info_copied'),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(LocServ.inst.t('close')),
          ),
        ],
      ),
    );
  }

  Widget _buildQrContent(String qrId) {
    final prefs = _prefs!;
    final padding = prefs.imagePaddingPx.toDouble();
    return RepaintBoundary(
      key: _qrRepaintKey,
      child: Container(
        color: Color(prefs.qrBgColor),
        padding: EdgeInsets.all(padding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: QrImageView(
                data: QrLabelPayload.compose(
                  qrId,
                  urlPrefix: prefs.labelUrlPrefix,
                  includeDeepLinkPrefix: prefs.includeDeepLinkPrefix,
                ),
                version: QrVersions.auto,
                gapless: true,
                errorCorrectionLevel: _ecLevel(prefs.qrErrorCorrectionLevel),
                backgroundColor: Color(prefs.qrBgColor),
                // the small individual modules/boxes in the qr code image used for encoding data
                dataModuleStyle: QrDataModuleStyle(
                  color: Color(prefs.qrFgColor),
                  dataModuleShape: QrDataModuleShape.square,
                ),
                // the big modules/boxes in the qr code image corners used for orientation detection by scanners
                eyeStyle: QrEyeStyle(
                  eyeShape: QrEyeShape.square,
                  color: Color(prefs.qrFgColor),
                ),
              ),
            ),
            if (prefs.includeTitle && widget.cavePlace.title.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                widget.cavePlace.title,
                style: TextStyle(
                  fontSize: prefs.labelFontSize,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Returns the best available "Pictures" directory for the current platform.
  Future<Directory> _resolvePicturesDirectory() async {
    try {
      if (Platform.isAndroid) {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          final parts = ext.path.split('/');
          final androidIdx = parts.indexOf('Android');
          if (androidIdx > 0) {
            final root = parts.sublist(0, androidIdx).join('/');
            final dir = Directory('$root/Pictures');
            if (!await dir.exists()) await dir.create(recursive: true);
            return dir;
          }
        }
      } else if (!Platform.isIOS) {
        final homeKey = Platform.isWindows ? 'USERPROFILE' : 'HOME';
        final home = Platform.environment[homeKey];
        if (home != null) {
          final sep = Platform.isWindows ? r'\' : '/';
          final dir = Directory('$home${sep}Pictures');
          if (await dir.exists()) return dir;
        }
        final downloads = await getDownloadsDirectory();
        if (downloads != null) return downloads;
      }
    } catch (e, st) {
      AppLogger.of(
        'CavePlaceQrPreviewDialog',
      ).fine('_getSaveDirectory failed, falling back to app documents', e, st);
    }
    return getApplicationDocumentsDirectory();
  }

  Future<void> _exportImage(BuildContext context) async {
    final effectiveId =
        widget.qrIdentifierOverride ?? widget.cavePlace.placeCodeIdentifier;
    if (effectiveId == null ||
        effectiveId.isEmpty ||
        _prefs == null ||
        _exporting) {
      return;
    }
    if (!await confirmProtectedExport(
      context,
      ref.read(protectedCavesServiceProvider),
      LeavingPlaces({widget.cavePlace.uuid}),
    )) {
      return;
    }
    if (!context.mounted || _exporting) return;

    // Capture the live rendered widget — this is correct by definition since
    // it is exactly what the user sees, and avoids the off-screen canvas
    // sizing issues that plague QrPainter-based rendering.
    setState(() => _exporting = true);
    Uint8List bytes;
    try {
      final boundary =
          _qrRepaintKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) throw StateError('QR widget is not rendered yet');
      // pixelRatio: 3 gives ~1200 px for a typical 400 px logical QR, matching
      // the quality of a direct high-DPI render.
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null)
        throw StateError('Failed to encode QR image to PNG');
      bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
    } catch (e, st) {
      AppLogger.of(
        'CavePlaceQrPreviewDialog',
      ).warning('QR image not encoded', e, st);
      if (mounted) {
        setState(() => _exporting = false);
        SnackBarService.showError(LocServ.inst.t('qr_image_export_failed'));
      }
      return;
    }
    // The export stays "in progress" until the file is written: unlocking it
    // here would let a second tap open a second save dialog.
    try {
      if (context.mounted) await _offerSave(context, bytes);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _offerSave(BuildContext context, Uint8List bytes) async {
    final placeName = widget.cavePlace.title.replaceAll(
      RegExp(r'[^\w\-]'),
      '_',
    );
    final fileName = 'qr_$placeName.png';
    final picturesDir = await _resolvePicturesDirectory();
    if (!context.mounted) return;

    // Ask the user where to save.
    final saveToCustom = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('export')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(fileName, style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(LocServ.inst.t('export_to_pictures')),
              subtitle: Text(
                picturesDir.path,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_open),
              title: Text(LocServ.inst.t('export_choose_location')),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(LocServ.inst.t('cancel')),
          ),
        ],
      ),
    );

    if (saveToCustom == null || !context.mounted) return;

    try {
      if (saveToCustom) {
        if (Platform.isAndroid || Platform.isIOS) {
          // Scoped storage: the system save dialog writes the bytes itself,
          // so no storage permission (or dart:io folder write) is needed.
          final output = await FilePicker.platform.saveFile(
            dialogTitle: LocServ.inst.t('export'),
            fileName: fileName,
            bytes: bytes,
          );
          if (output == null || !context.mounted) return;
          SnackBarService.showSuccess(
            '${LocServ.inst.t('files_saved')}: $output',
          );
        } else {
          final output = await FilePicker.platform.saveFile(
            dialogTitle: LocServ.inst.t('export'),
            fileName: fileName,
            bytes: bytes,
          );
          if (output == null || !context.mounted) return;
          await File(output).writeAsBytes(bytes);
          if (context.mounted) {
            SnackBarService.showSuccess(
              '${LocServ.inst.t('files_saved')}: $output',
            );
          }
        }
      } else {
        var targetDir = picturesDir;
        if (Platform.isAndroid) {
          // Android 9 and below gate the shared-Pictures write behind the
          // legacy storage permission; 10+ ignores the request (media
          // contributions need no permission), so the result is unchecked
          // and the directory is re-resolved after a possible grant.
          await Permission.storage.request();
          targetDir = await _resolvePicturesDirectory();
        }
        final file = File('${targetDir.path}/$fileName');
        await file.writeAsBytes(bytes);
        if (context.mounted) {
          SnackBarService.showSuccess(
            '${LocServ.inst.t('files_saved')}: ${file.path}',
          );
        }
      }
    } catch (e, st) {
      AppLogger.of(
        'CavePlaceQrPreviewDialog',
      ).warning('QR image not saved', e, st);
      if (context.mounted) {
        SnackBarService.showError(LocServ.inst.t('files_save_failed'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final effectiveId =
        widget.qrIdentifierOverride ?? widget.cavePlace.placeCodeIdentifier;
    final hasEffectiveId = effectiveId != null && effectiveId.isNotEmpty;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Title row
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.cavePlace.title,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // QR content area
            if (_loading)
              const SizedBox(
                height: 200,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              SizedBox(
                height: 200,
                child: Center(
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              )
            else if (hasEffectiveId)
              _buildQrContent(effectiveId)
            else
              SizedBox(
                height: 200,
                child: Center(
                  child: Text(LocServ.inst.t('no_qr_code_defined')),
                ),
              ),
            const SizedBox(height: 4),
            // QR code number label
            if (hasEffectiveId)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '#$effectiveId',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ),
            // Bottom action row
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _exporting
                    ? const Padding(
                        padding: EdgeInsets.all(8),
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : IconButton(
                        icon: const Icon(Icons.download),
                        tooltip: LocServ.inst.t('export'),
                        onPressed: (_prefs != null && hasEffectiveId)
                            ? () => _exportImage(context)
                            : null,
                      ),
                IconButton(
                  icon: const Icon(Icons.info_outline),
                  tooltip: LocServ.inst.t('qr_code_info'),
                  onPressed: (_prefs != null && hasEffectiveId)
                      ? () => _showQrInfoDialog(context, effectiveId)
                      : null,
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(LocServ.inst.t('close')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Simple two-column label/value row used inside the QR info dialog.
class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: Theme.of(context).textTheme.labelSmall),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
