import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/settings/settings_group_header.dart';
import 'package:speleoloc/screens/settings/settings_model_viewer_page.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/screens/settings/debug_info_page.dart';
import 'package:speleoloc/screens/settings/settings_general_page.dart';
import 'package:speleoloc/screens/settings/settings_image_compression_page.dart';
import 'package:speleoloc/screens/settings/settings_qr_generation_page.dart';
import 'package:speleoloc/screens/settings/settings_place_codes_page.dart';
import 'package:speleoloc/screens/settings/settings_pdf_output_page.dart';
import 'package:speleoloc/screens/settings/settings_database_page.dart';
import 'package:speleoloc/screens/settings/settings_map_page.dart';
import 'package:speleoloc/screens/settings/terrain_areas_page.dart';
import 'package:speleoloc/screens/settings/users_page.dart';
import 'package:speleoloc/screens/settings/sync_dashboard_page.dart';
import 'package:speleoloc/screens/settings/ftp_sync_settings_page.dart';
import 'package:speleoloc/screens/settings/silexgis_sync_settings_page.dart';
import 'package:speleoloc/screens/settings/settings_beacons_page.dart';
import 'package:speleoloc/screens/settings/data_export_import_page.dart';
import 'package:speleoloc/state/app_notifiers.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/utils/build_config.dart';

/// Master settings page with sections that navigate to subpages.
class SettingsMainPage extends ConsumerStatefulWidget {
  const SettingsMainPage({super.key});

  @override
  ConsumerState<SettingsMainPage> createState() => _SettingsMainPageState();
}

