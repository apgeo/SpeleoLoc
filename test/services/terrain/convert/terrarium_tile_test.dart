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

/// Lossless WebP tiles with one and two colours: open sea, and sea
/// level beside 5 m. Few colours take a path of their own through the reader.
final Uint8List _webpSea = base64Decode(
  'UklGRiwAAABXRUJQVlA4TCAAAAAv/8F/AAcQBYz+BwQCyf7eMxTR/4z//Oc///nPf/7zfw==',
);
final Uint8List _webpTwoHeights = base64Decode(
  'UklGRjoAAABXRUJQVlA4TC4AAAAv/8F/AA+gIG0DFrY7AxjzH3xAJm0z/6Z3V0Ei+j8Bz5fzH/'
  '/xH//xH//xH+MB',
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

  test('a WebP tile of one or two heights is read', () {
    expect(decodeTerrariumTile(_webpSea), everyElement(0));
    final heights = decodeTerrariumTile(_webpTwoHeights);
    for (var i = 0; i < heights.length; i++) {
      expect(heights[i], i % sourceTileSize < sourceTileSize ~/ 2 ? 5 : 0);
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
