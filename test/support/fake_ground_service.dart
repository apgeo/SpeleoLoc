import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../services/terrain/convert/flat_tile.dart';

/// Answers as the ground service does, with invented surveys and a flat
/// world. [answer] may replace any answer; null lets the usual one through.
class FakeGroundService {
  FutureOr<http.Response?> Function(Uri uri)? answer;

  /// Every request that arrived.
  final List<http.BaseRequest> requests = [];
  int open = 0;
  int mostOpen = 0;

  List<Uri> get tiles => [
    for (final r in requests)
      if (r.url.path.endsWith('.webp')) r.url,
  ];

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    open++;
    if (open > mostOpen) mostOpen = open;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return await answer?.call(request.url) ?? _usual(request.url);
    } finally {
      open--;
    }
  });

  static http.Response _usual(Uri uri) => switch (uri.path) {
    '/attribution.json' => http.Response.bytes(
      utf8.encode(jsonEncode(surveys)),
      200,
    ),
    final path when path.endsWith('.mvt') => http.Response.bytes(
      coverageTile(['world', 'valley']),
      200,
    ),
    _ => http.Response.bytes(flatTile, 200),
  };

  static const List<Map<String, Object?>> surveys = [
    {
      'source': 'elsewhere',
      'name': 'Invented far survey',
      'producer': 'Nobody',
      'license': 'CC0',
      'website': 'https://example.org/far',
    },
    {
      'source': 'valley',
      'name': 'Invented valley survey',
      'producer': 'Țară inventată',
      'license': 'CC BY 4.0',
      'website': 'https://example.org/valley',
    },
    {
      'source': 'world',
      'name': 'Invented world survey',
      'producer': 'Someone',
      'license': 'Open licence',
      'website': null,
    },
  ];

  /// A vector tile with one outline layer whose texts are [surveys].
  static Uint8List coverageTile(List<String> surveys) {
    List<int> part(int field, List<int> bytes) => [
      field << 3 | 2,
      bytes.length,
      ...bytes,
    ];
    return Uint8List.fromList(
      part(3, [
        ...part(1, utf8.encode('coverage')),
        // An outline, which is to be skipped.
        ...part(2, [8, 1, 24, 3]),
        ...part(3, utf8.encode('source')),
        for (final s in surveys) ...part(4, part(1, utf8.encode(s))),
        // The layer's extent, a plain number.
        5 << 3, 0x80, 0x20,
      ]),
    );
  }
}
