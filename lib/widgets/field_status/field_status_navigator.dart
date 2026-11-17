import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speleoloc/screens/settings/settings_beacons_page.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/uuid.dart';

/// Opens the pages the status strips lead to, from above the navigator
/// where the strips live.
///
/// It also watches the navigator, because the strip is on every screen —
/// the trip page and the detection settings included — and tapping it
/// there must not stack a second copy of the page already showing.
class FieldStatusNavigator extends NavigatorObserver {
  FieldStatusNavigator(this._navigatorKey);

  final GlobalKey<NavigatorState> _navigatorKey;

  static const String detectionSettingsRouteName = 'field_status/detection';

  Route<dynamic>? _top;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _top = route;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (identical(route, _top)) _top = previousRoute;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (identical(route, _top)) _top = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (identical(oldRoute, _top)) _top = newRoute;
  }

  void openTrip(Uuid tripUuid) {
    final top = _top?.settings;
    if (top?.name == caveTripRoute && top?.arguments == tripUuid) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    unawaited(navigator.pushNamed<bool>(caveTripRoute, arguments: tripUuid));
  }

  void openDetectionSettings() {
    if (_top?.settings.name == detectionSettingsRouteName) return;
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
}