class _SettingsMainPageState extends ConsumerState<SettingsMainPage>
    with AppBarMenuMixin<SettingsMainPage>, ProductTourMixin<SettingsMainPage> {
  @override
  String get tourId => 'settings_main';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_settings_main_list_title',
      bodyLocKey: 'tour_settings_main_list_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_settings_main_menu_title',
      bodyLocKey: 'tour_settings_main_menu_body',
    ),
  ];

  bool shouldReloadUI = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && shouldReloadUI) {
          // The parent will handle the reload
        }
      },
      child: Scaffold(
        key: appMenuScaffoldKey,
        endDrawer: buildAppMenuEndDrawer(),
        appBar: AppBar(
          title: Text(LocServ.inst.t('settings')),
          actions: [
            KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
          ],
        ),
        body: ListView(
          key: tourKeys['list'],
          children: [
            SettingsGroupHeader(title: LocServ.inst.t('settings_group_field')),
            if (BuildConfig.beaconsEnabled)
              _SettingsSection(
                icon: Icons.bluetooth_searching,
                title: LocServ.inst.t('settings_beacons'),
                subtitle: LocServ.inst.t('settings_beacons_desc'),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const SettingsBeaconsPage(),
                    ),
                  );
                },
              ),
            _SettingsSection(
              icon: Icons.history_edu,
              title: LocServ.inst.t('trip_log_settings_title'),
              subtitle: LocServ.inst.t('trip_log_settings_desc'),
              onTap: () => AppRoutes.pushTripLogSettings(context),
            ),
            SettingsGroupHeader(
              title: LocServ.inst.t('settings_group_data_exchange'),
            ),
            _SettingsSection(
              icon: Icons.sync,
              title: LocServ.inst.t('sync_dashboard_title'),
              subtitle: LocServ.inst.t('settings_sync_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SyncDashboardPage()),
                );
              },
            ),
            _SettingsSection(
              icon: Icons.cloud_sync,
              title: LocServ.inst.t('ftp_sync_title'),
              subtitle: LocServ.inst.t('ftp_sync_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const FtpSyncSettingsPage(),
                  ),
                );
              },
            ),
            if (BuildConfig.silexgisEnabled)
              _SettingsSection(
                icon: Icons.dns_outlined,
                title: LocServ.inst.t('silexgis_title'),
                subtitle: LocServ.inst.t('silexgis_desc'),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const SilexgisSyncSettingsPage(),
                    ),
                  );
                },
              ),
            _SettingsSection(
              icon: Icons.archive_outlined,
              title: LocServ.inst.t('data_export_import'),
              subtitle: LocServ.inst.t('data_export_import_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const DataExportImportPage(),
                  ),
                );
              },
            ),
            SettingsGroupHeader(title: LocServ.inst.t('settings_group_codes')),
            _SettingsSection(
              icon: Icons.tag,
              title: LocServ.inst.t('settings_place_codes'),
              subtitle: LocServ.inst.t('settings_place_codes_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SettingsPlaceCodesPage(),
                  ),
                );
              },
            ),
            _SettingsSection(
              icon: Icons.qr_code,
              title: LocServ.inst.t('settings_qr_generation'),
              subtitle: LocServ.inst.t('settings_qr_generation_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SettingsQrGenerationPage(),
                  ),
                );
              },
            ),
            _SettingsSection(
              icon: Icons.picture_as_pdf,
              title: LocServ.inst.t('settings_pdf_output'),
              subtitle: LocServ.inst.t('settings_pdf_output_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SettingsPdfOutputPage(),
                  ),
                );
              },
            ),
            _SettingsSection(
              icon: Icons.photo_size_select_large,
              title: LocServ.inst.t('image_compression'),
              subtitle: LocServ.inst.t('image_compression_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SettingsImageCompressionPage(),
                  ),
                );
              },
            ),
            SettingsGroupHeader(title: LocServ.inst.t('settings_group_device')),
            _SettingsSection(
              icon: Icons.tune,
              title: LocServ.inst.t('settings_general'),
              subtitle: LocServ.inst.t('settings_general_desc'),
              onTap: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SettingsGeneralPage(),
                  ),
                );
                if (result == true) {
                  shouldReloadUI = true;
                  setState(() {});
                }
              },
            ),
            _SettingsSection(
              icon: Icons.travel_explore,
              title: LocServ.inst.t('settings_map'),
              subtitle: LocServ.inst.t('settings_map_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsMapPage()),
                );
              },
            ),
            if (BuildConfig.model3dEnabled)
              _SettingsSection(
                icon: Icons.view_in_ar,
                title: LocServ.inst.t('settings_model_viewer'),
                subtitle: LocServ.inst.t('settings_model_viewer_desc'),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const SettingsModelViewerPage(),
                    ),
                  );
                },
              ),
            // Ground is of no use on a device that cannot open the view.
            if (ref.watch(terrainViewOfferedProvider).valueOrNull ?? false)
              _SettingsSection(
                icon: Icons.terrain,
                title: LocServ.inst.t('settings_terrain_areas'),
                subtitle: LocServ.inst.t('settings_terrain_areas_desc'),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const TerrainAreasPage()),
                  );
                },
              ),
            _SettingsSection(
              icon: Icons.people_outline,
              title: LocServ.inst.t('settings_users'),
              subtitle: LocServ.inst.t('settings_users_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const UsersPage()),
                );
              },
            ),
            ValueListenableBuilder<bool>(
              valueListenable: debugModeNotifier,
              builder: (context, isDebug, _) {
                if (!isDebug) return const SizedBox.shrink();
                return _SettingsSection(
                  icon: Icons.bug_report_outlined,
                  title: LocServ.inst.t('settings_debug_info'),
                  subtitle: LocServ.inst.t('settings_debug_info_desc'),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const DebugInfoPage()),
                    );
                  },
                );
              },
            ),
            SettingsGroupHeader(
              title: LocServ.inst.t('settings_group_danger'),
              danger: true,
            ),
            _SettingsSection(
              icon: Icons.storage,
              title: LocServ.inst.t('settings_database'),
              subtitle: LocServ.inst.t('settings_database_desc'),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const SettingsDatabasePage(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SettingsSection({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, size: 28),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    );
  }
}
