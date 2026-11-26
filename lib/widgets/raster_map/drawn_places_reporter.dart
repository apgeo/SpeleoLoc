import 'package:flutter/widgets.dart';
import 'package:speleoloc/data/source/database/app_database.dart';

/// Tells [onDrawn] which places [child] draws, after the frame that draws
/// them, so a page can look up where a place sits on the picture without
/// writing its own fields from a build method.
///
/// The places a map editor draws can differ from the stored ones — on a
/// server's reduced picture their points are carried into its pixels — and
/// only the widget that builds the editor knows them.
class DrawnPlacesReporter extends StatefulWidget {
  const DrawnPlacesReporter({
    required this.places,
    required this.onDrawn,
    required this.child,
    super.key,
  });

  final List<CavePlaceWithDefinition> places;
  final ValueChanged<List<CavePlaceWithDefinition>> onDrawn;
  final Widget child;

  @override
  State<DrawnPlacesReporter> createState() => _DrawnPlacesReporterState();
}

class _DrawnPlacesReporterState extends State<DrawnPlacesReporter> {
  @override
  void initState() {
    super.initState();
    _report();
  }

  @override
  void didUpdateWidget(DrawnPlacesReporter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.places, widget.places)) _report();
  }

  void _report() {
    final places = widget.places;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // A later list reports itself; only the one still shown counts.
      if (mounted && identical(widget.places, places)) widget.onDrawn(places);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
