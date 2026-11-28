import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:barcode/barcode.dart' show BarcodeQRCorrectionLevel;

import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/file_name_text.dart';
import 'package:speleoloc/utils/qr_generation_defaults.dart';
import 'package:speleoloc/utils/qr_label_payload.dart';
import 'package:speleoloc/utils/qr_label_template_engine.dart';

// ---------------------------------------------------------------------------
// Data classes
// ---------------------------------------------------------------------------

/// All user-configurable QR generation settings.
class GenerationPreferences {
  /// Output kind: true -> PDF, false -> images.
  final bool asPdf;

  /// Include place title as label below the QR code.
  final bool includeTitle;

  /// DPI hint (future use / PDF scaling).
  final int dpi;

  /// Background color (ARGB int).
  final int backgroundColor;

  /// Image format hint: "png".
  final String imageFormat;

  /// QR module size in pixels (width = height of the QR square).
  final int qrSizePx;

  /// Padding around each individual QR image (pixels).
  final int imagePaddingPx;

  /// Label font size (pixels for images, pt for PDF).
  final double labelFontSize;

  /// Label font family (used in PDF only).
  final String labelFontFamily;

  /// QR background color (ARGB int).
  final int qrBgColor;

  /// QR foreground (module) color (ARGB int).
  final int qrFgColor;

  /// Pack all generated images into a single ZIP archive.
  final bool exportImagesAsZip;

  /// QR error correction level: 'L','M','Q','H'.
  final String qrErrorCorrectionLevel;

  /// Number of QR code columns per PDF page.
  final int pdfGridColumns;

  /// Number of QR code rows per PDF page.
  final int pdfGridRows;

  /// Label template string with @variables and optional #fz/#fc formatting.
  final String labelTemplate;

  /// Horizontal padding around each QR cell in the PDF grid (pt).
  final double pdfQrPaddingH;

  /// Vertical padding around each QR cell in the PDF grid (pt).
  final double pdfQrPaddingV;

  /// Cave title for template resolution.
  final String? caveTitle;

  /// Area title for template resolution.
  final String? areaTitle;

  /// Per-cave title lookup (`caveUuid → title`). When present, the label
  /// template's `@cave_title` resolves to each place's OWN cave, so a batch
  /// spanning multiple caves labels every code with the right cave. Falls
  /// back to the single [caveTitle] when a place's cave is absent here.
  final Map<Uuid, String>? caveTitleByCaveUuid;

  /// When true (default), the printed QR payload is prefixed with
  /// [deepLinkPrefix] (e.g. `sp://`). The stored
  /// `qr_code_resource_identifier` is **not** affected — the prefix
  /// only appears in the encoded image.
  ///
  /// Ignored when [labelUrlPrefix] is set, which is the prefix a stranger's
  /// phone can open.
  final bool includeDeepLinkPrefix;

  /// A club installation's landing address — `https://speo.example.org/q/`.
  ///
  /// When set, the square encodes that address followed by the code, which a
  /// camera app opens in a browser **and** which this application's own
  /// scanner still resolves, because it strips a URL down to the text after
  /// its last delimiter. A `sp://` label resolves only in this application,
  /// and no server can make one resolve anywhere else.
  ///
  /// Two labels printed at different times are not interchangeable: an
  /// installation that has already printed `sp://` squares keeps them working
  /// through the application and gains nothing here until they are reprinted.
  final String? labelUrlPrefix;

