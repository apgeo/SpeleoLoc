import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/loopback_site.dart';

void main() {
  late LoopbackSite site;
  late Uri page;
  final client = HttpClient();
  final asked = <String>[];

  setUp(() async {
    asked.clear();
    site = LoopbackSite(
      loadAsset: (key) async =>
          key == 'a.wasm' ? ByteData.sublistView(Uint8List(3)) : null,
      route: (request, area, rest) async {
        asked.add('$area:${rest.join('/')}');
        switch (area) {
          case 'asset':
            await site.sendAsset(request, rest.single);
          case 'bytes':
            site.sendBytes(
              request,
              gzip.encode([1, 2, 3]),
              LoopbackSite.typeOf('x.terrain'),
              gzipped: true,
            );
          case 'error':
            throw StateError('invented');
          case 'unreadable':
            throw const FileSystemException('invented');
          case 'announced':
            request.response.contentLength = 5;
            throw StateError('invented');
          case 'half':
            request.response.contentLength = 5;
            request.response.add([1, 2]);
            await request.response.flush();
            throw StateError('invented');
          default:
            site.notFound(request);
        }
      },
      random: Random(1),
    );
    page = await site.start('area/page.html', query: {'q': '1'});
  });
  tearDown(() => site.stop());

  Future<HttpClientResponse> get(String path, {String method = 'GET'}) async {
    final token = page.pathSegments.first;
    final request = await client.openUrl(
      method,
      page.replace(path: '/$token/$path', query: ''),
    );
    return request.close();
  }

  test('the address holds the token, the path and the query', () {
    expect(page.host, '127.0.0.1');
    expect(page.path, matches(RegExp(r'^/[0-9a-f]{32}/area/page\.html$')));
    expect(page.queryParameters, {'q': '1'});
  });

  test('hands on only paths below the token without tricks in them', () async {
    for (final path in [
      'area/%2E%2E/secret',
      'area/.hidden',
      'area/a%2Fb',
      'area',
    ]) {
      expect((await get(path)).statusCode, 404, reason: path);
    }
    final wrong = await client.getUrl(page.replace(path: '/x/area/page.html'));
    expect((await wrong.close()).statusCode, 404);
    expect(asked, isEmpty);

    expect((await get('area/b/c.d')).statusCode, 404);
    expect(asked, ['area:b/c.d']);
  });

  test('sends compressed bytes as such, and HEAD without them', () async {
    final whole = await get('bytes/x');
    expect(
      whole.headers.contentType?.mimeType,
      'application/vnd.quantized-mesh',
    );
    expect(await whole.expand((b) => b).toList(), [1, 2, 3]);

    final head = await get('bytes/x', method: 'HEAD');
    expect(head.statusCode, 200);
    expect(await head.expand((b) => b).toList(), isEmpty);

    expect(
      (await get('asset/a.wasm')).headers.contentType?.mimeType,
      'application/wasm',
    );
    expect((await get('asset/b.wasm')).statusCode, 404);
    expect((await get('bytes/x', method: 'POST')).statusCode, 405);
  });

  test('a request that goes wrong is answered all the same', () async {
    Future<HttpClientResponse> soon(String path) =>
        get(path).timeout(const Duration(seconds: 5));
    for (final area in ['error', 'unreadable', 'announced']) {
      final answer = await soon('$area/x');
      expect(answer.statusCode, 500, reason: area);
      expect(await answer.expand((b) => b).toList(), isEmpty);
    }
    // Too late for that, but the page is not left waiting for the rest.
    final half = await soon('half/x');
    await expectLater(
      half.drain<void>().timeout(const Duration(seconds: 5)),
      throwsA(isA<HttpException>()),
    );
    expect((await soon('asset/a.wasm')).statusCode, 200);
  });

  test('two starts at once open one port, and one stop closes it', () async {
    await site.stop();
    final pages = await Future.wait([
      site.start('area/page.html'),
      site.start('area/other.html'),
    ]);
    expect(pages.first.port, pages.last.port);
    expect(pages.last.path, endsWith('/area/other.html'));
    page = pages.last;
    expect((await get('asset/a.wasm')).statusCode, 200);
    await site.stop();
    await expectLater(get('area/x'), throwsA(isA<SocketException>()));
  });

  test('a stop while the port is being opened closes it', () async {
    await site.stop();
    final starting = site.start('area/page.html');
    await site.stop();
    page = await starting;
    await expectLater(get('area/x'), throwsA(isA<SocketException>()));
  });

  test('can be started again after it was stopped', () async {
    await site.stop();
    await expectLater(get('area/x'), throwsA(isA<SocketException>()));
    page = await site.start('area/page.html');
    expect((await get('asset/a.wasm')).statusCode, 200);
  });
}
