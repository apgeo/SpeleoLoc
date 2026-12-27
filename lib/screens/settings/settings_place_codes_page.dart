import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/qcri_hasher.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_runner.dart';
import 'package:speleoloc/services/place_code/strategies/global_hierarchical_strategy.dart';
import 'package:speleoloc/services/place_code/strategies/per_area_sequential_strategy.dart';
import 'package:speleoloc/services/place_code/strategies/per_cave_sequential_strategy.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/qr_label_payload.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/place_code_batch_ui.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/silexgis_place_code_settings_warning.dart';

/// Settings sub-page for Place Code Identifier (PCI) and
/// QR Code Resource Identifier (QCRI) configuration.
class SettingsPlaceCodesPage extends ConsumerStatefulWidget {
  const SettingsPlaceCodesPage({super.key});

  @override
  ConsumerState<SettingsPlaceCodesPage> createState() =>
      _SettingsPlaceCodesPageState();
}

class _SettingsPlaceCodesPageState extends ConsumerState<SettingsPlaceCodesPage>
    with
        AppBarMenuMixin<SettingsPlaceCodesPage>,
        ProductTourMixin<SettingsPlaceCodesPage> {
  @override
  String get tourId => 'settings_place_codes';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [];

  bool _loading = true;
  bool _loadFailed = false;
  String _strategyId = GlobalHierarchicalStrategy.strategyId;
  Map<String, dynamic> _strategyConfigs = {};
  String _qcriMode = 'mirror';
  int _qcriLength = 8;
  bool _qcriEntranceHash = false;
  String _qcriSalt = '';

  /// The salt the stored hash config holds, to tell whether leaving the page
  /// would drop an edit.
  String _savedSalt = '';
  late final TextEditingController _saltController;

  static const _strategies = [
    GlobalHierarchicalStrategy.strategyId,
    PerCaveSequentialStrategy.strategyId,
    PerAreaSequentialStrategy.strategyId,
  ];

  @override
  void initState() {
    super.initState();
    _saltController = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    // Back (system button or gesture) is not a pointer event, so neither
    // submitting nor tapping outside the field has saved the salt by now.
    if (_qcriSalt != _savedSalt) {
      unawaited(
        _writeQcriHashConfig().catchError(
          (Object e, StackTrace st) => AppLogger.of(
            'SettingsPlaceCodes',
          ).warning('QCRI salt could not be saved on leaving', e, st),
        ),
      );
    }
    _saltController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final String strategy;
    final Map<String, dynamic> blob;
    final String mode;
    final Map<String, dynamic> hashCfg;
    try {
      strategy = await SettingsHelper.loadStringConfig(
        ConfigKey.placeCodeStrategy,
        GlobalHierarchicalStrategy.strategyId,
      );
      blob = await SettingsHelper.loadJsonConfig(
        ConfigKey.placeCodeStrategyConfig,
        () => <String, dynamic>{},
      );
      mode = await SettingsHelper.loadStringConfig(
        ConfigKey.qcriMode,
        'mirror',
      );
      hashCfg = await SettingsHelper.loadJsonConfig(
        ConfigKey.qcriHashConfig,
        () => <String, dynamic>{'length': 8},
      );
    } catch (e, st) {
      AppLogger.of(
        'SettingsPlaceCodes',
      ).warning('loading the place code settings failed', e, st);
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _loadFailed = false;
      _strategyId = _strategies.contains(strategy)
          ? strategy
          : _strategies.first;
      _strategyConfigs = Map<String, dynamic>.from(blob);
      _qcriMode = mode == 'hash' ? 'hash' : 'mirror';
      final n = (hashCfg['length'] is num)
          ? (hashCfg['length'] as num).toInt()
          : 8;
      // A length out of range (it can arrive by sync) is not clamped: the
      // generator ignores it and hashes with 8, so the slider shows 8 too.
      _qcriLength = n >= QcriHasher.minLength && n <= QcriHasher.maxLength
          ? n
          : 8;
      _qcriEntranceHash = (hashCfg['entrance_hash'] is bool)
          ? hashCfg['entrance_hash'] as bool
          : false;
      _qcriSalt = (hashCfg['salt'] is String)
          ? (hashCfg['salt'] as String)
          : '';
      _savedSalt = _qcriSalt;
      _saltController.text = _qcriSalt;
      _loading = false;
    });
  }

  /// Only what has been stored: a key left out takes the generator's own
  /// default, so filling one in here would freeze today's default into the
  /// synced config the first time any other rule is edited.
  Map<String, dynamic> _currentStrategyConfig() {
    final v = _strategyConfigs[_strategyId];
    if (v is Map) return Map<String, dynamic>.from(v);
    return <String, dynamic>{};
  }

  /// The value [key] has when the active strategy generates codes.
  Object? _effective(Map<String, dynamic> cfg, String key) {
    switch (_strategyId) {
      case PerCaveSequentialStrategy.strategyId:
        return PerCaveSequentialStrategy.effectiveValue(cfg, key);
      case PerAreaSequentialStrategy.strategyId:
        return PerAreaSequentialStrategy.effectiveValue(cfg, key);
      case GlobalHierarchicalStrategy.strategyId:
      default:
        return GlobalHierarchicalStrategy.effectiveValue(cfg, key);
    }
  }

  Future<void> _saveStrategyId(String id) async {
    await SettingsHelper.saveStringConfig(
      ConfigKey.placeCodeStrategy,
      id,
      isSynced: true,
    );
    if (!mounted) return;
    setState(() => _strategyId = id);
  }

  Future<void> _saveStrategyConfigField(String key, dynamic value) async {
    final cfg = _currentStrategyConfig();
    cfg[key] = value;
    final blob = Map<String, dynamic>.from(_strategyConfigs);
    blob[_strategyId] = cfg;
    await SettingsHelper.saveJsonConfig(
      ConfigKey.placeCodeStrategyConfig,
      blob,
      isSynced: true,
    );
    if (!mounted) return;
    setState(() => _strategyConfigs = blob);
  }

  Future<void> _saveQcriMode(String mode) async {
    await SettingsHelper.saveStringConfig(
      ConfigKey.qcriMode,
      mode,
      isSynced: true,
    );
    if (!mounted) return;
    setState(() => _qcriMode = mode);
  }

  Future<void> _writeQcriHashConfig({
    int? length,
    bool? entranceHash,
    String? salt,
  }) async {
    final stored = salt ?? _qcriSalt;
    final previous = _savedSalt;
    // Counted as saved while the write is in flight, so leaving the page
    // meanwhile does not store the same salt a second time.
    _savedSalt = stored;
    try {
      await SettingsHelper.saveJsonConfig(ConfigKey.qcriHashConfig, {
        'length': length ?? _qcriLength,
        'entrance_hash': entranceHash ?? _qcriEntranceHash,
        'salt': stored,
      }, isSynced: true);
    } catch (_) {
      if (_savedSalt == stored) _savedSalt = previous;
      rethrow;
    }
  }

  Future<void> _saveQcriLength(int length) async {
    await _writeQcriHashConfig(length: length);
    if (!mounted) return;
    setState(() => _qcriLength = length);
  }

  Future<void> _saveQcriEntranceHash(bool v) async {
    await _writeQcriHashConfig(entranceHash: v);
    if (!mounted) return;
    setState(() => _qcriEntranceHash = v);
  }

  Future<void> _saveQcriSalt(String salt) async {
    // Every tap outside the field lands here, edited or not.
    if (salt == _savedSalt) return;
    await _writeQcriHashConfig(salt: salt);
    if (!mounted) return;
    setState(() => _qcriSalt = salt);
  }

  void _showStrategyInfo() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('place_code_strategy_$_strategyId')),
        content: SingleChildScrollView(
          child: Text(
            LocServ.inst.t('place_code_strategy_${_strategyId}_long'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(LocServ.inst.t('ok')),
          ),
        ],
      ),
    );
  }

  Widget _strategyForm() {
    final cfg = _currentStrategyConfig();
    int intOf(String key) => (_effective(cfg, key) as num).toInt();
    String stringOf(String key) => _effective(cfg, key) as String;
    bool boolOf(String key) => _effective(cfg, key) as bool;
    switch (_strategyId) {
      case PerCaveSequentialStrategy.strategyId:
      case PerAreaSequentialStrategy.strategyId:
        // Both sequential strategies share these keys.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _intField(
              PerCaveSequentialStrategy.kStartAt,
              intOf(PerCaveSequentialStrategy.kStartAt),
            ),
            _intField(
              PerCaveSequentialStrategy.kStep,
              intOf(PerCaveSequentialStrategy.kStep),
            ),
            _intField(
              PerCaveSequentialStrategy.kZeroPadWidth,
              intOf(PerCaveSequentialStrategy.kZeroPadWidth),
            ),
            SwitchListTile(
              title: Text(LocServ.inst.t('main_entrance_first')),
              value: boolOf(PerCaveSequentialStrategy.kMainEntranceFirst),
              onChanged: (v) => _saveStrategyConfigField(
                PerCaveSequentialStrategy.kMainEntranceFirst,
                v,
              ),
            ),
          ],
        );
      case GlobalHierarchicalStrategy.strategyId:
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _stringField(
              GlobalHierarchicalStrategy.kCountryCode,
              stringOf(GlobalHierarchicalStrategy.kCountryCode),
            ),
            _stringField(
              GlobalHierarchicalStrategy.kOrganizationCode,
              stringOf(GlobalHierarchicalStrategy.kOrganizationCode),
            ),
            _intField(
              GlobalHierarchicalStrategy.kAreaIdentifierWidth,
              intOf(GlobalHierarchicalStrategy.kAreaIdentifierWidth),
              // The label predates the key and names what the width is for:
              // the placeholder standing in for a general area identifier.
              labelKey: 'general_area_identifier_width',
            ),
            _intField(
              GlobalHierarchicalStrategy.kCaveLocalIndexWidth,
              intOf(GlobalHierarchicalStrategy.kCaveLocalIndexWidth),
            ),
            _intField(
              GlobalHierarchicalStrategy.kCavePlaceLocalIndexWidth,
              intOf(GlobalHierarchicalStrategy.kCavePlaceLocalIndexWidth),
            ),
            _stringField(
              GlobalHierarchicalStrategy.kMainEntranceSuffix,
              stringOf(GlobalHierarchicalStrategy.kMainEntranceSuffix),
            ),
            _stringField(
              GlobalHierarchicalStrategy.kSegmentSeparator,
              stringOf(GlobalHierarchicalStrategy.kSegmentSeparator),
              // The one condition on a printed label that nothing else
              // enforces. The scanner splits a URL on its last `/` or `=`, so
              // either character inside a mirror-mode code silently truncates
              // it — and this field joins every segment of every code
              // allocated afterwards.
              validator: (value) =>
                  QrLabelPayload.isSeparatorScannable(value ?? '')
                  ? null
                  : LocServ.inst.t('segment_separator_unscannable'),
            ),
            SwitchListTile(
              title: Text(LocServ.inst.t('allow_non_digit')),
              value: boolOf(GlobalHierarchicalStrategy.kAllowNonDigit),
              onChanged: (v) => _saveStrategyConfigField(
                GlobalHierarchicalStrategy.kAllowNonDigit,
                v,
              ),
            ),
          ],
        );
    }
  }

  Widget _stringField(
    String key,
    String value, {
    String? Function(String?)? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextFormField(
        initialValue: value,
        autovalidateMode: validator == null
            ? AutovalidateMode.disabled
            : AutovalidateMode.always,
        validator: validator,
        decoration: InputDecoration(labelText: LocServ.inst.t(key)),
        onChanged: (v) {
          // A value the validator flags stays on screen as an error and is
          // not stored, so it never reaches the labels or other devices.
          if (validator != null && validator(v) != null) return;
          _saveStrategyConfigField(key, v);
        },
      ),
    );
  }

  Widget _intField(String key, int value, {String? labelKey}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextFormField(
        initialValue: value.toString(),
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: LocServ.inst.t(labelKey ?? key)),
        onChanged: (v) {
          final parsed = int.tryParse(v.trim());
          if (parsed != null) _saveStrategyConfigField(key, parsed);
        },
      ),
    );
  }

  String _qcriPreview() {
    const sample = '040150001001';
    if (_qcriMode == 'hash' || (_qcriMode == 'mirror' && _qcriEntranceHash)) {
      const hasher = QcriHasher();
      try {
        return hasher.hash(
          sample,
          length: _qcriLength,
          userSalt: _qcriSalt.isEmpty ? null : _qcriSalt,
        );
      } catch (_) {
        return sample;
      }
    }
    return sample;
  }

  void _retry() {
    setState(() {
      _loadFailed = false;
      _loading = true;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _loadFailed) {
      return Scaffold(
        appBar: AppBar(title: Text(LocServ.inst.t('settings_place_codes'))),
        body: _loadFailed
            ? LoadErrorView(onRetry: _retry)
            : const Center(child: CircularProgressIndicator()),
      );
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        key: appMenuScaffoldKey,
        endDrawer: buildAppMenuEndDrawer(),
        appBar: AppBar(
          title: Text(LocServ.inst.t('settings_place_codes')),
          actions: [buildAppBarMenuButton()],
          bottom: TabBar(
            tabs: [
              Tab(text: LocServ.inst.t('place_code_tab_strategy')),
              Tab(text: LocServ.inst.t('place_code_tab_qcri')),
            ],
          ),
        ),
        body: TabBarView(
          children: [_buildStrategyTab(context), _buildQcriTab(context)],
        ),
      ),
    );
  }

  Widget _buildStrategyTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SilexgisPlaceCodeSettingsWarning(),
        Text(
          LocServ.inst.t('place_code_strategy'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _strategyId,
          items: _strategies
              .map(
                (id) => DropdownMenuItem<String>(
                  value: id,
                  child: Text(LocServ.inst.t('place_code_strategy_$id')),
                ),
              )
              .toList(),
          onChanged: (v) {
            if (v != null) _saveStrategyId(v);
          },
        ),
        const SizedBox(height: 8),
        Text(
          LocServ.inst.t('place_code_strategy_${_strategyId}_short'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _showStrategyInfo,
            icon: const Icon(Icons.info_outline, size: 18),
            label: Text(LocServ.inst.t('place_code_strategy_more_info')),
          ),
        ),
        const Divider(height: 24),
        Text(
          LocServ.inst.t('place_code_strategy_rules'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        _strategyForm(),
        const Divider(height: 24),
        ElevatedButton.icon(
          onPressed: () => PlaceCodeBatchUi.run(
            context,
            runner: ref.read(placeCodeBatchRunnerProvider),
            scope: const GlobalScope(),
            confirmTitle: LocServ.inst.t('generate_codes_dataset'),
            confirmBody: LocServ.inst.t('generate_codes_confirm_dataset'),
          ),
          icon: const Icon(Icons.auto_awesome),
          label: Text(LocServ.inst.t('generate_codes_dataset')),
        ),
      ],
    );
  }

  Widget _buildQcriTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const SilexgisPlaceCodeSettingsWarning(),
        Text(
          LocServ.inst.t('qcri_mode'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _qcriMode,
          items: [
            DropdownMenuItem(
              value: 'mirror',
              child: Text(LocServ.inst.t('qcri_mode_mirror')),
            ),
            DropdownMenuItem(
              value: 'hash',
              child: Text(LocServ.inst.t('qcri_mode_hash')),
            ),
          ],
          onChanged: (v) {
            if (v != null) _saveQcriMode(v);
          },
        ),
        if (_qcriMode == 'hash') ...[
          const SizedBox(height: 8),
          Text('${LocServ.inst.t('qcri_hash_length')}: $_qcriLength'),
          Slider(
            min: QcriHasher.minLength.toDouble(),
            max: QcriHasher.maxLength.toDouble(),
            divisions: QcriHasher.maxLength - QcriHasher.minLength,
            value: _qcriLength.toDouble(),
            label: _qcriLength.toString(),
            onChanged: (v) => setState(() => _qcriLength = v.round()),
            onChangeEnd: (v) => _saveQcriLength(v.round()),
          ),
        ],
        if (_qcriMode == 'mirror') ...[
          SwitchListTile(
            title: Text(LocServ.inst.t('qcri_entrance_hash_in_mirror_mode')),
            subtitle: Text(
              LocServ.inst.t('qcri_entrance_hash_in_mirror_mode_help'),
            ),
            value: _qcriEntranceHash,
            onChanged: _saveQcriEntranceHash,
          ),
          if (_qcriEntranceHash) ...[
            const SizedBox(height: 8),
            Text('${LocServ.inst.t('qcri_hash_length')}: $_qcriLength'),
            Slider(
              min: QcriHasher.minLength.toDouble(),
              max: QcriHasher.maxLength.toDouble(),
              divisions: QcriHasher.maxLength - QcriHasher.minLength,
              value: _qcriLength.toDouble(),
              label: _qcriLength.toString(),
              onChanged: (v) => setState(() => _qcriLength = v.round()),
              onChangeEnd: (v) => _saveQcriLength(v.round()),
            ),
          ],
        ],
        if (_qcriMode == 'hash' ||
            (_qcriMode == 'mirror' && _qcriEntranceHash)) ...[
          const SizedBox(height: 16),
          TextField(
            controller: _saltController,
            decoration: InputDecoration(
              labelText: LocServ.inst.t('qcri_hash_salt'),
              helperText: LocServ.inst.t('qcri_hash_salt_help'),
              helperMaxLines: 3,
            ),
            onChanged: (v) => setState(() => _qcriSalt = v.trim()),
            onEditingComplete: () => _saveQcriSalt(_saltController.text.trim()),
            onTapOutside: (_) => _saveQcriSalt(_saltController.text.trim()),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          LocServ.inst
              .t('qcri_hash_example')
              .replaceAll('{pci}', '040150001001')
              .replaceAll('{qcri}', _qcriPreview()),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const Divider(height: 24),
        OutlinedButton.icon(
          onPressed: () => PlaceCodeBatchUi.run(
            context,
            runner: ref.read(placeCodeBatchRunnerProvider),
            scope: const GlobalScope(),
            confirmTitle: LocServ.inst.t('recompute_all_qcris'),
            confirmBody: LocServ.inst.t('recompute_all_qcris_confirm'),
          ),
          icon: const Icon(Icons.refresh),
          label: Text(LocServ.inst.t('recompute_all_qcris')),
        ),
      ],
    );
  }
}
