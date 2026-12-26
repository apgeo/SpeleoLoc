import 'dart:convert';
import 'dart:typed_data';

/// The one thing needed from a vector tile of survey outlines: the names of
/// the surveys in it.
///
/// Each outline has a single text, its survey's name, and a vector tile
/// keeps the texts of a layer in a list of their own, so the outlines need
/// not be read.
abstract final class CoverageTile {
  static const int _tileLayer = 3;
  static const int _layerValue = 4;
  static const int _valueText = 1;

  /// Empty when [bytes] are not such a tile.
  static Set<String> surveysIn(Uint8List bytes) {
    try {
      return {
        for (final layer in _parts(bytes, _tileLayer))
          for (final value in _parts(layer, _layerValue))
            for (final text in _parts(value, _valueText)) utf8.decode(text),
      };
    } on FormatException {
      return const {};
    }
  }

  /// The length-prefixed fields numbered [wanted] of a protocol buffer.
  static List<Uint8List> _parts(Uint8List message, int wanted) {
    final parts = <Uint8List>[];
    var at = 0;
    void take(int length) {
      at += length;
      if (length < 0 || at > message.length) {
        throw const FormatException('cut short');
      }
    }

    int varint() {
      var value = 0;
      for (var shift = 0; ; shift += 7) {
        if (shift > 63) throw const FormatException('number too long');
        take(1);
        final byte = message[at - 1];
        value |= (byte & 0x7f) << shift;
        if (byte < 0x80) return value;
      }
    }

    while (at < message.length) {
      final tag = varint();
      switch (tag & 7) {
        case 0:
          varint();
        case 1:
          take(8);
        case 2:
          final length = varint();
          take(length);
          if (tag >> 3 == wanted) {
            parts.add(Uint8List.sublistView(message, at - length, at));
          }
        case 5:
          take(4);
        default:
          throw const FormatException('not a protocol buffer');
      }
    }
    return parts;
  }
}
