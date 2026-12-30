/// Whether an offered item is a still or a moving picture. Only stills can
/// be scanned for a QR label — pulling a frame out of a video would need a
/// decoder this app does not ship.
enum TripMediaKind { photo, video }

/// One photo or video offered to the trip-media import, independent of which
/// [TripMediaSource] produced it.
class TripMediaItem {
  const TripMediaItem({
    required this.id,
    required this.kind,
    required this.capturedAt,
    this.displayName,
  });

  /// Opaque, source-specific handle: a MediaStore / PHAsset id for the
  /// device library, an absolute path for picked files.
  final String id;

  final TripMediaKind kind;

  /// When the camera took it, or null when the file does not say. A file's
  /// own modification date is never offered instead: a picked file is a
  /// copy, and that date is the moment of copying.
  final DateTime? capturedAt;

  /// File name or album title, when the source knows one.
  final String? displayName;

  bool get isPhoto => kind == TripMediaKind.photo;
}
