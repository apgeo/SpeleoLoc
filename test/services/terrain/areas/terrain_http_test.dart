import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:speleoloc/services/map/tile_http_client.dart';
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';

/// The app's own client against a server on this machine that behaves as
/// badly as a mobile network does.
void main() {
  const silence = Duration(milliseconds: 600);
  final file = Uint8List.fromList(List.generate(4000, (i) => i % 251));

  late HttpServer server;
  late http.Client client;
  late TerrainHttp terrain;
  late Uri uri;

  /// Answers the request of the given number, counted from 1.
  late Future<void> Function(int number, HttpResponse response) answer;
  var requests = 0;

  setUp(() async {
    requests = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(answer(++requests, request.response)));
    uri = Uri.parse('http://127.0.0.1:${server.port}/12/1/1.webp');
    client = TileHttpClient(Future.value(SecurityContext()));
    terrain = TerrainHttp(client, wait: (_) async {}, longestSilence: silence);
  });
  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  Matcher fails(TerrainDownloadProblem problem) => throwsA(
    isA<TerrainDownloadException>().having(
      (e) => e.problem,
      'problem',
      problem,
    ),
  );

  /// Sends the first [length] bytes of [file] as the start of the whole.
  Future<Socket> begin(HttpResponse response, int length) async {
    response
      ..contentLength = file.length
      ..bufferOutput = false;
    final socket = await response.detachSocket();
    socket.add(Uint8List.sublistView(file, 0, length));
    await socket.flush();
    return socket;
  }

  test('a file that trickles in takes as long as it needs', () async {
    answer = (_, response) async {
      final socket = await begin(response, 400);
      for (var at = 400; at < file.length; at += 400) {
        await Future<void>.delayed(silence ~/ 4);
        socket.add(Uint8List.sublistView(file, at, at + 400));
        await socket.flush();
      }
      await socket.close();
    };
    final watch = Stopwatch()..start();
    expect(await terrain.get(uri, DownloadCancel()), file);
    expect(watch.elapsed, greaterThan(silence * 2));
    expect(requests, 1);
  });

  test('one that stops coming is hung up on and asked for again', () async {
    final hungUp = Completer<void>();
    answer = (number, response) async {
      if (number > 1) {
        response.add(file);
        return response.close();
      }
      final socket = await begin(response, 400);
      socket.listen((_) {}, onDone: hungUp.complete, onError: (_) {});
    };
    expect(await terrain.get(uri, DownloadCancel()), file);
    expect(requests, 2);
    await hungUp.future.timeout(silence);
  });

  test('a server that never answers is given up', () async {
    var hungUp = 0;
    answer = (_, response) async {
      final socket = await response.detachSocket(writeHeaders: false);
      socket.listen((_) {}, onDone: () => hungUp++, onError: (_) {});
    };
    await expectLater(
      terrain.get(uri, DownloadCancel()),
      fails(TerrainDownloadProblem.offline),
    );
    expect(requests, 4);
    await Future<void>.delayed(silence);
    expect(hungUp, 4);
  });

  test('a file cut off midway is asked for again, not handed on', () async {
    answer = (number, response) async {
      if (number > 1) {
        response.add(file);
        return response.close();
      }
      (await begin(response, 400)).destroy();
    };
    expect(await terrain.get(uri, DownloadCancel()), file);
    expect(requests, 2);
  });

  test('cancelling hangs up midway, and asks for nothing more', () async {
    final cancel = DownloadCancel();
    final hungUp = Completer<void>();
    answer = (_, response) async {
      final socket = await begin(response, 400);
      socket.listen((_) {}, onDone: hungUp.complete, onError: (_) {});
      cancel.cancel();
    };
    final watch = Stopwatch()..start();
    await expectLater(
      terrain.get(uri, cancel),
      fails(TerrainDownloadProblem.cancelled),
    );
    expect(watch.elapsed, lessThan(silence));
    await hungUp.future.timeout(silence);
    expect(requests, 1);
  });

  test('a client that does not heed cancelling ends all the same', () async {
    final cancel = DownloadCancel();
    final deaf = TerrainHttp(
      MockClient((_) {
        cancel.cancel();
        return Completer<http.Response>().future;
      }),
      wait: (_) async {},
      longestSilence: const Duration(milliseconds: 50),
    );
    await expectLater(
      deaf.get(uri, cancel),
      fails(TerrainDownloadProblem.cancelled),
    );
  });

  test('told to stay on its host, it does not follow to another', () async {
    final elsewhere = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => elsewhere.close(force: true));
    var reached = 0;
    elsewhere.listen((request) {
      reached++;
      request.response.add(file);
      unawaited(request.response.close());
    });
    answer = (_, response) async {
      response
        ..statusCode = HttpStatus.found
        ..headers.set('location', 'http://localhost:${elsewhere.port}/x');
      await response.close();
    };
    final staying = TerrainHttp(client, wait: (_) async {}, stayOnHost: true);
    await expectLater(
      staying.fetch(uri, DownloadCancel()),
      fails(TerrainDownloadProblem.service),
    );
    expect(reached, 0);
  });

  group('a server that asks for a rest', () {
    test('holds up nobody but itself', () async {
      final rest = Completer<void>();
      final asked = <String>[];
      final patient = TerrainHttp(
        MockClient((request) async {
          asked.add(request.url.host);
          return request.url.host == 'busy.example' && !rest.isCompleted
              ? http.Response('', 429, headers: {'retry-after': '60'})
              : http.Response('ground', 200);
        }),
        wait: (_) => rest.future,
        patience: const Duration(minutes: 3),
      );
      final busy = Uri.parse('https://busy.example/a');
      final waiting = patient.get(busy, DownloadCancel());
      await pumpEventQueue();
      expect(
        await patient
            .get(Uri.parse('https://other.example/a'), DownloadCancel())
            .timeout(silence),
        isNotNull,
      );
      final second = patient.get(busy, DownloadCancel());
      await pumpEventQueue();
      expect(asked, ['busy.example', 'other.example']);
      rest.complete();
      expect(await waiting, isNotNull);
      expect(await second, isNotNull);
    });
  });

  test('told to ask once, it takes the first failure for the answer', () async {
    var asked = 0;
    late int status;
    final once = TerrainHttp(
      MockClient((_) async {
        asked++;
        if (status == 0) throw http.ClientException('no route to host');
        return http.Response('', status, headers: {'retry-after': '5'});
      }),
      wait: (_) async {},
      patience: const Duration(minutes: 3),
    );
    for (final (answer, problem) in [
      (0, TerrainDownloadProblem.offline),
      (500, TerrainDownloadProblem.service),
      (503, TerrainDownloadProblem.service),
      (429, TerrainDownloadProblem.busy),
    ]) {
      status = answer;
      asked = 0;
      await expectLater(
        once.fetch(uri, DownloadCancel(), once: true),
        fails(problem),
      );
      expect(asked, 1, reason: '$answer');
    }
  });
}
