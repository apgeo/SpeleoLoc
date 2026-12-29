import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:speleoloc/services/trip_media/iso_media_file.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Reads a capture time out of a picture's or video's own metadata.
///
/// Only needed on the picked-files path: `image_picker` hands over a copy in
/// a cache directory, whose filesystem timestamps are the copy's, so what
/// the camera wrote into the file is the only remaining record of when it
/// was taken.
class MediaCaptureTime {
  const MediaCaptureTime._();

  static final _log = AppLogger.of('MediaCaptureTime');

  /// EXIF writes a local date-time as `YYYY:MM:DD HH:MM:SS`, with no zone;
  /// newer cameras name the zone in a tag of its own.
  static final _exifDateTimeRe = RegExp(
    r'^(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})',
  );

  static final _exifOffsetRe = RegExp(r'^([+-])(\d{2}):(\d{2})');

  /// Parses an EXIF date-time string, returning null for the blank and
  /// all-zero forms cameras write when they have no clock set.
  ///
  /// [offset] is the zone the camera's clock was set to (`+02:00`). Without
  /// one the time is taken to be in the phone's own zone, which is where a
  /// picture of today's trip was taken.
  static DateTime? parseExifDateTime(String? raw, {String? offset}) {
    if (raw == null) return null;
    final match = _exifDateTimeRe.firstMatch(raw.trim());
    if (match == null) return null;
    final parts = [for (var i = 1; i <= 6; i++) int.parse(match.group(i)!)];
    if (parts[0] == 0 || parts[1] == 0 || parts[2] == 0) return null;
    final zone = _exifOffsetRe.firstMatch((offset ?? '').trim());
    try {
      if (zone != null) {
        final ahead = Duration(
          hours: int.parse(zone.group(2)!),
          minutes: int.parse(zone.group(3)!),
        );
        final wall = DateTime.utc(
          parts[0],
          parts[1],
          parts[2],
          parts[3],
          parts[4],
          parts[5],
        );
        final utc = zone.group(1) == '-'
            ? wall.add(ahead)
            : wall.subtract(ahead);
        return utc.toLocal();
      }
      return DateTime(
        parts[0],
        parts[1],
        parts[2],
        parts[3],
        parts[4],
        parts[5],
      );
    } catch (e, st) {
      _log.fine('EXIF date out of range: "$raw"', e, st);
      return null;
    }
  }

  /// How much of a file to read for its EXIF. The Exif segment sits right
  /// after the start-of-image marker, and even with an embedded preview it
  /// stays under 64 KB; the margin covers cameras that put other segments
  /// first.
  static const int headerBytes = 256 * 1024;

  /// When the video in [file] was recorded, by its container's own header;
  /// null for a container that is not of the MP4 family or says nothing.
  static Future<DateTime?> fromVideoFile(File file) =>
      IsoMediaFile.movieCreationTime(file);

  /// Reads only the head of [file] and pulls the capture time out of it —
  /// or, for a HEIC or AVIF picture, the one block that holds its EXIF.
  ///
  /// The whole picture is never loaded: a sweep over a trip's worth of
  /// 10 MB photos would otherwise read gigabytes to find a few bytes each.
  static Future<DateTime?> fromImageFile(File file) async {
    try {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in file.openRead(0, headerBytes)) {
        builder.add(chunk);
      }
      final jpeg = fromImageBytes(builder.takeBytes());
      if (jpeg != null) return jpeg;
      final exif = await IsoMediaFile.pictureExif(file);
      return exif == null
          ? null
          : _fromExif(img.ExifData.fromInputBuffer(img.InputBuffer(exif)));
    } catch (e, st) {
      _log.fine('could not read ${file.path} for EXIF', e, st);
      return null;
    }
  }

  /// Pulls the capture time out of [bytes], preferring the camera's
  /// `DateTimeOriginal` over the file-level `DateTime`, and returning null
  /// when the image carries neither (or is not a JPEG).
  static DateTime? fromImageBytes(Uint8List bytes) {
    try {
      final exif = img.decodeJpgExif(bytes);
      return exif == null ? null : _fromExif(exif);
    } catch (e, st) {
      // A truncated or non-JPEG file is an ordinary outcome here, not a bug.
      _log.fine('EXIF read failed', e, st);
      return null;
    }
  }

  static DateTime? _fromExif(img.ExifData exif) {
    final exifIfd = exif.exifIfd;
    final candidates = [
      (exifIfd['DateTimeOriginal'], exifIfd['OffsetTimeOriginal']),
      (exifIfd['DateTimeDigitized'], exifIfd['OffsetTimeDigitized']),
      (exif.imageIfd['DateTime'], exifIfd['OffsetTime']),
    ];
    for (final (time, offset) in candidates) {
      final parsed = parseExifDateTime(
        time?.toString(),
        offset: offset?.toString(),
      );
      if (parsed != null) return parsed;
    }
    return null;
  }
}
