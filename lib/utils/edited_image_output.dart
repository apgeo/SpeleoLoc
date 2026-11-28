import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The encodings the image editor can write a picture back in.
enum EditedImageFormat {
  jpeg('jpg'),
  png('png');

  const EditedImageFormat(this.extension);

  /// The file extension a picture in this format is stored under.
  final String extension;

  /// The format an edit of [source] is written in.
  ///
  /// A photo stays a JPEG. The editor cannot write HEIF, WebP or GIF, so a
  /// HEIF photo becomes a JPEG like any other camera picture, and everything
  /// else becomes a PNG: lossless, and it keeps transparency.
  static EditedImageFormat of(Uint8List source) =>
      _isJpeg(source) || _isHeif(source) ? jpeg : png;

  /// True when a file called [name] already says it holds this format.
  bool namedBy(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return switch (this) {
      jpeg => ext == 'jpg' || ext == 'jpeg',
      png => ext == 'png',
    };
  }
}

/// Puts the EXIF block of [source] onto [edited], the editor's rendering of
/// it, and returns the result.
///
/// The editor draws a new picture and writes it without metadata, which
/// would take the position and capture time off a caver's photo. The block
/// is carried over the way the import compression keeps it, with what no
/// longer describes the new picture taken out: the editor draws the pixels
/// upright, so the orientation becomes "as stored", and the old thumbnail
/// and pixel dimensions describe a picture before the crop.
///
/// [edited] comes back untouched when it is not a JPEG, when it already has
/// an EXIF block, when [source] has no EXIF block to give, or when it is
/// [source] itself: an edit with no changes hands back the original bytes,
/// still oriented by their own tag.
Uint8List withSourceExif({
  required Uint8List source,
  required Uint8List edited,
}) {
  if (!_isJpeg(source) || !_isJpeg(edited) || _sameBytes(source, edited)) {
    return edited;
  }
  if (img.decodeJpgExif(edited) != null) return edited;
  final exif = img.decodeJpgExif(source);
  if (exif == null || exif.isEmpty) return edited;

  exif.directories.remove('ifd1');
  final image = exif.imageIfd;
  if (image.hasOrientation) image.orientation = 1;
  image
    ..imageWidth = null
    ..imageHeight = null;
  exif.exifIfd
    ..[_pixelXDimension] = null
    ..[_pixelYDimension] = null;
  var segment = _exifSegment(exif);
  if (segment == null) {
    // A maker note can fill the segment on its own; the position and the
    // capture time are worth more than the camera maker's private notes.
    exif.exifIfd[_makerNote] = null;
    segment = _exifSegment(exif);
  }
  if (segment == null) return edited;
  // `img.injectJpgExif` is not used: the pinned version leaves out the APP1
  // marker when the file has no EXIF block yet.
  final at = _exifOffset(edited);
  return Uint8List(edited.length + segment.length)
    ..setRange(0, at, edited)
    ..setRange(at, at + segment.length, segment)
    ..setRange(at + segment.length, edited.length + segment.length, edited, at);
}

/// Where the EXIF segment goes in [jpeg]: right after a JFIF APP0 segment,
/// which JFIF requires to come first, otherwise right after the
/// start-of-image marker.
int _exifOffset(Uint8List jpeg) {
  const afterSoi = 2;
  if (jpeg.length < afterSoi + 4 ||
      jpeg[afterSoi] != 0xFF ||
      jpeg[afterSoi + 1] != 0xE0) {
    return afterSoi;
  }
  final end = afterSoi + 2 + (jpeg[afterSoi + 2] << 8 | jpeg[afterSoi + 3]);
  return end <= jpeg.length ? end : afterSoi;
}

const _pixelXDimension = 0xA002;
const _pixelYDimension = 0xA003;
const _makerNote = 0x927C;

/// The APP1 segment holding [exif], marker included, or null when it does
/// not fit in one segment.
Uint8List? _exifSegment(img.ExifData exif) {
  final tiff = img.OutputBuffer(bigEndian: true);
  exif.write(tiff);
  final body = tiff.getBytes();
  // The length field counts itself and the six-byte "Exif\0\0" header.
  final length = body.length + 8;
  if (length > 0xFFFF) return null;
  return (img.OutputBuffer(bigEndian: true)
        ..writeByte(0xFF)
        ..writeByte(0xE1)
        ..writeUint16(length)
        ..writeBytes(const [0x45, 0x78, 0x69, 0x66, 0, 0])
        ..writeBytes(body))
      .getBytes();
}

bool _isJpeg(Uint8List b) =>
    b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

/// An ISO base-media file whose brand names a HEIF still image.
bool _isHeif(Uint8List b) {
  if (b.length < 12) return false;
  if (String.fromCharCodes(b.sublist(4, 8)) != 'ftyp') return false;
  const brands = {'heic', 'heix', 'heim', 'heis', 'hevc', 'mif1', 'msf1'};
  return brands.contains(String.fromCharCodes(b.sublist(8, 12)));
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
