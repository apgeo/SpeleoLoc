import 'package:intl/intl.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/build_config.dart';

// Re-export moved ValueNotifiers so existing import of `constants.dart`
// keeps resolving `debugModeNotifier` / `homePageRefreshNotifier`.
export 'package:speleoloc/state/app_notifiers.dart';

final dateFormat = DateFormat('yyyy/MM/dd');

// App-wide constants
const String appName = 'Speleo Loc';

// Colors
const Color primaryColor = Colors.blue;
const Color secondaryColor = Colors.green;

// Sizes
const double defaultPadding = 16.0;
const double iconSize = 24.0;

// Strings
const String deleteConfirm = 'Are you sure you want to delete this item?';
const String addSuccess = 'Item added successfully';
const String deleteSuccess = 'Item deleted successfully';

// Routes
const String homeRoute = '/';
const String caveRoute = '/cave';
const String cavePlaceRoute = '/cave_place';
const String cavePlaceViewRoute = '/cave_place_view';
const String rasterMapsRoute = '/raster_maps';
const String settingsRoute = '/settings';
const String tripLogSettingsRoute = '/settings/trip_log';
const double zoomTextThreshold = 2.0;

// Feature flags
const bool showCaveDeleteButtons = false;

/// When true, the data export page shows an option to include FTP account
/// passwords in the archive, and importing an archive restores them. When
/// false an imported archive's passwords file is ignored. Defaults to `false`
/// in production builds; can be enabled at build time via
/// `--dart-define=EXPORT_FTP_PASSWORDS_ENABLED=true` (e.g. for QA archive
/// round-trip testing). Never enable in shipping builds.
const bool exportFtpPasswordsEnabled = bool.fromEnvironment(
  'EXPORT_FTP_PASSWORDS_ENABLED',
);

/// When true, documentation file records whose source asset cannot be found
/// are omitted from the database when loading the test data snapshot.
const bool skipMissingTestDocuments = true;

/// When true, holding the QR scan button for 2.5 s on the home screen opens
/// a manual QR-code input dialog (for testing without a physical scanner).
/// Dev tooling — compiled out of store builds.
const bool enableQrManualInput = BuildConfig.devToolsEnabled;

/// When `true`, the first-start "Load test data?" prompt uses the legacy
/// [TestDatabaseLoader] path (loads pre-built sqlite + loose resource files
/// from build-embedded assets — the test data that has to be shipped inside
/// the application binary).
///
/// URL (or build-embedded asset path) of the test-data archive used by the
/// new first-start import flow. Overridden via
/// `--dart-define-from-file=build_settings.json` (key `test_archive_url`).
///
/// If the value parses as an `http`/`https` URL it is downloaded; otherwise
/// it is treated as a relative asset path (e.g.
/// `test_data/test_archive/test_archive.zip`) and loaded via `rootBundle`.
/// An empty string disables the new flow.
const String testArchiveUrl = String.fromEnvironment(
  'test_archive_url',
  defaultValue: '',
);

// Configuration keys
const String qrGenerationConfigKey = 'qr_code_generation';
const String pdfOutputConfigKey = 'pdf_output_config';
const String qrScanConfigKey = 'qr_scan_config';
const String lastOpenCaveKey = 'last_open_cave';

// Default QR label template
const String defaultLabelTemplate = '@place_title, @depth';

// Deep link scheme
const String deepLinkPrefix = 'sp://';

// Data export/import
const String lastExportTimestampKey = 'last_export_timestamp';

// Saved app language for localization
const String appLanguageKey = 'app_language';

// Home page UI
const String showHomeToolbarKey = 'show_home_toolbar';

/// What the toolbar setting reads as before anyone has changed it; the home
/// screen and the settings switch must agree on it.
const String showHomeToolbarDefault = 'true';

// GeofeatureDocumentsPage toolbar
const String showDocumentToolbarKey = 'show_docs_toolbar';

// Image compression settings
const String imageCompressionConfigKey = 'image_compression';

// Compact nav bar state
const String compactNavBarKey = 'compact_nav_bar';

// QR code viewer: auto-refresh after returning from settings
const bool autoRefreshQrAfterSettings = true;

// Cave trip routes
const String caveTripRoute = '/cave_trip';
const String caveTripListRoute = '/cave_trip_list';
const String caveTripLogRoute = '/cave_trip_log';
const String caveTripMediaPointsRoute = '/cave_trip_media_points';
const String tripReportTemplatesRoute = '/trip_report_templates';

// Cave trip config key
const String activeTripConfigKey = 'active_trip_id';

// The id of the active trip while it is paused; absent while it records.
// Holding the id rather than a flag keeps a pause left behind by one trip
// from applying to the next.
const String pausedTripConfigKey = 'paused_trip_id';

// Beacon detection tuning, a JSON object kept per device
const String beaconDetectionConfigKey = 'beacon_detection_config';

// Auto-add entrance cave place when creating a new cave
const String autoAddEntrancePlaceKey = 'auto_add_entrance_place';

// Allow bulk deletion of top-level objects (caves or others) via selection mode
const String allowMainObjectBulkDeletesKey = 'allow_main_object_bulk_deletes';

/// What the bulk-delete setting reads as before anyone has changed it; the
/// home screen and the settings switch must agree on it.
const String allowMainObjectBulkDeletesDefault = 'true';

// QR scan ambiguity policy: when a scanned code matches places in multiple
// caves, either show a disambiguation dialog ('dialog', default) or silently
// open the match from the last-opened cave ('prefer_last_cave').
const String qrScanAmbiguityPolicyKey = 'qr_scan_ambiguity_policy';

// Same as above, but for deep links (sp://...).
const String deepLinkAmbiguityPolicyKey = 'deep_link_ambiguity_policy';

const String ambiguityPolicyDialog = 'dialog';
const String ambiguityPolicyPreferLastCave = 'prefer_last_cave';

// Raster-map sort option (persisted so MapViewerPage and QR handler agree)
const String rasterMapSortFieldKey = 'raster_map_sort_field';
const String rasterMapSortAscKey = 'raster_map_sort_asc';

// Cave-places nav bar sort option (horizontal list in RasterMapNavBar)
const String cavePlacesNavBarSortFieldKey = 'cave_places_navbar_sort_field';
const String cavePlacesNavBarSortAscKey = 'cave_places_navbar_sort_asc';

// Surface map (geographic cave-places map): last base layer / overlays /
// camera, and the MBTiles auto-load + per-file role configuration.
const String mapScreenPrefsKey = 'map_screen_prefs';
// The 3D terrain view's own choice of map and marks (JSON).
const String terrainViewLayersKey = 'terrain_view_layers';
// Where ground for it is downloaded from: a GroundWish name.
const String terrainGroundWishKey = 'terrain_ground_wish';
const String mapMbtilesConfigKey = 'map_mbtiles_config';

// App-wide coordinate display format (decimal / dms / utm), see
// CoordinateDisplayFormat.id.
const String coordinateFormatKey = 'coordinate_display_format';

// 'true'/'false': cache online base-map tiles on disk for offline reuse.
const String tileCacheEnabledKey = 'map_tile_cache_enabled';
