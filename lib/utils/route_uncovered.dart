import 'dart:async';

import 'package:flutter/widgets.dart';

/// Completes once no other screen lies over [route] any more, not even one
/// that is still sliding away, or once [route] itself has gone.
///
/// The future of a push is no measure of that. It completes as the other
/// screen starts to leave, with its widgets alive until the transition ends,
/// and also when that screen puts another one in its own place.
Future<void> untilUncovered(ModalRoute<Object?> route) async {
  final above = route.secondaryAnimation;
  bool isCovered() => !route.isCurrent || !(above?.isDismissed ?? true);
  if (above != null && route.isActive && isCovered()) {
    final uncovered = Completer<void>();
    void look([Object? _]) {
      if (!isCovered() && !uncovered.isCompleted) uncovered.complete();
    }

    above.addStatusListener(look);
    await Future.any([uncovered.future, route.completed]);
    above.removeStatusListener(look);
  }
  // The other screen's widgets go with the frame after its last.
  if (route.isActive) await WidgetsBinding.instance.endOfFrame;
}
