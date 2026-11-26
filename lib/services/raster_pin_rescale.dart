/// How a raster map's points can follow its picture when the caver replaces
/// the picture with another of the same drawing — say a sharper scan.
///
/// Points are stored in the old picture's own pixels. They can be carried
/// over only when the new picture is the old one at another size: the same
/// shape, each side scaled on its own factor. Anything else — a different
/// crop, a turned scan, an unreadable size — leaves no rule to move them by.
abstract final class RasterPinRescale {
  /// How far the two pictures' proportions may differ and still be taken as
  /// the same drawing: two scans of one sheet are rarely cropped to the
  /// same pixel.
  static const double aspectTolerance = 0.01;

  /// The factors that carry a point from [from] to [to], or null when the
  /// points cannot be carried: a size unknown, empty, or of another shape.
  static ({double x, double y})? factors(
    ({int width, int height})? from,
    ({int width, int height})? to,
  ) {
    if (from == null || to == null) return null;
    if (from.width <= 0 || from.height <= 0) return null;
    if (to.width <= 0 || to.height <= 0) return null;
    final before = from.width / from.height;
    final after = to.width / to.height;
    if ((after - before).abs() > before * aspectTolerance) return null;
    return (x: to.width / from.width, y: to.height / from.height);
  }
}
