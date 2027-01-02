import 'package:flutter/foundation.dart';

/// Compile-time deployment configuration.
///
/// The single switch between developer builds and store builds. Everything
/// gated on [devToolsEnabled] is tree-shaken out of release binaries, so a
/// store build cannot expose test tooling by accident.
abstract final class BuildConfig {
  /// Whether developer/test tooling (test-archive loading, DB reinitialize
  /// with test data, manual QR entry, SQL runner) is compiled in.
  ///
  /// Defaults to on in debug/profile builds and off in release builds.
  /// Override per build with `--dart-define=DEV_TOOLS=true|false` — e.g.
  /// `DEV_TOOLS=true` on a release-mode build used for internal testing.
  static const bool devToolsEnabled = bool.fromEnvironment(
    'DEV_TOOLS',
    defaultValue: kDebugMode || kProfileMode,
  );

  /// Whether the app offers to load the sample-data archive at
  /// `test_archive_url` (first-start prompt on an empty database, and the
  /// button on the export/import page).
  ///
  /// Separate from [devToolsEnabled] so a store build can carry sample data
  /// for closed testing and store review — testers have no beacons or cave
  /// QR plates, so an empty app gives them nothing to try — without also
  /// shipping the SQL runner and the other developer tooling. The archive is
  /// downloaded on request, never bundled. Override per build with
  /// `--dart-define=SAMPLE_DATA=true|false`; follows [devToolsEnabled]
  /// otherwise.
  static const bool sampleDataEnabled = bool.fromEnvironment(
    'SAMPLE_DATA',
    defaultValue: devToolsEnabled,
  );

  /// Feature switches for builds that ship with a feature hidden, e.g. a
  /// closed-testing build whose testers have no SilexGIS account or no
  /// beacons. Only the entry points are hidden; the code and the stored data
  /// stay, so switching a feature back on loses nothing. Override with
  /// `--dart-define=FEATURE_SILEXGIS=false` / `FEATURE_BEACONS=false`.
  static const bool silexgisEnabled = bool.fromEnvironment(
    'FEATURE_SILEXGIS',
    defaultValue: true,
  );

  /// Bluetooth beacons: settings, the drawer's detection toggle, the
  /// per-place and per-cave beacon screens, and background detection.
  static const bool beaconsEnabled = bool.fromEnvironment(
    'FEATURE_BEACONS',
    defaultValue: true,
  );

  /// The 3D survey-model viewer's entry points: "3D model" and "View in 3D"
  /// buttons and its settings page. Store builds pass false until the owner
  /// has tried it on a phone; opening a model from its document still works.
  static const bool model3dEnabled = bool.fromEnvironment(
    'FEATURE_MODEL_3D',
    defaultValue: true,
  );

  /// The 3D terrain view and the ground areas it needs. Off unless the build
  /// asks for it with `--dart-define=FEATURE_TERRAIN_3D=true`, as the store
  /// builds do. Areas already downloaded stay and are still swept when it is
  /// off.
  static const bool terrain3dEnabled = bool.fromEnvironment(
    'FEATURE_TERRAIN_3D',
  );

  /// The surface map's Google base layers. They load straight from Google's
  /// tile servers without a key or an agreement, which its terms do not
  /// allow, so store builds must pass false; a layer chosen earlier then gives
  /// way to the default one. Builds handed out inside the club keep them.
  static const bool googleLayersEnabled = bool.fromEnvironment(
    'FEATURE_GOOGLE_LAYERS',
    defaultValue: true,
  );

  /// Whether the background-scanning service also counts as using location,
  /// which Android asks for before it hands scan results to an app off the
  /// screen. Google Play wants that use declared and shown on video, so store
  /// builds pass false and accept weaker detection in the background. The
  /// Android build reads the same define and leaves the type and its
  /// permission out of a release manifest: the two must agree, since Android
  /// refuses a service type the manifest does not name.
  static const bool beaconServiceUsesLocation = bool.fromEnvironment(
    'BEACON_SERVICE_LOCATION',
    defaultValue: true,
  );

  /// Language used until the user picks one in settings. Store builds set
  /// `DEFAULT_LOCALE=en` for testers and reviewers outside Romania; a
  /// language already saved on the device still wins.
  static const String defaultLocale = String.fromEnvironment(
    'DEFAULT_LOCALE',
    defaultValue: 'ro',
  );
}
