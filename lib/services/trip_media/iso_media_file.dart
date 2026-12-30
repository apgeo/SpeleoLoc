import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/utils/app_logger.dart';

/// Reads what an ISO base media file says about when it was made: the
/// creation time of an MP4, MOV or 3GP video, and the EXIF block of a HEIC
/// or AVIF picture.
///
/// Only the boxes on the way there are read, seeking over the rest: phones
/// write a video's header after its data, so it can sit gigabytes in.
class IsoMediaFile {
  const IsoMediaFile._();

  static final _log = AppLogger.of('IsoMediaFile');

  /// Creation times count seconds from here, in UTC.
  static final DateTime _epoch = DateTime.utc(1904);

  /// Dates before this are a clock that was never set, or a file counting
  /// from another epoch.
  static final DateTime _earliest = DateTime.utc(1990);

  /// More boxes on one level than any real file has; a damaged one stops
  /// the search here.
  static const int _maxBoxes = 4096;

  /// Enough for a picture's item tables and for its EXIF with a preview.
  static const int _maxRead = 1024 * 1024;

  /// When the video in [file] was recorded, or null when it does not say.
  static Future<DateTime?> movieCreationTime(File file) =>
      _reading(file, (raf, length) async {
        final moov = await _find(raf, 'moov', 0, length);
        if (moov == null) return null;
        final mvhd = await _find(raf, 'mvhd', moov.start, moov.end);
        if (mvhd == null) return null;
        final data = await _read(raf, mvhd.start, 12);
        final seconds = data.getUint8(0) == 1
            ? data.getUint64(4)
            : data.getUint32(4);
        final at = _epoch.add(Duration(seconds: seconds));
        return at.isBefore(_earliest) ? null : at.toLocal();
      });

  /// The EXIF block of the picture in [file], from its TIFF header on, or
  /// null when it has none.
  static Future<Uint8List?> pictureExif(File file) =>
      _reading(file, (raf, length) async {
        final meta = await _find(raf, 'meta', 0, length);
        if (meta == null) return null;
        // A version and flags come before the boxes inside this one.
        final inner = meta.start + 4;
        final iinf = await _find(raf, 'iinf', inner, meta.end);
        final iloc = await _find(raf, 'iloc', inner, meta.end);
        if (iinf == null || iloc == null) return null;

        final id = await _exifItemId(raf, iinf);
        if (id == null) return null;
        final place = _itemPlace(await _read(raf, iloc.start, iloc.size), id);
        if (place == null) return null;

        // The block opens with the distance to its TIFF header.
        final block = await _read(raf, place.offset, place.length);
        final tiff = 4 + block.getUint32(0);
        return Uint8List.sublistView(block, tiff);
      });

  static Future<T?> _reading<T>(
    File file,
    Future<T?> Function(RandomAccessFile raf, int length) read,
  ) async {
    RandomAccessFile? raf;
    try {
      raf = await file.open();
      return await read(raf, await raf.length());
    } catch (e, st) {
      // A damaged file, or one of another kind, is an ordinary outcome.
      _log.fine('no creation time in ${file.path}', e, st);
      return null;
    } finally {
      await raf?.close();
    }
  }

  static Future<ByteData> _read(
    RandomAccessFile raf,
    int offset,
    int length,
  ) async {
    await raf.setPosition(offset);
    final bytes = await raf.read(length < _maxRead ? length : _maxRead);
    return ByteData.sublistView(bytes);
  }

  /// The first box of [type] between [start] and [end], as the range its
  /// content takes.
  static Future<_Range?> _find(
    RandomAccessFile raf,
    String type,
    int start,
    int end,
  ) async {
    var at = start;
    for (var i = 0; i < _maxBoxes && at + 8 <= end; i++) {
      final head = await _read(raf, at, 16);
      var size = head.getUint32(0);
      var header = 8;
      if (size == 1) {
        size = head.getUint64(8);
        header = 16;
      } else if (size == 0) {
        size = end - at;
      }
      if (size < header || at + size > end) return null;
      if (_fourCc(head, 4) == type) return _Range(at + header, at + size);
      at += size;
    }
    return null;
  }

  static String _fourCc(ByteData data, int offset) => String.fromCharCodes([
    for (var i = 0; i < 4; i++) data.getUint8(offset + i),
  ]);

  static Future<int?> _exifItemId(RandomAccessFile raf, _Range iinf) async {
    final data = await _read(raf, iinf.start, iinf.size);
    var at = data.getUint8(0) == 0 ? 6 : 8;
    while (at + 8 <= data.lengthInBytes) {
      final size = data.getUint32(at);
      if (size < 8) return null;
      if (_fourCc(data, at + 4) == 'infe') {
        // Versions 2 and 3 name the item's type and differ in how wide its
        // number is; the older ones hold no EXIF.
        final version = data.getUint8(at + 8);
        if (version == 2 && _fourCc(data, at + 16) == 'Exif') {
          return data.getUint16(at + 12);
        }
        if (version == 3 && _fourCc(data, at + 18) == 'Exif') {
          return data.getUint32(at + 12);
        }
      }
      at += size;
    }
    return null;
  }

  /// Where the item numbered [wanted] is stored in the file, from the item
  /// location table [data].
  static ({int offset, int length})? _itemPlace(ByteData data, int wanted) {
    var at = 0;
    int take(int bytes) {
      var value = 0;
      for (var i = 0; i < bytes; i++) {
        value = value << 8 | data.getUint8(at++);
      }
      return value;
    }

    final version = take(1);
    take(3);
    final sizes = take(2);
    final offsetSize = sizes >> 12;
    final lengthSize = sizes >> 8 & 0xf;
    final baseSize = sizes >> 4 & 0xf;
    final indexSize = version == 0 ? 0 : sizes & 0xf;
    final items = take(version < 2 ? 2 : 4);
    for (var i = 0; i < items; i++) {
      final id = take(version < 2 ? 2 : 4);
      // Anything but 0 counts from somewhere other than the file's start.
      final method = version == 0 ? 0 : take(2) & 0xf;
      take(2);
      final base = take(baseSize);
      final extents = take(2);
      for (var e = 0; e < extents; e++) {
        take(indexSize);
        final offset = take(offsetSize);
        final length = take(lengthSize);
        if (id != wanted) continue;
        return method == 0 ? (offset: base + offset, length: length) : null;
      }
    }
    return null;
  }
}

class _Range {
  const _Range(this.start, this.end);

  final int start;
  final int end;

  int get size => end - start;
}
