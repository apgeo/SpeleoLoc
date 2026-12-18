import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/settings/settings_beacons_page.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:speleoloc/widgets/log_points_scanner.dart';
import 'package:speleoloc/widgets/qr_scanner_launcher.dart';

/// Opens the pages the status strips lead to, from above the navigator
/// where the strips live.
///
/// It also watches the navigator, because the strip is on every screen —
/// the trip page and the detection settings included — and tapping it
/// there must not stack a second copy of the page already showing.
class FieldStatusNavigator extends NavigatorObserver {
  FieldStatusNavigator(
    this._navigatorKey, {
    Future<int> Function(BuildContext) logPoints = openLogPointsScanner,
  }) : _logPoints = logPoints;

  final GlobalKey<NavigatorState> _navigatorKey;
  final Future<int> Function(BuildContext) _logPoints;

  static const String detectionSettingsRouteName = 'field_status/detection';

  /// The navigator's routes, bottom first, as far as its notifications
  /// tell; dialogs, menus and sheets included.
  final List<Route<dynamic>> _routes = [];

  /// A dialog, menu or sheet is showing. A page pushed over it would take
  /// the place its own `Navigator.pop` expects to close — a progress dialog
  /// would pop the new page and stay on screen — so strip taps wait.
  bool get _popupOnTop => _routes.lastOrNull is PopupRoute;

  /// The page showing, ignoring anything drawn over it.
  RouteSettings? get _topPage {
    for (final route in _routes.reversed) {
      if (route is PageRoute) return route.settings;
    }
    return null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _routes.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (newRoute == null) {
      if (at >= 0) _routes.removeAt(at);
    } else if (at >= 0) {
      _routes[at] = newRoute;
    } else {
      _routes.add(newRoute);
    }
  }

  void openTrip(Uuid tripUuid) {
    if (_popupOnTop) return;
    final top = _topPage;
    if (top?.name == caveTripRoute && top?.arguments == tripUuid) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    unawaited(navigator.pushNamed<bool>(caveTripRoute, arguments: tripUuid));
  }

  void openDetectionSettings() {
    if (_popupOnTop) return;
    if (_topPage?.name == detectionSettingsRouteName) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    unawaited(
      navigator.push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: detectionSettingsRouteName),
          builder: (_) => const SettingsBeaconsPage(),
        ),
      ),
    );
  }

  /// Opens the scanner in its Log points mode. The strip sits above the
  /// navigator, so the scanner is opened from the navigator's own context.
  void openLogPoints() {
    if (_popupOnTop) return;
    if (_topPage?.name == qrScannerRouteName) return;
    final context = _navigatorKey.currentContext;
    if (context == null) return;
    unawaited(_logPoints(context));
  }
}
