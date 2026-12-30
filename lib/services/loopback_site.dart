import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:logging/logging.dart';

/// Reads one bundled asset by its key, or answers null when the app bundles
/// no asset of that name.
typedef AssetBytesLoader = Future<ByteData?> Function(String key);

/// Answers a request below the site's token: [area] is the first segment of
/// the path, [rest] the others, at least one. What it leaves unanswered must
/// be given [LoopbackSite.notFound].
typedef LoopbackRoute =
    Future<void> Function(HttpRequest request, String area, List<String> rest);

/// A small web site on a loopback port, for a page of the app's own in a
/// WebView.
///
/// Other apps on the device can reach a loopback port too, so every path
/// starts with a random token and anything else is answered 404. Read-only.
class LoopbackSite {
  LoopbackSite({
    required AssetBytesLoader loadAsset,
    required LoopbackRoute route,
    Random? random,
  }) : _loadAsset = loadAsset,
       _route = route,
       _token = _newToken(random ?? Random.secure());

  // Not through AppLogger, which needs Flutter: the terrain page's check
  // serves its page from plain Dart.
  static final _log = Logger('LoopbackSite');

  final AssetBytesLoader _loadAsset;
  final LoopbackRoute _route;
  final String _token;

  /// From the moment its port is being opened: a second start, or a stop,
  /// that did not know of it would leave a server that nobody can close.
  Future<HttpServer>? _server;

  static String _newToken(Random random) => List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  /// Starts serving and returns the address of [path], which is given
  /// without the token. While it serves already, it goes on at its port.
  Future<Uri> start(String path, {Map<String, String>? query}) async {
    final opening = _server ??= _listen();
    final HttpServer server;
    try {
      server = await opening;
    } on SocketException {
      // The next start is to try again.
      if (identical(_server, opening)) _server = null;
      rethrow;
    }
    return Uri(
      scheme: 'http',
      host: server.address.address,
      port: server.port,
      path: '/$_token/$path',
      queryParameters: query,
    );
  }

  Future<HttpServer> _listen() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_answer(request)));
    return server;
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    try {
      await (await server)?.close(force: true);
    } on SocketException {
      // The port was never opened, which whoever started it is told.
    }
  }

  // A segment of a served path: no `..`, no hidden files, nothing a bundled
  // asset key would not contain.
  static final _segment = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.-]*$');

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'json': 'application/json',
    'svg': 'image/svg+xml',
    // Module scripts and workers refuse a script of any other type, and a
    // font or texture without one is not trusted by every WebView.
    'mjs': 'text/javascript; charset=utf-8',
    'wasm': 'application/wasm',
    'woff2': 'font/woff2',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'webp': 'image/webp',
    'glb': 'model/gltf-binary',
    'terrain': 'application/vnd.quantized-mesh',
  };

  /// The content type of a file called [name], or null when it has none here.
  static String? typeOf(String name) =>
      _types[name.substring(name.lastIndexOf('.') + 1)];

  Future<void> _answer(HttpRequest request) async {
    final response = request.response;
    try {
      await _respond(request);
    } catch (e, st) {
      // Whatever it was: left without an answer, the page waits for ever.
      if (e is! SocketException && e is! HttpException) {
        _log.warning('a request could not be answered', e, st);
      }
      try {
        response
          ..statusCode = HttpStatus.internalServerError
          ..contentLength = 0;
      } catch (_) {
        // Part of the answer is out. Closed short of its length, it fails in
        // the page.
      }
    }
    try {
      await response.close();
    } on IOException {
      // The WebView went away mid-answer; there is nobody left to answer.
    }
  }

  Future<void> _respond(HttpRequest request) async {
    final response = request.response;
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      return;
    }
    final segments = request.uri.pathSegments;
    if (segments.length < 3 ||
        segments.first != _token ||
        !segments.skip(1).every(_segment.hasMatch)) {
      notFound(request);
      return;
    }
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    await _route(request, segments[1], segments.sublist(2));
  }

  void notFound(HttpRequest request) =>
      request.response.statusCode = HttpStatus.notFound;

  Future<void> sendFile(HttpRequest request, File file, String type) async {
    final response = request.response;
    if (!await file.exists()) {
      notFound(request);
      return;
    }
    response.headers.set(HttpHeaders.contentTypeHeader, type);
    response.contentLength = await file.length();
    if (request.method == 'GET') await response.addStream(file.openRead());
  }

  Future<void> sendAsset(HttpRequest request, String key) async {
    final data = await _loadAsset(key);
    if (data == null) {
      notFound(request);
      return;
    }
    sendBytes(
      request,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      typeOf(key),
    );
  }

  /// [gzipped] when [data] is compressed that way already.
  void sendBytes(
    HttpRequest request,
    List<int> data,
    String? type, {
    bool gzipped = false,
  }) {
    final response = request.response;
    if (type != null) response.headers.set(HttpHeaders.contentTypeHeader, type);
    if (gzipped) {
      response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
    }
    response.contentLength = data.length;
    if (request.method == 'GET') response.add(data);
  }
}
