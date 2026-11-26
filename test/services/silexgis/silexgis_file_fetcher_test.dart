import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_fetcher.dart';

/// A signed file address carries its own token, which is the whole credential
/// for that file, so it is held to the same rule as the API itself.
void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('silexgis_fetch_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('opens nothing over plain http to another machine', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      return http.Response('bytes', 200);
    });
    final fetcher = SilexgisFileFetcher(
      baseUri: Uri.parse('http://club.example.org'),
      client: client,
    );

    await expectLater(
      fetcher.fetch(
        '/api/v1/sync/files/content?token=signed',
        File('${dir.path}/photo.jpg'),
      ),
      throwsA(isA<SilexgisInsecureAddressException>()),
    );
    expect(requested, isEmpty);
  });

  test('opens nothing at an absolute http address the server hands back, '
      'even from an https installation', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      return http.Response('bytes', 200);
    });
    final fetcher = SilexgisFileFetcher(
      baseUri: Uri.parse('https://club.example.org'),
      client: client,
    );

    await expectLater(
      fetcher.fetch(
        'http://club.example.org/content?token=signed',
        File('${dir.path}/photo.jpg'),
      ),
      throwsA(isA<SilexgisInsecureAddressException>()),
    );
    expect(requested, isEmpty);
  });

  test('opens nothing at another host than the installation\'s', () async {
    // The address carries the whole credential for the file, so a server that
    // names someone else's host would hand it over.
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      return http.Response('bytes', 200);
    });
    final fetcher = SilexgisFileFetcher(
      baseUri: Uri.parse('https://club.example.org'),
      client: client,
    );

    await expectLater(
      fetcher.fetch(
        'https://elsewhere.example.net/content?token=signed',
        File('${dir.path}/photo.jpg'),
      ),
      throwsA(isA<SilexgisTransportException>()),
    );
    expect(requested, isEmpty);
  });

  test('follows an absolute address on the installation\'s own host', () async {
    final requested = <Uri>[];
    final client = MockClient((request) async {
      requested.add(request.url);
      return http.Response('bytes', 200);
    });
    final fetcher = SilexgisFileFetcher(
      baseUri: Uri.parse('https://club.example.org/prefix'),
      client: client,
    );

    await fetcher.fetch(
      'https://CLUB.example.org/content?token=signed',
      File('${dir.path}/photo.jpg'),
    );

    expect(requested.single.path, '/content');
  });

  group('resuming into what is already here', () {
    final whole = utf8.encode('invented bytes of a whole file');
    final hash = sha256.convert(whole).toString();
    const address = '/api/v1/files/f-1/content?token=signed';

    /// Answers each request with the next of [answers], and records the
    /// `Range` each one asked for.
    ({SilexgisFileFetcher fetcher, List<String?> ranges}) serving(
      List<http.Response> answers,
    ) {
      final ranges = <String?>[];
      final client = MockClient((request) async {
        ranges.add(request.headers['Range']);
        return answers.removeAt(0);
      });
      return (
        fetcher: SilexgisFileFetcher(
          baseUri: Uri.parse('https://club.example.org'),
          client: client,
        ),
        ranges: ranges,
      );
    }

    Future<File> holding(List<int> bytes) async {
      final file = File('${dir.path}/photo.jpg.part');
      await file.writeAsBytes(bytes);
      return file;
    }

    test('a 416 for all of it keeps the file as it is', () async {
      final target = await holding(whole);
      final run = serving(<http.Response>[
        http.Response(
          '',
          416,
          headers: <String, String>{
            'content-range': 'bytes */${whole.length}',
            'content-type': 'application/problem+json',
          },
        ),
      ]);

      final fetched = await run.fetcher.fetch(address, target);

      expect(run.ranges, <String?>['bytes=${whole.length}-']);
      expect(fetched.length, whole.length);
      expect(fetched.sha256, hash);
      expect(fetched.announcedLength, whole.length);
      // The refusal's own type says nothing of the file's.
      expect(fetched.contentType, isNull);
    });

    test('a 416 for another length starts the file again', () async {
      final target = await holding(utf8.encode('stale bytes of an older one'));
      final run = serving(<http.Response>[
        http.Response(
          '',
          416,
          headers: <String, String>{'content-range': 'bytes */5'},
        ),
        http.Response.bytes(
          whole,
          200,
          headers: <String, String>{'content-type': 'image/jpeg'},
        ),
      ]);

      final fetched = await run.fetcher.fetch(address, target);

      expect(run.ranges, <String?>['bytes=27-', null]);
      expect(await target.readAsBytes(), whole);
      expect(fetched.sha256, hash);
      expect(fetched.contentType, 'image/jpeg');
    });

    test('a 206 from another offset is not spliced on', () async {
      final target = await holding(whole.sublist(0, 10));
      final run = serving(<http.Response>[
        http.Response.bytes(
          whole.sublist(4),
          206,
          headers: <String, String>{
            'content-range': 'bytes 4-${whole.length - 1}/${whole.length}',
          },
        ),
        http.Response.bytes(whole, 200),
      ]);

      final fetched = await run.fetcher.fetch(address, target);

      expect(run.ranges, <String?>['bytes=10-', null]);
      expect(await target.readAsBytes(), whole);
      expect(fetched.sha256, hash);
    });

    test('a 200 to a range request replaces what was here', () async {
      final target = await holding(whole.sublist(0, 10));
      final run = serving(<http.Response>[http.Response.bytes(whole, 200)]);

      final fetched = await run.fetcher.fetch(address, target);

      expect(run.ranges, <String?>['bytes=10-']);
      expect(await target.readAsBytes(), whole);
      expect(fetched.length, whole.length);
      expect(fetched.sha256, hash);
    });

    test('a 206 from where the file stops is appended', () async {
      final target = await holding(whole.sublist(0, 10));
      final run = serving(<http.Response>[
        http.Response.bytes(
          whole.sublist(10),
          206,
          headers: <String, String>{
            'content-range': 'bytes 10-${whole.length - 1}/${whole.length}',
          },
        ),
      ]);

      final fetched = await run.fetcher.fetch(address, target);

      expect(await target.readAsBytes(), whole);
      expect(fetched.announcedLength, whole.length);
    });
  });
}
