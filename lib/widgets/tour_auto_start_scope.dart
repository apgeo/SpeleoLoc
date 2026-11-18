import 'package:flutter/widgets.dart';

/// Tells the screens below whether the caver is in the field now — a trip
/// open or detection on — so their help tours hold off starting by
/// themselves. Without a scope above them, tours behave as before.
class TourAutoStartScope extends InheritedWidget {
  const TourAutoStartScope({
    super.key,
    required this.inTheField,
    required super.child,
  });

  final bool inTheField;

  /// Read without subscribing: a tour decides once, when its screen opens.
  static bool inTheFieldAt(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TourAutoStartScope>()?.inTheField ??
      false;

  @override
  bool updateShouldNotify(TourAutoStartScope oldWidget) =>
      inTheField != oldWidget.inTheField;
}