  const GenerationPreferences({
    this.asPdf = true,
    this.includeTitle = true,
    this.dpi = QrGenerationDefaults.dpi,
    this.backgroundColor = QrGenerationDefaults.backgroundColor,
    this.imageFormat = QrGenerationDefaults.imageFormat,
    this.qrSizePx = QrGenerationDefaults.qrSizePx,
    this.imagePaddingPx = QrGenerationDefaults.imagePaddingPx,
    this.labelFontSize = QrGenerationDefaults.labelFontSize,
    this.labelFontFamily = QrGenerationDefaults.labelFontFamily,
    this.qrBgColor = QrGenerationDefaults.qrBgColor,
    this.qrFgColor = QrGenerationDefaults.qrFgColor,
    this.exportImagesAsZip = true,
    this.qrErrorCorrectionLevel = QrGenerationDefaults.errorCorrectionLevel,
    this.pdfGridColumns = QrGenerationDefaults.pdfGridColumns,
    this.pdfGridRows = QrGenerationDefaults.pdfGridRows,
    this.labelTemplate = '@place_title, @depth',
    this.pdfQrPaddingH = QrGenerationDefaults.pdfQrPaddingH,
    this.pdfQrPaddingV = QrGenerationDefaults.pdfQrPaddingV,
    this.caveTitle,
    this.areaTitle,
    this.caveTitleByCaveUuid,
    this.includeDeepLinkPrefix = true,
    this.labelUrlPrefix,
  });

  /// Cave title to use for [place]'s label — prefers the per-cave
  /// [caveTitleByCaveUuid] map (so a multi-cave batch resolves `@cave_title`
  /// per place), falling back to the single [caveTitle].
  String? caveTitleFor(CavePlace place) =>
      caveTitleByCaveUuid?[place.caveUuid] ?? caveTitle;
}

/// A single generated output file (image or PDF), stored in memory.
class GeneratedFile {
  final String name;
  final Uint8List bytes;
  final String mimeType;

  GeneratedFile({
    required this.name,
    required this.bytes,
    required this.mimeType,
  });
}

/// Container for the full generation output: individual files plus an
/// optional ZIP archive containing all of them.
class GenerationResult {
  final List<GeneratedFile> files;
  final Uint8List? zipBytes;

  /// Places left out because they have neither a QR code resource
  /// identifier nor a place code identifier to encode.
  final int skippedWithoutCode;

  GenerationResult({
    required this.files,
    this.zipBytes,
    this.skippedWithoutCode = 0,
  });
}

// ---------------------------------------------------------------------------
// QR Image Renderer (helper module)
// ---------------------------------------------------------------------------

/// Renders a single cave-place QR code to a PNG [Uint8List].
///
/// Layout (top to bottom, centered):
///   padding
///   QR code (qrSizePx x qrSizePx)
///   gap (12 px)
///   Title text (if includeTitle, font size from prefs)
///   padding
///
/// The final image width = qrSizePx + 2 * imagePaddingPx.
/// The height is computed dynamically based on whether a title is included.
class QrImageRenderer {
  /// Render a single QR code image for [place] using [prefs].
  static Future<Uint8List> render(
    CavePlace place,
    GenerationPreferences prefs,
  ) async {
    final data = _qrDataForPlace(place, prefs);
    final qrSize = prefs.qrSizePx.toDouble();
    final padding = prefs.imagePaddingPx.toDouble();

    final ecLevel = _parseEcLevel(prefs.qrErrorCorrectionLevel);

    final qrPainter = QrPainter(
      data: data,
      version: QrVersions.auto,
      gapless: true,
      dataModuleStyle: QrDataModuleStyle(color: ui.Color(prefs.qrFgColor)),
      eyeStyle: QrEyeStyle(
        eyeShape: QrEyeShape.square,
        color: ui.Color(prefs.qrFgColor),
      ),
      errorCorrectionLevel: ecLevel,
    );

    // Resolve the label from the configured template (e.g. "@place_title,
    // @depth") — the same template the PDF path uses — instead of only the
    // place title, so image and PDF output agree. `resolve` returns plain
    // text with #fz/#fc directives stripped; the image path renders it in a
    // single style (multi-line supported via embedded newlines).
    TextPainter? titlePainter;
    final labelText = prefs.includeTitle
        ? QrLabelTemplateEngine.resolve(
            template: prefs.labelTemplate,
            place: place,
            caveTitle: prefs.caveTitleFor(place),
            areaTitle: prefs.areaTitle,
          )
        : '';
    if (labelText.isNotEmpty) {
      titlePainter = TextPainter(
        text: TextSpan(
          text: labelText,
          style: TextStyle(
            // The label sits on the image background, not on the QR's own.
            color: ui.Color(prefs.backgroundColor).computeLuminance() > 0.5
                ? const Color(0xFF000000)
                : const Color(0xFFFFFFFF),
            fontSize: prefs.labelFontSize,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      );
      titlePainter.layout(maxWidth: qrSize);
    }

    final titleGap = titlePainter != null ? 12.0 : 0.0;
    final titleHeight = titlePainter?.height ?? 0.0;

    final imgWidth = qrSize + 2 * padding;
    final imgHeight = padding + qrSize + titleGap + titleHeight + padding;

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);

    // Background
    final bgPaint = Paint()..color = ui.Color(prefs.backgroundColor);
    canvas.drawRect(ui.Rect.fromLTWH(0, 0, imgWidth, imgHeight), bgPaint);

    // The QR's light modules and its quiet zone are left unpainted by the
    // painter, so they need their own colour, as the preview shows them; a
    // dark background behind them makes the printed square unscannable.
    final qrTileHeight =
        padding + qrSize + (titlePainter != null ? titleGap : padding);
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, imgWidth, qrTileHeight),
      Paint()..color = ui.Color(prefs.qrBgColor),
    );

