import 'dart:math' as math;
import 'dart:ui';

/// Pure geometry helpers for the raster-map point editor, kept apart so they
/// can be unit-tested independently of `PhotoView` and `BuildContext`.
///
/// The editor scales and pans the raster image inside a viewport. All math
/// uses the same convention: `viewport.center - imagePoint * scale`.

/// Minimum allowed zoom level for the PhotoView controller.
const double kMinZoom = 0.01;

/// Maximum allowed zoom level for the PhotoView controller.
const double kMaxZoom = 5.0;

/// Clamp [zoom] into the legal [kMinZoom] - [kMaxZoom] range.
double clampZoom(double zoom) => zoom.clamp(kMinZoom, kMaxZoom);

/// Clamp a zoom step from [from] to [to] into the legal range, widened to
/// include [from].
///
/// A picture smaller than a fifth of the viewport is contained at a scale
/// above [kMaxZoom]; clamping the step into the plain range would make
/// zooming in, or a pan that keeps the scale, shrink it. Such a picture
/// stays where it is instead of jumping back inside the range.
double clampZoomStep(double from, double to) => to.clamp(
  from < kMinZoom ? from : kMinZoom,
  from > kMaxZoom ? from : kMaxZoom,
);

/// The scale at which PhotoView contains [picture] in [viewport]: the whole
/// picture shown, as large as it fits.
double containedScale(Size picture, Size viewport) =>
    math.min(viewport.width / picture.width, viewport.height / picture.height);

/// Clamp a programmatic zoom onto a point into the legal range, floored at
/// the picture's [contained] scale when that is known.
///
/// The levels such a zoom asks for are absolute scales picked for pictures
/// larger than the map. A picture contained above them, or above
/// [kMaxZoom], would be shrunk away from the edges instead of zoomed into.
double clampPointZoom(double zoom, double? contained) {
  if (contained == null) return clampZoom(zoom);
  return zoom.clamp(contained, math.max(kMaxZoom, contained));
}

/// Returns the PhotoView `position` offset that centers the given image-space
/// point in [viewport] at the given [scale].
Offset offsetForPoint(
  double imageX,
  double imageY,
  double scale,
  Size viewport,
) {
  final offsetX = (viewport.width / 2) - (imageX * scale);
  final offsetY = (viewport.height / 2) - (imageY * scale);
  return Offset(offsetX, offsetY);
}

/// Represents the target PhotoView transform for [fitPointsTransform].
class FitPointsTransform {
  const FitPointsTransform({required this.scale, required this.offset});

  final double scale;
  final Offset offset;
}

/// Computes a scale + offset that tightly fits all [imagePoints] into
/// [viewport] with [padding] px of margin on each side.
///
/// The scale stays below [kMaxZoom] unless the picture's [contained] scale
/// is above it: a picture that small is not shrunk to frame its points.
///
/// Returns `null` when [imagePoints] is empty.
FitPointsTransform? fitPointsTransform(
  List<Offset> imagePoints,
  Size viewport, {
  double padding = 40.0,
  double? contained,
}) {
  if (imagePoints.isEmpty) return null;

  double minX = imagePoints.first.dx, maxX = minX;
  double minY = imagePoints.first.dy, maxY = minY;
  for (final p in imagePoints) {
    if (p.dx < minX) minX = p.dx;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dy > maxY) maxY = p.dy;
  }

  final imageW = (maxX - minX).clamp(1.0, double.infinity);
  final imageH = (maxY - minY).clamp(1.0, double.infinity);
  final scaleX = (viewport.width - padding * 2) / imageW;
  final scaleY = (viewport.height - padding * 2) / imageH;
  final fit = scaleX < scaleY ? scaleX : scaleY;
  final scale = contained == null
      ? clampZoom(fit)
      : clampZoomStep(contained, fit);

  final centerX = (minX + maxX) / 2;
  final centerY = (minY + maxY) / 2;
  final offset = offsetForPoint(centerX, centerY, scale, viewport);
  return FitPointsTransform(scale: scale, offset: offset);
}
