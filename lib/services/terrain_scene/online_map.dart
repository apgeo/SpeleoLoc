import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:speleoloc/services/map/tile_disk_cache.dart'
    show looksLikeImageBytes;
import 'package:speleoloc/services/map/tile_failure_monitor.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';

/// One of the surface map's online maps, laid over the 3D ground.
///
/// Fetched here and not by the page, which may reach nothing outside the
/// phone. Nothing of it is kept: the terms of these maps are for looking at
/// them online, so without a network there is no such map.
class OnlineMap implements TerrainMapSource {
  OnlineMap(
    this.source, {
    required http.Client client,
    required void Function() onUnreachable,
    TileFailureMonitor? failures,
    Duration timeout = const Duration(seconds: 10),
  }) : _client = client,
       _onUnreachable = onUnreachable,
       _failures = failures ?? TileFailureMonitor(),
       _timeout = timeout;

  /// Some tile servers answer only an app that says which one it is.
  static const String userAgent = 'SpeleoLoc (ro.speosilex.speleoloc)';

  static final _log = Logger('OnlineMap');

  final TileLayerSource source;
  final http.Client _client;
  final TileFailureMonitor _failures;
  final Duration _timeout;

  /// Called once, when the map can no longer be fetched. It gives no picture
  /// from then on; to try again takes a new one.
  final void Function() _onUnreachable;
  bool _gaveUp = false;

  @override
  int get maximumLevel => source.maxNativeZoom;

  /// All of web mercator.
  @override
  GeoBounds get bounds => (west: -180, south: -85, east: 180, north: 85);

  @override
  String get credit => source.attribution;

  @override
  Future<Uint8List?> tile(SourceTileId id) async {
    // At once: the 3D view counts itself complete only when every picture it
    // asked for has been answered.
    if (_gaveUp) return null;
    try {
      final response = await _client
          .get(_address(id), headers: {HttpHeaders.userAgentHeader: userAgent})
          .timeout(_timeout);
      // A Wi-Fi that wants a login answers everything with its own page.
      if (response.statusCode == HttpStatus.ok &&
          looksLikeImageBytes(response.bodyBytes)) {
        _failures.reset();
        return response.bodyBytes;
      }
      // No such tile there, which says nothing of the network.
      if (response.statusCode == HttpStatus.notFound ||
          response.statusCode == HttpStatus.noContent) {
        return null;
      }
      _failed('HTTP ${response.statusCode}');
    } on IOException catch (e) {
      _failed(e);
    } on http.ClientException catch (e) {
      _failed(e);
    } on TimeoutException catch (e) {
      _failed(e);
    }
    return null;
  }

  void _failed(Object why) {
    // Without the address, which says what the caver looks at.
    _log.fine('a picture of ${source.id} did not come: ${why.runtimeType}');
    if (_gaveUp || !_failures.record()) return;
    _gaveUp = true;
    _onUnreachable();
  }

  Uri _address(SourceTileId id) {
    final hosts = source.subdomains;
    return Uri.parse(
      source.urlTemplate
          .replaceAll(
            '{s}',
            hosts.isEmpty ? '' : hosts[(id.x + id.y) % hosts.length],
          )
          .replaceAll('{z}', '${id.z}')
          .replaceAll('{x}', '${id.x}')
          .replaceAll('{y}', '${id.y}'),
    );
  }
}
