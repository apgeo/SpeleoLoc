import 'package:flutter/widgets.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/uuid.dart';

/// Typed argument bundle for `cavePlaceRoute`. Replaces the previous
/// `Map<String, Uuid?>` payload + unsafe cast in `app.dart`.
class CavePlaceRouteArgs {
  const CavePlaceRouteArgs({required this.caveUuid, this.cavePlaceUuid});
  final Uuid caveUuid;
  final Uuid? cavePlaceUuid;
}

/// Typed argument bundle for `cavePlaceViewRoute`.
class CavePlaceViewRouteArgs {
  const CavePlaceViewRouteArgs({
    required this.cavePlaceUuid,
    this.caveUuid,
    this.initialRasterMapUuid,
  });
  final Uuid cavePlaceUuid;
  final Uuid? caveUuid;
  final Uuid? initialRasterMapUuid;
}

/// Centralised, type-safe navigation helpers. Wraps the named-route
/// machinery so call-sites never have to pass `arguments: <untyped>` and
/// the page builders never have to do `as Map<String, Uuid?>?` casts —
/// the unsafe boundary lives in exactly one place (`app.dart`).
///
/// Each helper's return type is fixed to match the matching
/// `MaterialPageRoute<T>` declared in `app.dart`'s `onGenerateRoute`.
/// Do NOT add a `<T>` type parameter to these methods: with the named
/// route machinery, `Navigator.pushNamed<T>` performs a runtime
/// `route as Route<T?>?` cast, so the `T` on `pushNamed` MUST equal the
/// `T` baked into the constructed `MaterialPageRoute<T>` or the cast
/// throws (`MaterialPageRoute<X> is not a subtype of Route<Y?>?`).
///
/// Full `go_router` migration is deferred; this class delivers the
/// "type-safe routing" half without touching `navigatorKey` or
/// `DeepLinkHandler` integration.
class AppRoutes {
  const AppRoutes._();

  static Future<void> pushHomeReplaceAll(BuildContext c) =>
      Navigator.pushNamedAndRemoveUntil<void>(c, homeRoute, (_) => false);

  static Future<bool?> pushCave(BuildContext c, Uuid caveUuid) =>
      Navigator.pushNamed<bool>(c, caveRoute, arguments: caveUuid);

  static Future<bool?> pushCavePlace(
    BuildContext c, {
    required Uuid caveUuid,
    Uuid? cavePlaceUuid,
  }) => Navigator.pushNamed<bool>(
    c,
    cavePlaceRoute,
    arguments: CavePlaceRouteArgs(
      caveUuid: caveUuid,
      cavePlaceUuid: cavePlaceUuid,
    ),
  );

  static Future<void> pushCavePlaceView(
    BuildContext c, {
    required Uuid cavePlaceUuid,
    Uuid? caveUuid,
    Uuid? initialRasterMapUuid,
  }) => Navigator.pushNamed<void>(
    c,
    cavePlaceViewRoute,
    arguments: CavePlaceViewRouteArgs(
      cavePlaceUuid: cavePlaceUuid,
      caveUuid: caveUuid,
      initialRasterMapUuid: initialRasterMapUuid,
    ),
  );

  /// [pushCavePlace], or in place of the current route when [replace].
  static Future<bool?> openCavePlace(
    BuildContext c, {
    required bool replace,
    required Uuid caveUuid,
    Uuid? cavePlaceUuid,
  }) {
    final args = CavePlaceRouteArgs(
      caveUuid: caveUuid,
      cavePlaceUuid: cavePlaceUuid,
    );
    return replace
        ? Navigator.pushReplacementNamed<bool, Object?>(
            c,
            cavePlaceRoute,
            arguments: args,
          )
        : Navigator.pushNamed<bool>(c, cavePlaceRoute, arguments: args);
  }

  /// [pushCavePlaceView], or in place of the current route when [replace].
  static Future<void> openCavePlaceView(
    BuildContext c, {
    required bool replace,
    required Uuid cavePlaceUuid,
    Uuid? caveUuid,
    Uuid? initialRasterMapUuid,
  }) {
    final args = CavePlaceViewRouteArgs(
      cavePlaceUuid: cavePlaceUuid,
      caveUuid: caveUuid,
      initialRasterMapUuid: initialRasterMapUuid,
    );
    return replace
        ? Navigator.pushReplacementNamed<void, Object?>(
            c,
            cavePlaceViewRoute,
            arguments: args,
          )
        : Navigator.pushNamed<void>(c, cavePlaceViewRoute, arguments: args);
  }

  static Future<bool?> pushRasterMaps(BuildContext c, Uuid caveUuid) =>
      Navigator.pushNamed<bool>(c, rasterMapsRoute, arguments: caveUuid);

  static Future<void> pushSettings(BuildContext c) =>
      Navigator.pushNamed<void>(c, settingsRoute);

  /// Straight to whether editing points rewrites a trip's log — the setting
  /// the trip screens' log warnings refer to.
  static Future<void> pushTripLogSettings(BuildContext c) =>
      Navigator.pushNamed<void>(c, tripLogSettingsRoute);

  static Future<bool?> pushCaveTrip(BuildContext c, Uuid tripUuid) =>
      Navigator.pushNamed<bool>(c, caveTripRoute, arguments: tripUuid);

  static Future<void> pushCaveTripList(BuildContext c, Uuid caveUuid) =>
      Navigator.pushNamed<void>(c, caveTripListRoute, arguments: caveUuid);

  static Future<void> pushCaveTripLog(BuildContext c, Uuid tripUuid) =>
      Navigator.pushNamed<void>(c, caveTripLogRoute, arguments: tripUuid);

  /// Resolves to true when the media import changed the trip, so the trip
  /// screen knows to reload.
  static Future<bool?> pushCaveTripMediaPoints(BuildContext c, Uuid tripUuid) =>
      Navigator.pushNamed<bool>(
        c,
        caveTripMediaPointsRoute,
        arguments: tripUuid,
      );

  static Future<void> pushTripReportTemplates(BuildContext c) =>
      Navigator.pushNamed<void>(c, tripReportTemplatesRoute);
}
