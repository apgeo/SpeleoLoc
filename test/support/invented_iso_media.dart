import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Invented MP4 and HEIC files, holding only the boxes a capture time is
/// read from and filler where the pictures would be.

List<int> _be(int value, int bytes) => [
  for (var i = bytes - 1; i >= 0; i--) value >> (8 * i) & 0xff,
];

List<int> isoBox(String type, List<int> content) => [
  ..._be(content.length + 8, 4),
  ...ascii.encode(type),
  ...content,
];

/// A video recorded at [at], or one that does not say when for null. As on
/// a phone, the header comes after the data. [wide] uses the 64-bit fields
/// both for the data's size and for the time.
Uint8List inventedVideo(DateTime? at, {bool wide = false}) {
  final seconds = at == null ? 0 : at.difference(DateTime.utc(1904)).inSeconds;
  final data = List.filled(5000, 7);
  return Uint8List.fromList([
    ...isoBox('ftyp', ascii.encode('isom0000')),
    if (wide) ...[
      ..._be(1, 4),
      ...ascii.encode('mdat'),
      ..._be(data.length + 16, 8),
      ...data,
    ] else
      ...isoBox('mdat', data),
    ...isoBox('moov', [
      ...isoBox('udta', [1, 2, 3]),
      ...isoBox('mvhd', [
        ...[if (wide) 1 else 0, 0, 0, 0],
        ..._be(seconds, wide ? 8 : 4),
        ...List.filled(92, 0),
      ]),
    ]),
  ]);
}

/// A HEIC picture whose EXIF is [exif], stored behind the picture itself.
Uint8List inventedHeic(img.ExifData exif) {
  final out = img.OutputBuffer();
  exif.write(out);
  final block = [
    ..._be(6, 4),
    ...ascii.encode('Exif'),
    0,
    0,
    ...out.getBytes(),
  ];

  List<int> entry(int id, String type) => isoBox('infe', [
    ...[2, 0, 0, 0],
    ..._be(id, 2),
    ..._be(0, 2),
    ...ascii.encode(type),
    0,
  ]);
  List<int> place(int id, int offset, int length) => [
    ..._be(id, 2),
    ..._be(0, 2),
    ..._be(1, 2),
    ..._be(offset, 4),
    ..._be(length, 4),
  ];
  List<int> meta(int pictureAt) => isoBox('meta', [
    ...[0, 0, 0, 0],
    ...isoBox('hdlr', List.filled(20, 0)),
    ...isoBox('iinf', [
      ...[0, 0, 0, 0],
      ..._be(2, 2),
      ...entry(1, 'hvc1'),
      ...entry(2, 'Exif'),
    ]),
    ...isoBox('iloc', [
      ...[0, 0, 0, 0],
      ..._be(0x4400, 2),
      ..._be(2, 2),
      ...place(1, pictureAt, 3000),
      ...place(2, pictureAt + 3000, block.length),
    ]),
  ]);

  final type = isoBox('ftyp', ascii.encode('heic0000'));
  final pictureAt = type.length + meta(0).length + 8;
  return Uint8List.fromList([
    ...type,
    ...meta(pictureAt),
    ...isoBox('mdat', [...List.filled(3000, 7), ...block]),
  ]);
}
