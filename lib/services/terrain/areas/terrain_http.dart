import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';

/// Fetches files from the ground service. Says who is asking by the app's
/// name and nothing more.
class TerrainHttp {
  TerrainHttp(
    this._client, {
    Future<void> Function(Duration) wait = Future<void>.delayed,
    Duration longestSilence = const Duration(seconds: 30),
  }) : _wait = wait,
       _longestSilence = longestSilence;

  static const String userAgent = 'SpeleoLoc';

  /// How long to wait before each further attempt.
  static const List<Duration> _pauses = [
    Duration(seconds: 1),
    Duration(seconds: 4),
    Duration(seconds: 10),
  ];

  final http.Client _client;
  final Future<void> Function(Duration) _wait;

  /// How long the server may send nothing. Not a limit on the whole file:
  /// on a slow network that would end the same file again and again.
  final Duration _longestSilence;

  /// The file at [uri], or null when the service has none there; empty when
  /// the service has it and there is nothing in it. Tries again when the network or the server fails, but not when the server asks for
  /// a rest. Throws a [TerrainDownloadException].
  Future<Uint8List?> get(Uri uri, DownloadCancel cancel) async {
    for (var attempt = 0; ; attempt++) {
      if (cancel.isCancelled) {
        throw const TerrainDownloadException(TerrainDownloadProblem.cancelled);
      }
      Object failure;
      var problem = TerrainDownloadProblem.offline;
      try {
        final (:status, :body) = await _send(uri, cancel);
        switch (status) {
          case HttpStatus.ok || HttpStatus.noContent:
            return body;
          case HttpStatus.notFound:
            return null;
          case HttpStatus.tooManyRequests:
            throw const TerrainDownloadException(TerrainDownloadProblem.busy);
          case < 500:
            throw TerrainDownloadException(
              TerrainDownloadProblem.service,
              'HTTP $status',
            );
          default:
            failure = 'HTTP $status';
            problem = TerrainDownloadProblem.service;
        }
      } on IOException catch (e) {
        failure = e;
      } on http.ClientException catch (e) {
        failure = e;
      } on TimeoutException catch (e) {
        failure = e;
      }
      if (attempt == _pauses.length) {
        throw TerrainDownloadException(problem, failure);
      }
      await Future.any([_wait(_pauses[attempt]), cancel.whenCancelled]);
    }
  }

  Future<({int status, Uint8List body})> _send(
    Uri uri,
    DownloadCancel cancel,
  ) async {
    final abort = Completer<void>();
    void end() {
      if (!abort.isCompleted) abort.complete();
    }

    unawaited(cancel.whenCancelled.then((_) => end()));
    final request = http.AbortableRequest(
      'GET',
      uri,
      abortTrigger: abort.future,
    )..headers[HttpHeaders.userAgentHeader] = userAgent;
    try {
      final response = await _client.send(request).timeout(_longestSilence);
      final body = await http.ByteStream(
        response.stream.timeout(_longestSilence),
      ).toBytes();
      return (status: response.statusCode, body: body);
    } on TimeoutException {
      end();
      rethrow;
    }
  }
}