    // QR code (drawn inside padded area)
    canvas.save();
    canvas.translate(padding, padding);
    qrPainter.paint(canvas, ui.Size(qrSize, qrSize));
    canvas.restore();

    // Title text
    if (titlePainter != null) {
      final textX = (imgWidth - titlePainter.width) / 2;
      final textY = padding + qrSize + titleGap;
      titlePainter.paint(canvas, Offset(textX, textY));
    }

    final picture = recorder.endRecording();
    final uiImage = await picture.toImage(imgWidth.toInt(), imgHeight.toInt());
    final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Failed to convert QR image to byte data');
    }
    return Uint8List.view(byteData.buffer);
  }

  static int _parseEcLevel(String level) {
    switch (level.toUpperCase()) {
      case 'L':
        return QrErrorCorrectLevel.L;
      case 'Q':
        return QrErrorCorrectLevel.Q;
      case 'H':
        return QrErrorCorrectLevel.H;
      case 'M':
      default:
        return QrErrorCorrectLevel.M;
    }
  }

  static String _qrDataForPlace(
    CavePlace place, [
    GenerationPreferences? prefs,
  ]) {
    // An emptied QR code field is stored as '' rather than null; the place
    // code is still what the plate should carry then.
    final qcri = place.qrCodeResourceIdentifier?.trim() ?? '';
    final raw = qcri.isNotEmpty
        ? qcri
        : (place.placeCodeIdentifier?.trim() ?? '');
    if (raw.isEmpty) return raw;
    return QrLabelPayload.compose(
      raw,
      urlPrefix: prefs?.labelUrlPrefix,
      includeDeepLinkPrefix: prefs?.includeDeepLinkPrefix ?? true,
    );
  }
}

// ---------------------------------------------------------------------------
// Main Generator
// ---------------------------------------------------------------------------

/// Generates QR code output for a list of cave places.
///
/// Depending on [GenerationPreferences.asPdf]:
/// - **PDF**: produces a single PDF with one QR per page.
/// - **Images**: produces one PNG per cave place, optionally zipped.
///
/// A place with no code to encode is left out and counted in
/// [GenerationResult.skippedWithoutCode]: its square would encode nothing,
/// and a printed square nobody can resolve is worse than none.
class CavePlaceQRCodePDFGenerator {
  Future<GenerationResult> generate(
    List<CavePlace> places,
    GenerationPreferences prefs, {
    bool returnZip = false,
  }) async {
    final printable = [
      for (final p in places)
        if (QrImageRenderer._qrDataForPlace(p, prefs).isNotEmpty) p,
    ];
    final skipped = places.length - printable.length;
    if (printable.isEmpty) {
      return GenerationResult(files: const [], skippedWithoutCode: skipped);
    }
    final result = prefs.asPdf
        ? await _generatePdf(printable, prefs)
        : await _generateImages(printable, prefs, returnZip: returnZip);
    return GenerationResult(
      files: result.files,
      zipBytes: result.zipBytes,
      skippedWithoutCode: skipped,
    );
  }

