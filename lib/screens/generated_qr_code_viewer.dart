import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/cave_place_qr_generator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/screens/settings/settings_pdf_output_page.dart';
import 'package:speleoloc/screens/settings/settings_qr_generation_page.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/services/storage/generated_files_export_service.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/generated_qr_image_grid.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/protected_caves/confirm_protected_export.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:pdfx/pdfx.dart';

/// Viewer screen for generated QR code PDFs and images.
///
/// Loads configuration, generates the PDF or the images internally, and
/// displays them inline.
/// Provides toolbar buttons to regenerate, open QR settings, and open PDF
/// output settings.
class GeneratedQRCodeViewer extends ConsumerStatefulWidget {
  final Uuid? caveUuid;
  final List<CavePlace>? cavePlaces;
  final GeneratedFilesExportService exporter;

  const GeneratedQRCodeViewer({
    super.key,
    this.caveUuid,
    this.cavePlaces,
    this.exporter = const GeneratedFilesExportService(),
  }) : assert(
         (caveUuid == null) != (cavePlaces == null),
         'Provide exactly one of caveUuid or cavePlaces, not both or neither.',
       );

  @override
  ConsumerState<GeneratedQRCodeViewer> createState() =>
      _GeneratedQRCodeViewerState();
}

class _GeneratedQRCodeViewerState extends ConsumerState<GeneratedQRCodeViewer>
    with
        AppBarMenuMixin<GeneratedQRCodeViewer>,
        ProductTourMixin<GeneratedQRCodeViewer> {
  @override
  String get tourId => 'generated_qr_viewer';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'pdf',
      titleLocKey: 'tour_generated_qr_viewer_pdf_title',
      bodyLocKey: 'tour_generated_qr_viewer_pdf_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_generated_qr_viewer_menu_title',
      bodyLocKey: 'tour_generated_qr_viewer_menu_body',
    ),
  ];

  GenerationResult? _result;
  bool _isGenerating = false;
  String? _error;
  PdfControllerPinch? _pdfController;

  /// Counts the runs of [_generate]: returning from a settings page starts a
  /// new one while an older run may still be going, and only the latest may
  /// publish its result.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  @override
  void dispose() {
    _pdfController?.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final generation = ++_generation;
    bool isStale() => !mounted || generation != _generation;
    setState(() {
      _isGenerating = true;
      _error = null;
    });

    // Dispose previous PDF controller
    _pdfController?.dispose();
    _pdfController = null;

    try {
      // Load cave (only if caveUuid is provided)
      final cave = widget.caveUuid != null
          ? await ref.read(caveRepositoryProvider).findById(widget.caveUuid!)
          : null;

      // Load output kind preference
      final outputKind = await ref
          .read(configurationRepositoryProvider)
          .readString('qr_output_kind');
      final asPdf = (outputKind ?? 'pdf') == 'pdf';

      // Load full QR generation config (JSON)
      final cfg = await ref
          .read(configurationRepositoryProvider)
          .readJson(qrGenerationConfigKey);

      // Load PDF output config (grid, template)
      final pdfCfg = await ref
          .read(configurationRepositoryProvider)
          .readJson(pdfOutputConfigKey);

      // Get cave places
      final cavePlaces =
          widget.cavePlaces ??
          await ref
              .read(cavePlaceRepositoryProvider)
              .getCavePlaces(widget.caveUuid!);

      // Resolve owning-cave titles so the label template's @cave_title works
      // per place — including a batch that spans multiple caves. The single
      // caveUuid path already has its cave loaded; the explicit-places path
      // resolves every referenced cave in one query.
      final caveTitleByCaveUuid = <Uuid, String>{};
      if (cave != null) {
        caveTitleByCaveUuid[cave.uuid] = cave.title;
      } else {
        final neededCaveIds = {for (final p in cavePlaces) p.caveUuid};
        if (neededCaveIds.isNotEmpty) {
          final caves = await ref.read(caveRepositoryProvider).getCaves();
          for (final c in caves) {
            if (neededCaveIds.contains(c.uuid)) {
              caveTitleByCaveUuid[c.uuid] = c.title;
            }
          }
        }
      }

      // Build generation preferences from config
      final genPrefs = GenerationPreferences(
        asPdf: asPdf,
        includeTitle: cfg['includeTitle'] ?? true,
        dpi: cfg['dpi'] ?? 300,
        backgroundColor: cfg['backgroundColor'] ?? 0xFFFFFFFF,
        imageFormat: cfg['imageFormat'] ?? 'png',
        qrSizePx: cfg['qrSizePx'] ?? 400,
        imagePaddingPx: cfg['imagePaddingPx'] ?? 24,
        labelFontSize: (cfg['labelFontSize'] is num)
            ? (cfg['labelFontSize'] as num).toDouble()
            : (cfg['labelFontSize'] ?? 18.0),
        labelFontFamily: cfg['labelFontFamily'] ?? 'Helvetica',
        qrBgColor: cfg['qrBgColor'] ?? 0xFFFFFFFF,
        qrFgColor: cfg['qrFgColor'] ?? 0xFF000000,
        exportImagesAsZip: cfg['exportImagesAsZip'] ?? true,
        qrErrorCorrectionLevel: cfg['qrErrorCorrectionLevel'] ?? 'M',
        pdfGridColumns: pdfCfg['gridColumns'] ?? 4,
        pdfGridRows: pdfCfg['gridRows'] ?? 5,
        labelTemplate: pdfCfg['labelTemplate'] ?? defaultLabelTemplate,
        pdfQrPaddingH: (cfg['pdfQrPaddingH'] is num)
            ? (cfg['pdfQrPaddingH'] as num).toDouble()
            : 2.0,
        pdfQrPaddingV: (cfg['pdfQrPaddingV'] is num)
            ? (cfg['pdfQrPaddingV'] as num).toDouble()
            : 2.0,
        caveTitle: cave?.title,
        areaTitle: null,
        caveTitleByCaveUuid: caveTitleByCaveUuid,
        includeDeepLinkPrefix: cfg['includeDeepLinkPrefix'] ?? true,
        labelUrlPrefix: cfg['labelUrlPrefix'] as String?,
      );

      final generator = CavePlaceQRCodePDFGenerator();
      final result = await generator.generate(cavePlaces, genPrefs);

      if (isStale()) return;

      // Set up inline PDF viewer if there's a PDF file
      final pdfFile = result.files
          .where((f) => f.mimeType == 'application/pdf')
          .firstOrNull;
      if (pdfFile != null) {
        final tmpPath = await _writeTempFile(pdfFile.name, pdfFile.bytes);
        if (isStale()) return;
        _pdfController = PdfControllerPinch(
          document: PdfDocument.openFile(tmpPath),
        );
      }

      setState(() {
        _result = result;
        _isGenerating = false;
      });
    } catch (e, st) {
      AppLogger.of('GeneratedQrCodeViewer').warning('generation failed', e, st);
      if (isStale()) return;
      setState(() {
        _error = LocServ.inst.t('qr_generate_failed');
        _isGenerating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('generated_qr_codes')),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      floatingActionButton: _result?.files.isNotEmpty ?? false
          ? FloatingActionButton.extended(
              onPressed: () => _exportResult(context),
              icon: const Icon(Icons.download),
              label: Text(LocServ.inst.t('export')),
            )
          : null,
      body: Column(
        key: tourKeys['pdf'],
        children: [
          // Toolbar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: LocServ.inst.t('regenerate_pdf'),
                  onPressed: _isGenerating ? null : _generate,
                ),
                IconButton(
                  icon: const Icon(Icons.qr_code),
                  tooltip: LocServ.inst.t('settings_qr_generation_settings'),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SettingsQrGenerationPage(),
                      ),
                    );
                    if (autoRefreshQrAfterSettings && mounted) {
                      unawaited(_generate());
                    }
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.picture_as_pdf),
                  tooltip: LocServ.inst.t('settings_pdf_output_settings'),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SettingsPdfOutputPage(),
                      ),
                    );
                    if (autoRefreshQrAfterSettings && mounted) {
                      unawaited(_generate());
                    }
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (!_isGenerating && (_result?.skippedWithoutCode ?? 0) > 0)
            _buildSkippedNotice(_result!.skippedWithoutCode),
          // Content area
          Expanded(child: _buildContent()),
        ],
      ),
    );
  }

  Widget _buildSkippedNotice(int skipped) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              LocServ.inst.plural('qr_places_without_code_skipped', skipped, {
                'count': '$skipped',
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent() {
    if (_isGenerating) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(LocServ.inst.t('generating_pdf')),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Text(_error!, style: const TextStyle(color: Colors.red)),
        ),
      );
    }

    if (_result == null) {
      return Center(child: Text(LocServ.inst.t('no_generated_files')));
    }

    // Show inline PDF if available
    if (_pdfController != null) {
      return PdfViewPinch(
        controller: _pdfController!,
        scrollDirection: Axis.vertical,
      );
    }

    final images = _result!.files
        .where((f) => f.mimeType.startsWith('image/'))
        .toList();
    if (images.isNotEmpty) return GeneratedQrImageGrid(images: images);

    return Center(child: Text(LocServ.inst.t('no_generated_files')));
  }

  // ignore: unused_element
  Future<void> _viewPdfInApp(BuildContext context, GeneratedFile f) async {
    try {
      final tmpPath = await _writeTempFile(f.name, f.bytes);
      if (!context.mounted) return;
      unawaited(
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => _InAppPdfViewer(filePath: tmpPath, title: f.name),
          ),
        ),
      );
    } catch (e, st) {
      AppLogger.of('GeneratedQrCodeViewer').warning('PDF not opened', e, st);
      SnackBarService.showError(LocServ.inst.t('pdf_open_failed'));
    }
  }

  Future<void> _exportResult(BuildContext context) async {
    final result = _result;
    if (result == null) return;
    final places = widget.cavePlaces;
    if (!await confirmProtectedExport(
      context,
      ref.read(protectedCavesServiceProvider),
      places != null
          ? LeavingPlaces({for (final place in places) place.uuid})
          : LeavingCaves({widget.caveUuid!}),
    )) {
      return;
    }
    if (!context.mounted) return;
    final loc = LocServ.inst;
    final exporter = widget.exporter;

    try {
      final FilesSaveOutcome? outcome;
      if (result.zipBytes != null) {
        outcome = await exporter.saveOne(
          'qr_codes.zip',
          result.zipBytes!,
          dialogTitle: loc.t('save'),
        );
      } else if (result.files.length == 1) {
        final single = result.files.first;
        outcome = await exporter.saveOne(
          single.name,
          single.bytes,
          dialogTitle: loc.t('save'),
        );
      } else {
        outcome = await exporter.saveMany(
          {for (final f in result.files) f.name: f.bytes},
          saveDialogTitle: loc.t('save'),
          folderDialogTitle: loc.t('choose_folder_save_files'),
        );
      }
      if (outcome == null || !context.mounted) return;
      SnackBarService.showSuccess(
        '${loc.t('files_saved')}: ${outcome.location ?? outcome.count}',
      );
    } catch (e, st) {
      AppLogger.of('GeneratedQrCodeViewer').warning('files not saved', e, st);
      if (context.mounted) {
        SnackBarService.showError(loc.t('files_save_failed'));
      }
    }
  }

  Future<String> _writeTempFile(String name, Uint8List bytes) async {
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/$name';
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }
}

/// In-app PDF viewer using the pdfx package (same rendering as documentation files).
class _InAppPdfViewer extends ConsumerStatefulWidget {
  final String filePath;
  final String title;

  const _InAppPdfViewer({required this.filePath, required this.title});

  @override
  ConsumerState<_InAppPdfViewer> createState() => _InAppPdfViewerState();
}

class _InAppPdfViewerState extends ConsumerState<_InAppPdfViewer> {
  PdfControllerPinch? _pdfController;

  @override
  void initState() {
    super.initState();
    try {
      _pdfController = PdfControllerPinch(
        document: PdfDocument.openFile(widget.filePath),
      );
    } catch (e, st) {
      AppLogger.of(
        'GeneratedQrCodeViewer',
      ).warning('Failed to open PDF ${widget.filePath}', e, st);
      _pdfController = null;
    }
  }

  @override
  void dispose() {
    _pdfController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: _pdfController == null
          ? Center(child: Text(LocServ.inst.t('error')))
          : PdfViewPinch(
              controller: _pdfController!,
              scrollDirection: Axis.vertical,
            ),
    );
  }
}
