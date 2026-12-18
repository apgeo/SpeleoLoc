import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/screens/settings/auto_tours_switch_tile.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/screens/settings/theme_mode_tile.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// General settings: app language and theme, and app-wide behaviour.
class SettingsGeneralPage extends StatefulWidget {
  const SettingsGeneralPage({super.key});

  @override
  State<SettingsGeneralPage> createState() => _SettingsGeneralPageState();
}

class _SettingsGeneralPageState extends State<SettingsGeneralPage>
    with
        AppBarMenuMixin<SettingsGeneralPage>,
        ProductTourMixin<SettingsGeneralPage> {
  @override
  String get tourId => 'settings_general';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_settings_general_list_title',
      bodyLocKey: 'tour_settings_general_list_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_settings_general_menu_title',
      bodyLocKey: 'tour_settings_general_menu_body',
    ),
  ];

  String? _appLanguage;
  bool _showHomeToolbar = showHomeToolbarDefault == 'true';
  bool _autoAddEntrancePlace = true;
  bool _allowMainObjectBulkDeletes = true;
  bool _qrScanAskOnAmbiguity = true;
  bool _deepLinkAskOnAmbiguity = true;
  bool _needsReload = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final String showToolbar;
    final String autoAddEntrance;
    final String allowBulkDeletes;
    final String qrScanAmbiguity;
    final String deepLinkAmbiguity;
    try {
      showToolbar = await SettingsHelper.loadStringConfig(
        showHomeToolbarKey,
        showHomeToolbarDefault,
      );
      autoAddEntrance = await SettingsHelper.loadStringConfig(
        autoAddEntrancePlaceKey,
        'true',
      );
      allowBulkDeletes = await SettingsHelper.loadStringConfig(
        allowMainObjectBulkDeletesKey,
        allowMainObjectBulkDeletesDefault,
      );
      qrScanAmbiguity = await SettingsHelper.loadStringConfig(
        qrScanAmbiguityPolicyKey,
        ambiguityPolicyDialog,
      );
      deepLinkAmbiguity = await SettingsHelper.loadStringConfig(
        deepLinkAmbiguityPolicyKey,
        ambiguityPolicyDialog,
      );
    } catch (e, st) {
      // The switches would otherwise show the defaults as if they were the
      // stored choices.
      log.warning('general settings not loaded', e, st);
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (mounted) {
      setState(() {
        _loadFailed = false;
        _appLanguage = LocServ.inst.locale;
        _showHomeToolbar = showToolbar == 'true';
        _autoAddEntrancePlace = autoAddEntrance == 'true';
        _allowMainObjectBulkDeletes = allowBulkDeletes == 'true';
        _qrScanAskOnAmbiguity = qrScanAmbiguity == ambiguityPolicyDialog;
        _deepLinkAskOnAmbiguity = deepLinkAmbiguity == ambiguityPolicyDialog;
      });
    }
  }

  Future<void> _saveConfig(String lang) async {
    await SettingsHelper.saveStringConfig(appLanguageKey, lang);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && _needsReload) {
          Navigator.of(context);
        }
      },
      child: Scaffold(
        key: appMenuScaffoldKey,
        endDrawer: buildAppMenuEndDrawer(),
        appBar: AppBar(
          title: Text(LocServ.inst.t('settings_general')),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context, _needsReload),
          ),
          actions: [
            KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
          ],
        ),
        body: _loadFailed
            ? LoadErrorView(
                onRetry: () {
                  setState(() => _loadFailed = false);
                  unawaited(_load());
                },
              )
            : ListView(
                key: tourKeys['list'],
                padding: const EdgeInsets.all(16),
                children: [
                  // App language
                  ListTile(
                    title: Text(LocServ.inst.t('app_language')),
                    trailing: DropdownButton<String>(
                      value: _appLanguage,
                      items: LocServ.inst
                          .supportedLocales()
                          .map(
                            (code) => DropdownMenuItem(
                              value: code,
                              child: Text(LocServ.inst.languageName(code)),
                            ),
                          )
                          .toList(),
                      onChanged: (v) async {
                        if (v == null) return;
                        await LocServ.inst.setLocale(v);
                        await _saveConfig(v);
                        if (mounted) {
                          setState(() {
                            _appLanguage = v;
                            _needsReload = true;
                          });
                        }
                      },
                    ),
                  ),
                  const ThemeModeTile(),
                  const Divider(),
                  SwitchListTile(
                    title: Text(LocServ.inst.t('show_home_toolbar')),
                    subtitle: Text(LocServ.inst.t('show_home_toolbar_desc')),
                    value: _showHomeToolbar,
                    onChanged: (value) async {
                      await SettingsHelper.saveStringConfig(
                        showHomeToolbarKey,
                        value ? 'true' : 'false',
                      );
                      homePageRefreshNotifier.value++;
                      if (mounted) {
                        setState(() {
                          _showHomeToolbar = value;
                          _needsReload = true;
                        });
                      }
                    },
                  ),
                  const Divider(),
                  SwitchListTile(
                    title: Text(LocServ.inst.t('auto_add_entrance_place')),
                    subtitle: Text(
                      LocServ.inst.t('auto_add_entrance_place_desc'),
                    ),
                    value: _autoAddEntrancePlace,
                    onChanged: (value) async {
                      await SettingsHelper.saveStringConfig(
                        autoAddEntrancePlaceKey,
                        value ? 'true' : 'false',
                      );
                      if (mounted)
                        setState(() => _autoAddEntrancePlace = value);
                    },
                  ),
                  const Divider(),
                  SwitchListTile(
                    title: Text(
                      LocServ.inst.t('allow_main_object_bulk_deletes'),
                    ),
                    subtitle: Text(
                      LocServ.inst.t('allow_main_object_bulk_deletes_desc'),
                    ),
                    value: _allowMainObjectBulkDeletes,
                    onChanged: (value) async {
                      await SettingsHelper.saveStringConfig(
                        allowMainObjectBulkDeletesKey,
                        value ? 'true' : 'false',
                      );
                      if (mounted)
                        setState(() => _allowMainObjectBulkDeletes = value);
                    },
                  ),
                  const Divider(),
                  SwitchListTile(
                    title: Text(LocServ.inst.t('qr_scan_ask_on_ambiguity')),
                    subtitle: Text(
                      LocServ.inst.t('qr_scan_ask_on_ambiguity_desc'),
                    ),
                    value: _qrScanAskOnAmbiguity,
                    onChanged: (value) async {
                      await SettingsHelper.saveStringConfig(
                        qrScanAmbiguityPolicyKey,
                        value
                            ? ambiguityPolicyDialog
                            : ambiguityPolicyPreferLastCave,
                      );
                      if (mounted)
                        setState(() => _qrScanAskOnAmbiguity = value);
                    },
                  ),
                  const Divider(),
                  SwitchListTile(
                    title: Text(LocServ.inst.t('deep_link_ask_on_ambiguity')),
                    subtitle: Text(
                      LocServ.inst.t('deep_link_ask_on_ambiguity_desc'),
                    ),
                    value: _deepLinkAskOnAmbiguity,
                    onChanged: (value) async {
                      await SettingsHelper.saveStringConfig(
                        deepLinkAmbiguityPolicyKey,
                        value
                            ? ambiguityPolicyDialog
                            : ambiguityPolicyPreferLastCave,
                      );
                      if (mounted)
                        setState(() => _deepLinkAskOnAmbiguity = value);
                    },
                  ),
                  const Divider(),
                  const AutoToursSwitchTile(),
                  // Reset tours
                  ListTile(
                    leading: const Icon(Icons.refresh),
                    title: Text(LocServ.inst.t('reset_tours')),
                    onTap: () async {
                      await resetAllTours(allTourIds);
                      if (mounted) {
                        SnackBarService.showSuccess(
                          LocServ.inst.t('tours_reset_done'),
                        );
                      }
                    },
                  ),
                ],
              ),
      ),
    );
  }
}
