import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/services/trip_media/media_capture_time.dart';
import 'package:speleoloc/services/trip_media/trip_media_item.dart';
import 'package:speleoloc/services/trip_media/trip_media_source.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/documentation_file_helper.dart';

/// The files the user picks in the system picker, for devices where the
/// library cannot be enumerated: the app does not ask for it, or the user
/// denied it.
///
/// The picker needs no permission of its own. What it costs is the
/// library's own capture dates: the picked file is a copy in a cache
/// directory, stamped with the moment of copying, so the time comes from
/// what the camera wrote inside the file, or is left open.
class PickedFilesMediaSource implements TripMediaSource {
  /// Set [ownsFiles] only where every picked file is a copy made for this
  /// app: [release] deletes them. A desktop picker hands over the user's
  /// own files.
  PickedFilesMediaSource({ImagePicker? picker, bool ownsFiles = false})
    : _picker = picker ?? ImagePicker(),
      _ownsFiles = ownsFiles;

  final ImagePicker _picker;
  final bool _ownsFiles;
  final _log = AppLogger.of('PickedFilesMediaSource');

  /// Everything picked so far, so that picking again adds to the list and
  /// the places already assigned to it survive.
  final List<TripMediaItem> _picked = [];

  /// Size and a hash of the head of each picked file. The picker hands
  /// over a fresh cache copy every time, so the same picture chosen twice
  /// arrives under two paths — and on iOS under two names as well, so only
  /// the content recognises it.
  final Set<String> _pickedKeys = {};

  /// Each picked item's content key, by item id: a picked file is a fresh
  /// copy with no stable id of its own, so its content is what identifies
  /// it from one pick to the next.
  final Map<String, String> _keyByItem = {};

  /// Enough of a file to tell two pictures apart: the header and the first
  /// stretch of image data.
  static const int _keyBytes = 64 * 1024;

  static Future<String> _contentKey(File file) async {
    final head = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, _keyBytes)) {
      head.add(chunk);
    }
    final digest = DocumentationFileHelper.computeSha256(head.takeBytes());
    return '${await file.length()}:$digest';
  }

  @override
  String get id => 'picked_files';

  @override
  bool get choosesItems => true;

  @override
  Future<int> chooseMore() async {
    final List<XFile> chosen;
    try {
      chosen = await _picker.pickMultipleMedia();
    } catch (e, st) {
      _log.warning('media picker failed', e, st);
      return 0;
    }
    var added = 0;
    for (final x in chosen) {
      final file = File(x.path);
      if (!await file.exists()) continue;
      final key = await _contentKey(file);
      if (!_pickedKeys.add(key)) {
        await _discard(file);
        continue;
      }
      final resolved = await _resolve(x);
      _picked.add(resolved);
      _keyByItem[resolved.id] = key;
      added++;
    }
    return added;
  }

  @override
  Future<List<TripMediaItem>> list({DateTime? from, DateTime? to}) async {
    // The picker has no date range of its own, so the caller's range is
    // applied here instead of being silently ignored.
    final dated = <(DateTime, TripMediaItem)>[];
    final undated = <TripMediaItem>[];
    for (final item in _picked) {
      final at = item.capturedAt;
      if (at == null) {
        undated.add(item);
      } else if ((from == null || !at.isBefore(from)) &&
          (to == null || !at.isAfter(to))) {
        dated.add((at, item));
      }
    }
    dated.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, item) in dated) item, ...undated];
  }

  Future<TripMediaItem> _resolve(XFile x) async {
    final file = File(x.path);
    final isVideo = _looksLikeVideo(x);
    return TripMediaItem(
      id: x.path,
      kind: isVideo ? TripMediaKind.video : TripMediaKind.photo,
      capturedAt: isVideo
          ? await MediaCaptureTime.fromVideoFile(file)
          : await MediaCaptureTime.fromImageFile(file),
      displayName: x.name,
    );
  }

  Future<void> _discard(File file) async {
    if (!_ownsFiles) return;
    try {
      await file.delete();
    } catch (e, st) {
      _log.fine('could not remove the copy ${file.path}', e, st);
    }
  }

  /// The picker reports a mime type on some platforms and nothing on others,
  /// so the extension is the fallback discriminator.
  static bool _looksLikeVideo(XFile x) {
    final mime = x.mimeType?.toLowerCase();
    if (mime != null && mime.isNotEmpty) return mime.startsWith('video/');
    final path = x.path.toLowerCase();
    final dot = path.lastIndexOf('.');
    if (dot < 0) return false;
    return DocumentationFileHelper.videoExtensions.contains(
      path.substring(dot + 1),
    );
  }

  @override
  Future<Uint8List?> thumbnail(TripMediaItem item, {int edge = 200}) async {
    // No platform thumbnailer here: the screen renders stills from the file
    // itself and shows a placeholder for videos.
    return null;
  }

  @override
  Future<File?> file(TripMediaItem item) async {
    final f = File(item.id);
    return await f.exists() ? f : null;
  }

  /// A picked file is already a local copy, so it is scanned as it is.
  @override
  Future<R?> withScanImage<R>(
    TripMediaItem item,
    Future<R?> Function(File file) use,
  ) async {
    if (!item.isPhoto) return null;
    final f = await file(item);
    return f == null ? null : use(f);
  }

  @override
  Future<String?> scanKey(TripMediaItem item) async {
    final key = _keyByItem[item.id];
    return key == null ? null : 'picked:$key';
  }

  /// Deletes the copies, where they are this app's own: a trip's pictures and
  /// videos can be gigabytes, and the platform clears its cache only once
  /// the phone runs short of space. Safe once the import that needed them
  /// has finished.
  @override
  Future<void> release() async {
    for (final item in _picked) {
      await _discard(File(item.id));
    }
    _picked.clear();
  }
}
