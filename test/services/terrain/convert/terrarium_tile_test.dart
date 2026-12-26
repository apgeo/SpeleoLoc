import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/terrarium_tile.dart';

/// An invented WebP tile (lossless): 100 m at the west edge, one metre more
/// every eight pixels.
final Uint8List _webpRamp = base64Decode(
  'UklGRuYAAABXRUJQVlA4TNkAAAAv/8F/AHAYSbZpJftt27ZtxDoxTAGj/xMQwCCGMIwRjGIM45'
  'jAJKYwjRnMYg7zWMAilrCMFaxiDevYwCa2sI0d7GIP+zjAIY5wjBOc4gznuMAlrnCNG9ziDvd4'
  'wCOe8IwXvOIN7/jAJ77wjR/84g//qP/0n/7Tf/pP/+k//af/9J/+03/6T//pP/2n//Sf/tN/+k'
  '//6T/9p//0n/7Tf/pP/+k//af/9J/+03/6T//pP/2n//Sf/tN/+k//6T/9p//0n/7Tf/pP/+k/'
  '/af/9J/+03/6T//pP30EAA==',
);

void main() {
  img.Image picture({int size = sourceTileSize, int channels = 3}) =>
      img.Image(width: size, height: size, numChannels: channels);

  test('red, green and blue make up the height', () {
    for (final channels in [3, 4]) {
      final image = picture(channels: channels)
        ..setPixelRgba(0, 0, 128, 0, 0, 255)
        ..setPixelRgba(1, 0, 131, 232, 128, 255)
        ..setPixelRgba(0, 1, 127, 246, 0, 255);
      final heights = decodeTerrariumTile(img.encodePng(image, level: 1));
      expect(heights, hasLength(sourceTileSize * sourceTileSize));
      expect(heights[0], 0);
      expect(heights[1], 1000.5);
      expect(heights[sourceTileSize], -10);
    }
  });

  test('a WebP tile is read', () {
    final heights = decodeTerrariumTile(_webpRamp);
    for (var i = 0; i < heights.length; i++) {
      expect(heights[i], 100 + (i % sourceTileSize) ~/ 8);
    }
  });

  test('anything else is refused as damaged', () {
    for (final bytes in [
      Uint8List(0),
      utf8.encode('<html>Not a tile</html>'),
      Uint8List.sublistView(_webpRamp, 0, 40),
      img.encodePng(picture(size: 256), level: 1),
    ]) {
      expect(() => decodeTerrariumTile(bytes), throwsFormatException);
    }
  });
}
