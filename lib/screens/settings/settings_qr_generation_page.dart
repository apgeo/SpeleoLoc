import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:speleoloc/services/qr_scan_service.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/decimal_text.dart';

/// QR code generation settings subpage: sizes, colors, error correction, label template, etc.
class SettingsQrGenerationPage extends StatefulWidget {
  const SettingsQrGenerationPage({super.key});

  @override
  State<SettingsQrGenerationPage> createState() =>
      _SettingsQrGenerationPageState();
}

class _SettingsQrGenerationPageState extends State<SettingsQrGenerationPage>
    with
        AppBarMenuMixin<SettingsQrGenerationPage>,
        ProductTourMixin<SettingsQrGenerationPage> {
  @override
  String get tourId => 'settings_qr_gen';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_settings_qr_gen_list_title',
      bodyLocKey: 'tour_settings_qr_gen_list_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_settings_qr_gen_menu_title',
      bodyLocKey: 'tour_settings_qr_gen_menu_body',
    ),
  ];

  Map<String, dynamic>? _cfg;
  bool _loadFailed = false;
  Map<String, dynamic>? _pdfCfg;
  String _qrOutputKind = 'pdf';
  late TextEditingController _templateController;
  final FocusNode _templateFocusNode = FocusNode();

  // Scan config
  bool _scanStripUrl = true;
  late TextEditingController _scanDelimitersController;

  @override
  void initState() {
    super.initState();
    _templateController = TextEditingController();
    _scanDelimitersController = TextEditingController();
    unawaited(_load());
  }

  @override
  void dispose() {
    _templateController.dispose();
    _templateFocusNode.dispose();
    _scanDelimitersController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final Map<String, dynamic> cfg;
    final Map<String, dynamic> pdfCfg;
    final String outputKind;
    final QrScanConfig scanConfig;
    try {
      cfg = await SettingsHelper.loadJsonConfig(
        qrGenerationConfigKey,
        _defaultQrConfig,
      );
      pdfCfg = await SettingsHelper.loadJsonConfig(
        pdfOutputConfigKey,
        _defaultPdfConfig,
      );
      outputKind = await SettingsHelper.loadStringConfig(
        'qr_output_kind',
        'pdf',
      );
      scanConfig = await QrScanConfig.load();
    } catch (e, st) {
      // The controls save whole configurations, so none are offered until
      // the stored one has been read: defaults would be written over it.
      log.warning('QR generation settings not loaded', e, st);
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (mounted) {
      setState(() {
        _loadFailed = false;
        _cfg = cfg;
        _pdfCfg = pdfCfg;
        _qrOutputKind = outputKind;
        _templateController.text =
            pdfCfg['labelTemplate'] ?? defaultLabelTemplate;
        _scanStripUrl = scanConfig.stripUrlToLastDelimiter;
        _scanDelimitersController.text = scanConfig.urlStripDelimiters.join(
          ', ',
        );
      });
    }
  }

  /// Error text for a number field, or null when [text] is a number in
  /// [min]..[max]. Only valid values are saved, so a half-typed or absurd
  /// size never reaches the generator.
  String? _rangeError(String? text, num min, num max, {bool whole = true}) {
    final value = whole
        ? int.tryParse(text ?? '')
        : parseDecimalText(text ?? '');
    if (value != null && value >= min && value <= max) return null;
    return LocServ.inst.t('value_between', {'min': '$min', 'max': '$max'});
  }

  Future<void> _saveConfig(Map<String, dynamic> cfg) async {
    await SettingsHelper.saveJsonConfig(qrGenerationConfigKey, cfg);
  }

  Future<void> _saveScanConfig({
    bool? stripUrl,
    List<String>? delimiters,
  }) async {
    final newStrip = stripUrl ?? _scanStripUrl;
    final newDelimiters =
        delimiters ?? _parseDelimiters(_scanDelimitersController.text);
    final config = QrScanConfig(
      stripUrlToLastDelimiter: newStrip,
      urlStripDelimiters: newDelimiters,
    );
    await SettingsHelper.saveJsonConfig(qrScanConfigKey, config.toJson());
    if (!mounted) return;
    setState(() {
      _scanStripUrl = newStrip;
    });
  }

  List<String> _parseDelimiters(String text) {
    // Accept comma-separated or space-separated single characters.
    final parts = text.split(RegExp(r'[,\s]+'));
    final result = parts
        .map((s) => s.trim())
        .where((s) => s.length == 1)
        .toList();
    return result.isEmpty ? const ['/', '='] : result;
  }

  Future<void> _savePdfConfig(Map<String, dynamic> cfg) async {
    await SettingsHelper.saveJsonConfig(pdfOutputConfigKey, cfg);
  }

  Future<void> _saveOutputKind(String v) async {
    await SettingsHelper.saveStringConfig('qr_output_kind', v);
  }

  static Map<String, dynamic> _defaultPdfConfig() {
    return {
      'gridColumns': 4,
      'gridRows': 5,
      'labelTemplate': defaultLabelTemplate,
    };
  }

  void _insertVariable(String variable) {
    final text = _templateController.text;
    final sel = _templateController.selection;
    final cursor = sel.isValid ? sel.baseOffset : text.length;
    final before = text.substring(0, cursor);
    final after = text.substring(cursor);
    final newText = '$before$variable$after';
    _templateController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: cursor + variable.length),
    );
    _templateFocusNode.requestFocus();
    final cfg = _pdfCfg;
    if (cfg != null) {
      cfg['labelTemplate'] = newText;
      _savePdfConfig(cfg);
    }
  }

  // -----------------------------------------------------------------------
  //  Color picker helpers
  // -----------------------------------------------------------------------

  /// Shows the flex_color_picker dialog and returns the chosen [Color],
  /// or `null` if the user cancelled.
  Future<Color?> _showColorPickerDialog(Color initial) async {
    Color picked = initial;
    final ok =
        await ColorPicker(
          color: initial,
          onColorChanged: (c) => picked = c,
          heading: Text(
            LocServ.inst.t('pick_color'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          subheading: Text(
            LocServ.inst.t('pick_color'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          pickersEnabled: const <ColorPickerType, bool>{
            ColorPickerType.both: false,
            ColorPickerType.primary: true,
            ColorPickerType.accent: true,
            ColorPickerType.bw: true,
            ColorPickerType.custom: false,
            ColorPickerType.wheel: true,
          },
          enableShadesSelection: true,
          enableTonalPalette: false,
          showColorCode: true,
          colorCodeHasColor: true,
          width: 38,
          height: 38,
          borderRadius: 4,
          spacing: 4,
          runSpacing: 4,
          wheelDiameter: 200,
          copyPasteBehavior: const ColorPickerCopyPasteBehavior(
            copyButton: true,
            pasteButton: true,
            longPressMenu: true,
          ),
        ).showPickerDialog(
          context,
          constraints: const BoxConstraints(
            minHeight: 480,
            minWidth: 320,
            maxWidth: 360,
          ),
        );
    return ok ? picked : null;
  }

  /// Builds a color field row: a [TextFormField] for hex input plus a small
  /// colored swatch button that opens [_showColorPickerDialog].
  Widget _colorField({
    required String labelKey,
    required int colorValue,
    required void Function(int newValue) onChanged,
  }) {
    final color = Color(colorValue);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextFormField(
            key: ValueKey(colorValue),
            initialValue: colorValue
                .toRadixString(16)
                .toUpperCase()
                .replaceAll('0X', '0x'),
            decoration: InputDecoration(labelText: LocServ.inst.t(labelKey)),
            onChanged: (v) {
              try {
                onChanged(int.parse(v.startsWith('0x') ? v : '0x$v'));
              } on FormatException catch (_) {}
            },
          ),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: LocServ.inst.t('pick_color'),
          child: InkWell(
            onTap: () async {
              final picked = await _showColorPickerDialog(color);
              if (picked != null && mounted) {
                onChanged(picked.toARGB32());
                setState(() {});
              }
            },
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color,
                border: Border.all(color: Colors.grey),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _variableChip(String variable, String description) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.blue.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: Colors.blue.withValues(alpha: 0.3)),
            ),
            child: GestureDetector(
              onTap: variable.startsWith('@') || variable == '\\n'
                  ? () => _insertVariable(variable)
                  : null,
              child: Text(
                variable,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              description,
              style: TextStyle(
                fontSize: 12,
                color: AppColors.of(context).secondaryText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Map<String, dynamic> _defaultQrConfig() {
    return {
      'imagePaddingPx': 24,
      'labelFontSize': 18.0,
      'labelFontFamily': 'Helvetica',
      'qrBgColor': 0xFFFFFFFF,
      'qrFgColor': 0xFF000000,
      'exportImagesAsZip': true,
      'dpi': 300,
      'includeTitle': true,
      'imageFormat': 'png',
      'qrSizePx': 400,
      'qrErrorCorrectionLevel': 'M',
      'pdfQrPaddingH': 2.0,
      'pdfQrPaddingV': 2.0,
      'includeDeepLinkPrefix': true,
      // Empty by default: a label printed with an installation's landing
      // address opens on a stranger's phone, which is a decision for whoever
      // runs the club rather than a default.
      'labelUrlPrefix': null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _cfg;
    if (cfg == null) {
      return Scaffold(
        appBar: AppBar(title: Text(LocServ.inst.t('settings_qr_generation'))),
        body: _loadFailed
            ? LoadErrorView(
                onRetry: () {
                  setState(() => _loadFailed = false);
                  unawaited(_load());
                },
              )
            : const Center(child: CircularProgressIndicator()),
      );
    }

    // Set, it wins over the deep-link toggle: a square carries one prefix.
    final labelUrlPrefix = (cfg['labelUrlPrefix'] as String?)?.trim();

    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('settings_qr_generation')),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: ListView(
        key: tourKeys['list'],
        padding: const EdgeInsets.all(16),
        children: [
          // QR output kind
          Row(
            children: [
              Text(LocServ.inst.t('qr_output')),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: _qrOutputKind,
                items: [
                  DropdownMenuItem(
                    value: 'pdf',
                    child: Text(LocServ.inst.t('pdf')),
                  ),
                  DropdownMenuItem(
                    value: 'images',
                    child: Text(LocServ.inst.t('images')),
                  ),
                ],
                onChanged: (v) async {
                  if (v == null) return;
                  await _saveOutputKind(v);
                  if (mounted) setState(() => _qrOutputKind = v);
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            LocServ.inst.t('qr_settings_title'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: cfg['qrSizePx'].toString(),
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('qr_size_px'),
                  ),
                  keyboardType: TextInputType.number,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (v) => _rangeError(v, 32, 4000),
                  onChanged: (v) async {
                    if (_rangeError(v, 32, 4000) != null) return;
                    cfg['qrSizePx'] = int.parse(v);
                    await _saveConfig(cfg);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  initialValue: cfg['imagePaddingPx'].toString(),
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('qr_image_padding_px'),
                  ),
                  keyboardType: TextInputType.number,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (v) => _rangeError(v, 0, 500),
                  onChanged: (v) async {
                    if (_rangeError(v, 0, 500) != null) return;
                    cfg['imagePaddingPx'] = int.parse(v);
                    await _saveConfig(cfg);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: cfg['labelFontSize'].toString(),
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('label_font_size'),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (v) => _rangeError(v, 4, 120, whole: false),
                  onChanged: (v) async {
                    if (_rangeError(v, 4, 120, whole: false) != null) return;
                    cfg['labelFontSize'] = parseDecimalText(v);
                    await _saveConfig(cfg);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  initialValue: cfg['labelFontFamily'].toString(),
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('label_font_family'),
                  ),
                  onChanged: (v) async {
                    cfg['labelFontFamily'] = v;
                    await _saveConfig(cfg);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _colorField(
                  labelKey: 'qr_bg_color',
                  colorValue: cfg['qrBgColor'] as int,
                  onChanged: (v) async {
                    cfg['qrBgColor'] = v;
                    await _saveConfig(cfg);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _colorField(
                  labelKey: 'qr_fg_color',
                  colorValue: cfg['qrFgColor'] as int,
                  onChanged: (v) async {
                    cfg['qrFgColor'] = v;
                    await _saveConfig(cfg);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: cfg['dpi'].toString(),
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('dpi_quality'),
                  ),
                  keyboardType: TextInputType.number,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: (v) => _rangeError(v, 72, 1200),
                  onChanged: (v) async {
                    if (_rangeError(v, 72, 1200) != null) return;
                    cfg['dpi'] = int.parse(v);
                    await _saveConfig(cfg);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: (cfg['qrErrorCorrectionLevel'] ?? 'M')
                      .toString(),
                  items: const [
                    DropdownMenuItem(value: 'L', child: Text('L')),
                    DropdownMenuItem(value: 'M', child: Text('M')),
                    DropdownMenuItem(value: 'Q', child: Text('Q')),
                    DropdownMenuItem(value: 'H', child: Text('H')),
                  ],
                  onChanged: (v) async {
                    cfg['qrErrorCorrectionLevel'] =
                        v ?? cfg['qrErrorCorrectionLevel'];
                    await _saveConfig(cfg);
                    if (mounted) setState(() {});
                  },
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('error_correction'),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            title: Text(LocServ.inst.t('export_images_zip')),
            value: cfg['exportImagesAsZip'] ?? true,
            onChanged: (v) async {
              cfg['exportImagesAsZip'] = v;
              await _saveConfig(cfg);
              if (mounted) setState(() {});
            },
          ),
          SwitchListTile(
            title: Text(LocServ.inst.t('include_deep_link_prefix')),
            subtitle: Text(LocServ.inst.t('include_deep_link_prefix_help')),
            value: cfg['includeDeepLinkPrefix'] ?? true,
            onChanged: (labelUrlPrefix?.isNotEmpty ?? false)
                ? null
                : (v) async {
                    cfg['includeDeepLinkPrefix'] = v;
                    await _saveConfig(cfg);
                    if (mounted) setState(() {});
                  },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextFormField(
              initialValue: labelUrlPrefix ?? '',
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: LocServ.inst.t('label_url_prefix'),
                helperText: LocServ.inst.t('label_url_prefix_help'),
                helperMaxLines: 4,
              ),
              onChanged: (v) async {
                final trimmed = v.trim();
                cfg['labelUrlPrefix'] = trimmed.isEmpty ? null : trimmed;
                await _saveConfig(cfg);
                if (mounted) setState(() {});
              },
            ),
          ),
          const SizedBox(height: 8),
          Text(
            LocServ.inst.t('pdf_qr_padding'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: (cfg['pdfQrPaddingH'] ?? 2.0).toString(),
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('pdf_qr_padding_h'),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (v) async {
                    cfg['pdfQrPaddingH'] =
                        parseDecimalText(v) ?? cfg['pdfQrPaddingH'];
                    await _saveConfig(cfg);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  initialValue: (cfg['pdfQrPaddingV'] ?? 2.0).toString(),
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('pdf_qr_padding_v'),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (v) async {
                    cfg['pdfQrPaddingV'] =
                        parseDecimalText(v) ?? cfg['pdfQrPaddingV'];
                    await _saveConfig(cfg);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          // QR Label template section (stored in PDF output config)
          Text(
            LocServ.inst.t('qr_label_template'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (_pdfCfg != null)
            TextFormField(
              controller: _templateController,
              focusNode: _templateFocusNode,
              decoration: InputDecoration(
                labelText: LocServ.inst.t('qr_label_template'),
                border: const OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
              maxLines: 4,
              minLines: 2,
              onChanged: (v) async {
                _pdfCfg!['labelTemplate'] = v;
                await _savePdfConfig(_pdfCfg!);
              },
            ),
          const SizedBox(height: 12),
          // Available variables
          Text(
            LocServ.inst.t('available_variables'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          _variableChip('@place_title', LocServ.inst.t('var_place_title')),
          _variableChip('@description', LocServ.inst.t('var_description')),
          _variableChip('@cave_title', LocServ.inst.t('var_cave_title')),
          _variableChip('@area_title', LocServ.inst.t('var_area_title')),
          _variableChip(
            '@place_code_identifier',
            LocServ.inst.t('var_place_code_identifier'),
          ),
          _variableChip(
            '@qr_res_identifier',
            LocServ.inst.t('var_qr_res_identifier'),
          ),
          _variableChip('@depth', LocServ.inst.t('var_depth')),
          const Divider(height: 16),
          _variableChip('\\n', LocServ.inst.t('var_newline')),
          const Divider(height: 16),
          Text(
            LocServ.inst.t('template_formatting_help'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          _variableChip('#fz<number>', LocServ.inst.t('var_font_size_help')),
          _variableChip('#fc<color>', LocServ.inst.t('var_font_color_help')),
          const SizedBox(height: 8),
          Text(
            LocServ.inst.t('template_example'),
            style: TextStyle(
              fontSize: 12,
              color: AppColors.of(context).mutedText,
              fontStyle: FontStyle.italic,
            ),
          ),
          const Divider(height: 32),
          Text(
            LocServ.inst.t('qr_scan_settings_title'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            title: Text(LocServ.inst.t('qr_scan_strip_url')),
            subtitle: Text(LocServ.inst.t('qr_scan_strip_url_help')),
            value: _scanStripUrl,
            onChanged: (v) => _saveScanConfig(stripUrl: v),
          ),
          if (_scanStripUrl) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _scanDelimitersController,
              decoration: InputDecoration(
                labelText: LocServ.inst.t('qr_scan_strip_delimiters'),
                helperText: LocServ.inst.t('qr_scan_strip_delimiters_help'),
                helperMaxLines: 2,
              ),
              onEditingComplete: () => _saveScanConfig(
                delimiters: _parseDelimiters(_scanDelimitersController.text),
              ),
              onTapOutside: (_) => _saveScanConfig(
                delimiters: _parseDelimiters(_scanDelimitersController.text),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
