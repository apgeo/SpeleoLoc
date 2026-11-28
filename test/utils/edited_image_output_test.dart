import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/utils/edited_image_output.dart';

/// What the image editor's result keeps of the picture it was made from.
/// Every picture here is invented.
void main() {
  Uint8List jpegWith({int? orientation, String? gpsRef, int width = 8}) {
    final image = img.Image(width: width, height: 6);
    if (orientation != null) image.exif.imageIfd.orientation = orientation;
    if (gpsRef != null) image.exif.gpsIfd[0x0001] = img.IfdValueAscii(gpsRef);
    return img.encodeJpg(image);
  }

  /// The marker bytes of [jpeg]'s segments up to the start of the scan:
  /// 0xD8 for the start of the image, 0xE0 for APP0 (JFIF), 0xE1 for APP1.
  List<int> markersOf(Uint8List jpeg) {
    final markers = [jpeg[1]];
    var at = 2;
    while (at + 4 <= jpeg.length && jpeg[at] == 0xFF) {
      final marker = jpeg[at + 1];
      markers.add(marker);
      if (marker == 0xDA) break;
      at += 2 + (jpeg[at + 2] << 8 | jpeg[at + 3]);
    }
    return markers;
  }

  group('EditedImageFormat.of', () {
    test('a JPEG stays a JPEG', () {
      expect(EditedImageFormat.of(jpegWith()), EditedImageFormat.jpeg);
    });

    test('a HEIF photo becomes a JPEG', () {
      final heif = Uint8List.fromList([
        0, 0, 0, 24, ...'ftypheic'.codeUnits, 0, 0, 0, 0, //
      ]);
      expect(EditedImageFormat.of(heif), EditedImageFormat.jpeg);
    });

    test('a PNG, a GIF and anything else become a PNG', () {
      final picture = img.Image(width: 4, height: 4);
      expect(
        EditedImageFormat.of(img.encodePng(picture)),
        EditedImageFormat.png,
      );
      expect(
        EditedImageFormat.of(img.encodeGif(picture)),
        EditedImageFormat.png,
      );
      expect(EditedImageFormat.of(Uint8List(0)), EditedImageFormat.png);
    });
  });

  test('a name is checked against the format it promises', () {
    expect(EditedImageFormat.jpeg.namedBy('doc_1_cave.JPEG'), isTrue);
    expect(EditedImageFormat.jpeg.namedBy('doc_1_cave.jpg'), isTrue);
    expect(EditedImageFormat.jpeg.namedBy('doc_1_cave.heic'), isFalse);
    expect(EditedImageFormat.png.namedBy('doc_1_plan.png'), isTrue);
    expect(EditedImageFormat.png.namedBy('doc_1_plan.webp'), isFalse);
    expect(EditedImageFormat.png.namedBy('noextension'), isFalse);
  });

  group('withSourceExif', () {
    test('carries the position and marks the pixels upright', () {
      final source = jpegWith(orientation: 6, gpsRef: 'S');
      final edited = jpegWith(width: 6);

      final result = withSourceExif(source: source, edited: edited);

      final exif = img.decodeJpgExif(result)!;
      expect(exif.gpsIfd[0x0001]?.toString(), 'S');
      expect(exif.imageIfd.orientation, 1);
      // Still a picture a decoder reads, at the edited size.
      expect(img.decodeJpg(result)?.width, 6);
    });

    test('goes right after the JFIF header, which must come first', () {
      final source = jpegWith(gpsRef: 'S');
      final edited = jpegWith(width: 6);
      expect(markersOf(edited).take(2), [0xD8, 0xE0]);

      final result = withSourceExif(source: source, edited: edited);

      expect(markersOf(result).take(3), [0xD8, 0xE0, 0xE1]);
      expect(img.decodeJpgExif(result)!.gpsIfd[0x0001]?.toString(), 'S');
      expect(img.decodeJpg(result)?.width, 6);
    });

    test('goes right after the start of the image when there is no JFIF '
        'header', () {
      final source = jpegWith(gpsRef: 'S');
      final withJfif = jpegWith(width: 6);
      final app0End = 4 + (withJfif[4] << 8 | withJfif[5]);
      final edited = Uint8List.fromList([
        ...withJfif.sublist(0, 2),
        ...withJfif.sublist(app0End),
      ]);
      expect(markersOf(edited).take(2), isNot(contains(0xE0)));

      final result = withSourceExif(source: source, edited: edited);

      expect(markersOf(result).take(2), [0xD8, 0xE1]);
      expect(img.decodeJpgExif(result)!.gpsIfd[0x0001]?.toString(), 'S');
      expect(img.decodeJpg(result)?.width, 6);
    });

    test('hands back unchanged bytes as they are', () {
      final source = jpegWith(orientation: 6, gpsRef: 'S');

      final result = withSourceExif(
        source: source,
        edited: Uint8List.fromList(source),
      );

      expect(result, source);
      expect(img.decodeJpgExif(result)!.imageIfd.orientation, 6);
    });

    test('leaves a PNG result and a source without EXIF alone', () {
      final png = img.encodePng(img.Image(width: 4, height: 4));
      final source = jpegWith(gpsRef: 'N');
      expect(withSourceExif(source: source, edited: png), png);

      final edited = jpegWith(width: 6);
      final bare = jpegWith();
      expect(withSourceExif(source: bare, edited: edited), edited);
    });
  });
}