  // ---- PDF generation ----

  /// Load a TrueType font from bundled assets that supports
  /// Unicode characters (including Romanian diacritics like ț, ș, ă).
  Future<ByteData> _loadUnicodeFont() =>
      rootBundle.load('assets/fonts/Roboto-Regular.ttf');

  Future<ByteData> _loadUnicodeFontBold() async {
    try {
      return await rootBundle.load('assets/fonts/Roboto-Bold.ttf');
    } catch (_) {
      return _loadUnicodeFont();
    }
  }

  Future<GenerationResult> _generatePdf(
    List<CavePlace> places,
    GenerationPreferences prefs,
  ) async {
    // The asset bundle is reachable only from the UI isolate; the fonts'
    // bytes travel to the isolate that lays the sheet out.
    final font = await _loadUnicodeFont();
    final fontBold = await _loadUnicodeFontBold();
    final pdfBytes = await Isolate.run(
      () => _layOutPdf(places, prefs, font, fontBold),
    );
    final files = [
      GeneratedFile(
        name: 'cave_places_qr.pdf',
        bytes: pdfBytes,
        mimeType: 'application/pdf',
      ),
    ];

    return GenerationResult(files: files);
  }

  /// Lays the sheet out and serialises it. Every square is hundreds of
  /// vector rectangles and `save` subsets the font and deflates every page
  /// synchronously, so a large cave's sheet takes seconds: this runs on a
  /// background isolate. Static, so the closure sent there captures its
  /// arguments alone.
  static Future<Uint8List> _layOutPdf(
    List<CavePlace> places,
    GenerationPreferences prefs,
    ByteData fontData,
    ByteData fontBoldData,
  ) {
    final font = pw.Font.ttf(fontData);
    final fontBold = pw.Font.ttf(fontBoldData);

    final doc = pw.Document();

    final cols = prefs.pdfGridColumns.clamp(1, 10);
    final rows = prefs.pdfGridRows.clamp(1, 20);
    final perPage = cols * rows;

    // Split places into pages
    for (int pageStart = 0; pageStart < places.length; pageStart += perPage) {
      final pageEnd = (pageStart + perPage).clamp(0, places.length);
      final pagePlaces = places.sublist(pageStart, pageEnd);

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(12),
          build: (pw.Context ctx) {
            return pw.Column(
              children: List.generate(rows, (row) {
                return pw.Expanded(
                  child: pw.Row(
                    children: List.generate(cols, (col) {
                      final idx = row * cols + col;
                      if (idx >= pagePlaces.length) {
                        return pw.Expanded(child: pw.SizedBox());
                      }
                      final place = pagePlaces[idx];
                      // Single source of truth for the encoded payload,
                      // shared with the image path.
                      final data = QrImageRenderer._qrDataForPlace(
                        place,
                        prefs,
                      );

                      // Parse segments for potential font size/color overrides
                      final segments = QrLabelTemplateEngine.parseSegments(
                        template: prefs.labelTemplate,
                        place: place,
                        caveTitle: prefs.caveTitleFor(place),
                        areaTitle: prefs.areaTitle,
                      );

                      return pw.Expanded(
                        child: pw.Container(
                          padding: pw.EdgeInsets.symmetric(
                            horizontal: prefs.pdfQrPaddingH,
                            vertical: prefs.pdfQrPaddingV,
                          ),
                          child: pw.Column(
                            mainAxisAlignment: pw.MainAxisAlignment.center,
                            mainAxisSize: pw.MainAxisSize.min,
                            children: [
                              pw.Expanded(
                                child: pw.BarcodeWidget(
                                  barcode: pw.Barcode.qrCode(
                                    errorCorrectLevel: _pdfEcLevel(
                                      prefs.qrErrorCorrectionLevel,
                                    ),
                                  ),
                                  data: data,
                                  color: PdfColor.fromInt(prefs.qrFgColor),
                                  backgroundColor: PdfColor.fromInt(
                                    prefs.qrBgColor,
                                  ),
                                  textStyle: pw.TextStyle(
                                    font: font,
                                    fontBold: fontBold,
                                  ),
                                ),
                              ),
                              if (prefs.includeTitle) pw.SizedBox(height: 2),
                              if (prefs.includeTitle)
                                pw.RichText(
                                  textAlign: pw.TextAlign.center,
                                  text: pw.TextSpan(
                                    children: segments.map((seg) {
                                      PdfColor? segColor;
                                      if (seg.fontColor != null) {
                                        try {
                                          final colorInt = int.parse(
                                            'FF${seg.fontColor}',
                                            radix: 16,
                                          );
                                          segColor = PdfColor.fromInt(colorInt);
                                        } on FormatException catch (_) {}
                                      }
                                      return pw.TextSpan(
                                        text: seg.text,
                                        style: pw.TextStyle(
                                          font: font,
                                          fontBold: fontBold,
                                          fontSize:
                                              seg.fontSize ??
                                              (prefs.labelFontSize * 0.5).clamp(
                                                6,
                                                14,
                                              ),
                                          fontWeight: pw.FontWeight.bold,
                                          color: segColor,
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ),
                );
              }),
            );
          },
        ),
      );
    }

    return doc.save();
  }

  // ---- Image generation (one QR per image) ----

  Future<GenerationResult> _generateImages(
    List<CavePlace> places,
    GenerationPreferences prefs, {
    bool returnZip = false,
  }) async {
    final files = <GeneratedFile>[];

    // Same-titled places (common across caves: every cave has an
    // "Entrance") must not share a file name — Archive.addFile silently
    // REPLACES same-named entries, so colliding QR images would vanish
    // from the ZIP. Disambiguate with the cave title first, then a counter.
    final usedNames = <String>{};
    for (final place in places) {
      final imgBytes = await QrImageRenderer.render(place, prefs);
      var base = _sanitizeFilename(place.title);
      if (usedNames.contains('$base.png')) {
        final caveTitle = prefs.caveTitleFor(place);
        if (caveTitle != null && caveTitle.isNotEmpty) {
          base = '${_sanitizeFilename(caveTitle)}_$base';
        }
      }
      var name = '$base.png';
      for (var n = 2; usedNames.contains(name); n++) {
        name = '${base}_$n.png';
      }
      usedNames.add(name);
      files.add(
        GeneratedFile(name: name, bytes: imgBytes, mimeType: 'image/png'),
      );
    }

    // Always create ZIP when requested or when preference says so
    Uint8List? zipBytes;
    if (returnZip || prefs.exportImagesAsZip) {
      zipBytes = _buildZip(files);
    }

    return GenerationResult(files: files, zipBytes: zipBytes);
  }

  // ---- Helpers ----

  Uint8List _buildZip(List<GeneratedFile> files) {
    final archive = Archive();
    for (final f in files) {
      archive.addFile(ArchiveFile(f.name, f.bytes.length, f.bytes));
    }
    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) throw StateError('Failed to encode ZIP archive');
    return Uint8List.fromList(encoded);
  }

  static BarcodeQRCorrectionLevel _pdfEcLevel(String level) {
    switch (level.toUpperCase()) {
      case 'L':
        return BarcodeQRCorrectionLevel.low;
      case 'Q':
        return BarcodeQRCorrectionLevel.quartile;
      case 'H':
        return BarcodeQRCorrectionLevel.high;
      case 'M':
      default:
        return BarcodeQRCorrectionLevel.medium;
    }
  }

  String _sanitizeFilename(String inName) =>
      fileNameText(inName, fallback: 'place');
}
