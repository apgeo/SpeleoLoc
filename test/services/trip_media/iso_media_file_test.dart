import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/services/trip_media/iso_media_file.dart';
import 'package:speleoloc/services/trip_media/media_capture_time.dart';

import '../../support/invented_iso_media.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('iso_media_'));
  tearDown(() => dir.delete(recursive: true));

  File file(List<int> bytes) =>
      File('${dir.path}/invented')..writeAsBytesSync(bytes);

  final at = DateTime.utc(2026, 10, 13, 9, 30, 5);

  test('a video says when it was recorded, in either header width', () async {
    for (final wide in [false, true]) {
      expect(
        await IsoMediaFile.movieCreationTime(
          file(inventedVideo(at, wide: wide)),
        ),
        at.toLocal(),
        reason: 'wide: $wide',
      );
    }
  });

  test('a header whose clock was never set is no time', () async {
    expect(
      await IsoMediaFile.movieCreationTime(file(inventedVideo(null))),
      isNull,
    );
  });

  test('a HEIC picture is dated by its EXIF, zone included', () async {
    final exif = img.ExifData()
      ..exifIfd['DateTimeOriginal'] = '2026:10:13 09:15:00'
      ..exifIfd['OffsetTimeOriginal'] = '+05:45';
    expect(
      await MediaCaptureTime.fromImageFile(file(inventedHeic(exif))),
      DateTime.utc(2026, 10, 13, 3, 30).toLocal(),
    );
  });

  test('cut-off and foreign files give nothing and never throw', () async {
    final video = inventedVideo(at);
    final heic = inventedHeic(
      img.ExifData()..exifIfd['DateTimeOriginal'] = '2026:10:13 09:15:00',
    );
    for (final bytes in [
      <int>[],
      List.filled(64, 0),
      List.filled(64, 0xff),
      video.sublist(0, video.length - 100),
      heic.sublist(0, 120),
      heic.sublist(0, 2000),
    ]) {
      expect(await IsoMediaFile.movieCreationTime(file(bytes)), isNull);
      expect(await MediaCaptureTime.fromImageFile(file(bytes)), isNull);
    }
  });
}
