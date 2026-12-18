import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/home_page.dart';
import 'package:speleoloc/services/beacon/beacon_alert_notifier.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/screens/cave_places_list_page.dart';
import 'package:speleoloc/screens/cave_place_page.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/screens/cave_trip_list_page.dart';
import 'package:speleoloc/screens/cave_trip/trip_media_points_page.dart';
import 'package:speleoloc/screens/cave_trip_log_page.dart';
import 'package:speleoloc/screens/trip_report_templates_page.dart';
import 'package:speleoloc/screens/map_viewer_page.dart';
import 'package:speleoloc/screens/general_data/raster_maps_page.dart';
import 'package:speleoloc/screens/settings/settings_main_page.dart';
import 'package:speleoloc/screens/settings/settings_trip_log_page.dart';
import 'package:speleoloc/state/theme_mode_notifier.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/app_theme.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/deep_link_handler.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/material_locales.dart';
import 'package:speleoloc/utils/navigator_key.dart';
import 'package:speleoloc/widgets/field_status/field_status_frame.dart';
import 'package:speleoloc/widgets/field_status/field_status_navigator.dart';
import 'package:speleoloc/widgets/field_tour_gate.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/system_bars_inset_guard.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;
import 'package:speleoloc/utils/build_config.dart';

class SpeleoLocApp extends ConsumerStatefulWidget {
  const SpeleoLocApp({super.key});

  @override
  ConsumerState<SpeleoLocApp> createState() => _SpeleoLocAppState();
}

class _SpeleoLocAppState extends ConsumerState<SpeleoLocApp>
    with WidgetsBindingObserver {
  final _fieldStatus = FieldStatusNavigator(navigatorKey);
  final _lightTheme = buildAppTheme(Brightness.light);
  final _darkTheme = buildAppTheme(Brightness.dark);

  // Read once, in initState: dispose and the lifecycle callbacks must reach
  // the same app-lifetime instances start-up wired, and a ref is no longer
  // usable in dispose.
  late final BeaconDetectionService _detection;
  late final BeaconAlertNotifier _alerts;
  late final DeepLinkHandler _deepLinks;

  @override
  void initState() {
    super.initState();
    _detection = ref.read(beaconDetectionServiceProvider);
    _alerts = ref.read(beaconAlertNotifierProvider);
    _deepLinks = ref.read(deepLinkHandlerProvider);
    WidgetsBinding.instance.addObserver(this);
    _deepLinks.init(navigatorKey);
    // Fire-and-forget: stays off unless enabled in settings AND
    // permissions are already granted; all failures are logged only.
    // A hidden feature must not scan either: a restored archive or an
    // earlier install can carry detection switched on.
    if (BuildConfig.beaconsEnabled) _detection.start();
    // After the first frame (navigator must exist): if a detection
    // notification or an sp:// link cold-started the app, finish its
    // navigation.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_deepLinks.handleInitialLink());
      unawaited(_alerts.handleLaunchFromNotification());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _detection.stop();
    _deepLinks.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Foreground-only scanning (background detection is a later phase).
    _detection.onLifecycle(state);
  }

  @override
  Widget build(BuildContext context) {
    // The app language, not the device's, drives the framework widgets
    // (back-button label, pickers, Quill toolbar), and a change in settings
    // reaches them without a restart. Every shipped bundle is listed so a
    // language chosen later still resolves.
    final themeMode = watchThemeMode(ref);
    return ListenableBuilder(
      listenable: LocServ.inst,
      builder: (context, _) => _buildApp(themeMode),
    );
  }

  Widget _buildApp(ThemeMode themeMode) {
    return MaterialApp(
      locale: materialLocaleFor(LocServ.inst.locale),
      localizationsDelegates: const [
        FlutterQuillLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: materialSupportedLocales(
        LocServ.inst.supportedLocales(),
      ),
      title: appName,
      navigatorKey: navigatorKey,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      themeMode: themeMode,
      initialRoute: homeRoute,
      navigatorObservers: [_fieldStatus],
      // `onGenerateRoute` instead of `routes:` so each
      // route is built as a `MaterialPageRoute<T>` whose `T` matches what
      // the page actually pops. The `routes:` map always produces
      // `MaterialPageRoute<dynamic>`, which makes `Navigator.pushNamed<T>`
      // throw `MaterialPageRoute<dynamic> is not a subtype of Route<T?>?`
      // for any non-dynamic `T` (see `AppRoutes.pushCave`/`pushCavePlace`
      // call sites that await a `bool` result).
      onGenerateRoute: (settings) {
        switch (settings.name) {
          case homeRoute:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => const HomePage(title: appName),
            );
          case caveRoute:
            final args = settings.arguments as Uuid?;
            return MaterialPageRoute<bool>(
              settings: settings,
              builder: (_) => CavePlacesListPage(caveUuid: args ?? Uuid.zero),
            );
          case cavePlaceRoute:
            final args = settings.arguments as CavePlaceRouteArgs?;
            return MaterialPageRoute<bool>(
              settings: settings,
              builder: (_) => CavePlacePage(
                caveUuid: args?.caveUuid ?? Uuid.zero,
                cavePlaceUuid: args?.cavePlaceUuid,
              ),
            );
          case cavePlaceViewRoute:
            final args = settings.arguments as CavePlaceViewRouteArgs?;
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => MapViewerPage(
                cavePlaceUuid: args?.cavePlaceUuid ?? Uuid.zero,
                caveUuid: args?.caveUuid,
                initialRasterMapUuid: args?.initialRasterMapUuid,
              ),
            );
          case rasterMapsRoute:
            final args = settings.arguments as Uuid?;
            return MaterialPageRoute<bool>(
              settings: settings,
              builder: (_) => RasterMapsPage(caveUuid: args ?? Uuid.zero),
            );
          case settingsRoute:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => const SettingsMainPage(),
            );
          case tripLogSettingsRoute:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => const SettingsTripLogPage(),
            );
          case caveTripRoute:
            final args = settings.arguments as Uuid?;
            return MaterialPageRoute<bool>(
              settings: settings,
              builder: (_) => CaveTripPage(tripUuid: args ?? Uuid.zero),
            );
          case caveTripListRoute:
            final args = settings.arguments as Uuid?;
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => CaveTripListPage(caveUuid: args ?? Uuid.zero),
            );
          case caveTripLogRoute:
            final args = settings.arguments as Uuid?;
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => CaveTripLogPage(tripUuid: args ?? Uuid.zero),
            );
          case caveTripMediaPointsRoute:
            final args = settings.arguments as Uuid?;
            return MaterialPageRoute<bool>(
              settings: settings,
              builder: (_) => TripMediaPointsPage(tripUuid: args ?? Uuid.zero),
            );
          case tripReportTemplatesRoute:
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => const TripReportTemplatesPage(),
            );
        }
        return null;
      },
      builder: (context, child) => Stack(
        children: [
          SizedBox.expand(
            child: SystemBarsInsetGuard(
              child: FieldStatusFrame(
                onOpenTrip: _fieldStatus.openTrip,
                onOpenDetection: _fieldStatus.openDetectionSettings,
                onLogPoints: _fieldStatus.openLogPoints,
                child: FieldTourGate(child: child!),
              ),
            ),
          ),
          const AppToastHost(),
        ],
      ),
    );
  }
}
