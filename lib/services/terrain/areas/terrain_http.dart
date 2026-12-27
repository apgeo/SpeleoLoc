import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/utils/clock.dart';

/// A file as it arrived.
typedef TerrainAnswer = ({
  Uint8List body,

  /// What the server says the body is packed with, in lower case. The
  /// platform's client may have unpacked it by then without a word.
  String? encoding,
  String? contentType,
});

/// Fetches files from a source of ground. Says who is asking by the app's
/// name and nothing more.
class TerrainHttp {
  /// With [patience] a server that asks for a rest is given one, by all
  /// requests to it, and then asked again, until one file has waited that
  /// long. With none the first such answer ends the download.
  ///
  /// With [stayOnHost] a redirect is a failure, so that no other site than the
  /// one named to the caver is ever asked.
  TerrainHttp(
    this._client, {
    Future<void> Function(Duration) wait = Future<void>.delayed,
    Duration longestSilence = const Duration(seconds: 30),
    Duration? patience,
    bool stayOnHost = false,
    Clock clock = const SystemClock(),
  }) : _wait = wait,
       _longestSilence = longestSilence,
       _patience = patience,
       _stayOnHost = stayOnHost,
       _clock = clock;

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
  final Duration? _patience;
  final bool _stayOnHost;
  final Clock _clock;

  /// The rest each server asked for, while it lasts, by its address. One that
  /// is busy says nothing of the others.
  final Map<String, Future<void>> _rests = {};

  /// The file at [uri], or null when the service has none there; empty when
  /// the service has it and there is nothing in it. Tries again when the network or the server fails, but not when the server asks for
  /// a rest. Throws a [TerrainDownloadException].
  Future<Uint8List?> get(Uri uri, DownloadCancel cancel) async =>
      (await fetch(uri, cancel))?.body;

  /// [get], with what the server says about the file. One larger than
  /// [mostBytes] is not taken for what it should be. With [once] the server is asked a single time,
  /// for a caver who waits for the answer.
  Future<TerrainAnswer?> fetch(
    Uri uri,
    DownloadCancel cancel, {
    int? mostBytes,
    bool once = false,
  }) async {
    var rested = Duration.zero;
    for (var attempt = 0; ; attempt++) {
      while (!cancel.isCancelled) {
        final rest = _rests[uri.authority];
        if (rest == null) break;
        await Future.any([rest, cancel.whenCancelled]);
      }
      if (cancel.isCancelled) {
        throw const TerrainDownloadException(TerrainDownloadProblem.cancelled);
      }
      Object failure;
      var problem = TerrainDownloadProblem.offline;
      try {
        final (:status, :headers, :body) = await _send(uri, cancel, mostBytes);
        switch (status) {
          case HttpStatus.ok || HttpStatus.noContent:
            return (
              body: body,
              encoding: headers['content-encoding']?.trim().toLowerCase(),
              contentType: headers['content-type']?.toLowerCase(),
            );
          case HttpStatus.notFound:
            return null;
          case HttpStatus.tooManyRequests || HttpStatus.serviceUnavailable
              when _patience != null && !once:
            final rest = _askedFor(headers) ?? _pauses.last;
            rested += rest;
            if (rested > _patience) {
              throw const TerrainDownloadException(TerrainDownloadProblem.busy);
            }
            _restFor(uri.authority, rest);
            // It answered, so this is none of the attempts at reaching it.
            attempt--;
            continue;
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
      if (once || attempt == _pauses.length) {
        throw TerrainDownloadException(problem, failure);
      }
      await Future.any([_wait(_pauses[attempt]), cancel.whenCancelled]);
    }
  }

  /// The requests under way when the server first asked for a rest are
  /// refused as well. They share the one that has begun.
  void _restFor(String server, Duration rest) {
    _rests[server] ??= _wait(rest).whenComplete(() {
      // Without a value: a future given back would be waited for.
      _rests.remove(server);
    });
  }

  /// How long the server says to wait: a number of seconds or a date. Never
  /// nothing, which would have it asked again without end.
  Duration? _askedFor(Map<String, String> headers) {
    final text = headers['retry-after']?.trim();
    if (text == null) return null;
    Duration? rest;
    if (int.tryParse(text) case final seconds?) {
      rest = Duration(seconds: seconds.clamp(0, 1 << 30));
    } else {
      try {
        rest = HttpDate.parse(text).difference(_clock.now());
      } on HttpException {
        return null;
      }
    }
    return rest < _pauses.first ? _pauses.first : rest;
  }

  Future<({int status, Map<String, String> headers, Uint8List body})> _send(
    Uri uri,
    DownloadCancel cancel,
    int? mostBytes,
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
    if (_stayOnHost) request.followRedirects = false;
    try {
      final response = await _client.send(request).timeout(_longestSilence);
      final body = BytesBuilder(copy: false);
      await for (final part in response.stream.timeout(_longestSilence)) {
        body.add(part);
        if (mostBytes != null && body.length > mostBytes) {
          end();
          throw const TerrainDownloadException(
            TerrainDownloadProblem.service,
            'the file is too large',
          );
        }
      }
      return (
        status: response.statusCode,
        headers: response.headers,
        body: body.takeBytes(),
      );
    } on TimeoutException {
      end();
      rethrow;
    }
  }
}
