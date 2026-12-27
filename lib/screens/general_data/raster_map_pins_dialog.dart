import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// What to do with a map's points when its picture is replaced.
enum RasterMapPinsChoice {
  /// Move each point with the picture's change of size.
  scale,

  /// Leave the points where they are stored.
  keep,
}

/// Warns that [count] points were placed on the picture being replaced, and
/// asks what becomes of them; null when the caver goes back to the form.
///
/// Moving them is offered only when [canScale]: when the new picture is the
/// old one at another size. Nothing is chosen for the caver — dismissing the
/// dialog saves nothing.
Future<RasterMapPinsChoice?> showRasterMapPinsDialog(
  BuildContext context, {
  required int count,
  required bool canScale,
}) => showDialog<RasterMapPinsChoice>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text(LocServ.inst.t('raster_map_pins_title')),
    content: Text(
      LocServ.inst.plural(
        canScale ? 'raster_map_pins_scalable' : 'raster_map_pins_not_scalable',
        count,
        {'count': '$count'},
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(ctx),
        child: Text(LocServ.inst.t('cancel')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(ctx, RasterMapPinsChoice.keep),
        child: Text(LocServ.inst.t('raster_map_pins_keep')),
      ),
      if (canScale)
        TextButton(
          onPressed: () => Navigator.pop(ctx, RasterMapPinsChoice.scale),
          child: Text(LocServ.inst.t('raster_map_pins_scale')),
        ),
    ],
  ),
);
