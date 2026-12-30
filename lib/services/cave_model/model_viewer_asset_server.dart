import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:speleoloc/services/cave_model/model_viewer_engine.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/loopback_site.dart';

/// Serves the 3D viewer's page, the library it draws with and one survey
/// file to the WebView, on a loopback port, while the viewer screen is open.
///
/// A page opened from a file URL cannot read the survey: CaveView fetches it
/// with XMLHttpRequest, and WKWebView refuses requests from one local file to
/// another. Served over http from 127.0.0.1, page and survey share an origin.
///
/// Only what this screen shows is served, and the server stops with it.
class ModelViewerAssetServer {
  ModelViewerAssetServer({
    required AssetBytesLoader loadAsset,
    required File modelFile,
    required SurveyModelFormat format,
    this.engine = ModelViewerEngine.caveview,
    Random? random,
  }) : _modelFile = modelFile,
       _modelName = 'model.${format.extension}' {
    _site = LoopbackSite(loadAsset: loadAsset, route: _respond, random: random);
  }

  /// The viewer whose page and library are served; only that one's.
  final ModelViewerEngine engine;
  final File _modelFile;
  final String _modelName;
  late final LoopbackSite _site;
  final _media = <String, File>{};

  /// Starts serving and returns the address of the host page: [page] among
  /// the viewer's own (`full.html` is the second viewer's whole interface).
  Future<Uri> start({required String language, String page = 'index.html'}) =>
      _site.start('host/$page', query: {'model': _modelName, 'lang': language});

  /// Serves [file] — a photo shown on a station — and returns its address
  /// relative to the host page. Only files offered here are served.
  String serveMedia(File file) {
    final dot = file.path.lastIndexOf('.');
    final ext = dot < 0 ? '' : file.path.substring(dot + 1).toLowerCase();
    final name = 'm${_media.length}${ext.isEmpty ? '' : '.$ext'}';
    _media[name] = file;
    return '../media/$name';
  }

  Future<void> stop() => _site.stop();

  Future<void> _respond(
    HttpRequest request,
    String area,
    List<String> segments,
  ) async {
    final rest = segments.join('/');
    if (area == 'model' && rest == _modelName) {
      await _site.sendFile(request, _modelFile, ContentType.binary.mimeType);
    } else if (area == 'media' && _media.containsKey(rest)) {
      await _site.sendFile(request, _media[rest]!, _imageType(rest));
    } else if (area == 'host') {
      await _site.sendAsset(request, '${engine.hostDir}/$rest');
    } else if (area == engine.libraryArea) {
      await _site.sendAsset(request, '${engine.libraryDir}/$rest');
    } else {
      _site.notFound(request);
    }
  }

  static String _imageType(String name) =>
      switch (name.substring(name.lastIndexOf('.') + 1)) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        'gif' => 'image/gif',
        _ => 'image/jpeg',
      };
}
