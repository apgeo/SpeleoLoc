import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/area_converter.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Height tiles of the open elevation service, kept in [folder] so that a
/// second run measures the conversion without the network.
class MapterhornTiles {
  MapterhornTiles(this.folder);

  final Directory folder;
  final HttpClient _client = HttpClient()..userAgent = 'SpeleoLoc';
  int bytes = 0;
  int missing = 0;

  Future<Uint8List?> load(SourceTileId id) async {
    final path = '${id.z}/${id.x}/${id.y}.webp';
    final file = File('${folder.path}/$path');
    if (!file.existsSync()) {
      final request = await _client.getUrl(
        Uri.parse('https://tiles.mapterhorn.com/$path'),
      );
      final response = await request.close();
      final body = BytesBuilder(copy: false);
      await response.forEach(body.add);
      if (response.statusCode != 200 && response.statusCode != 404) {
        throw HttpException('$id: HTTP ${response.statusCode}');
      }
      file.parent.createSync(recursive: true);
      // An empty file remembers that the service has no such tile.
      file.writeAsBytesSync(
        response.statusCode == 200 ? body.takeBytes() : const [],
      );
    }
    final data = file.readAsBytesSync();
    bytes += data.length;
    if (data.isNotEmpty) return data;
    missing++;
    return null;
  }

  void close() => _client.close();
}

/// Converts one area and says in one line what it took. [keep] receives
/// every finished tile.
Future<String> measureConversion(
  TerrainAreaPlan plan,
  LoadSourceTile load, {
  void Function(ConvertedTile tile)? keep,
}) async {
  var ground = 0, groundBytes = 0, pictures = 0, pictureBytes = 0;
  final rssBefore = ProcessInfo.currentRss;
  var rssHighest = rssBefore;
  final sampling = Timer.periodic(const Duration(milliseconds: 50), (_) {
    final now = ProcessInfo.currentRss;
    if (now > rssHighest) rssHighest = now;
  });
  final watch = Stopwatch()..start();
  await for (final tile in const AreaConverter().convert(plan, load)) {
    switch (tile) {
      case ConvertedGround():
        ground++;
        groundBytes += tile.data.length;
      case ConvertedPicture():
        pictures++;
        pictureBytes += tile.data.length;
    }
    keep?.call(tile);
  }
  watch.stop();
  sampling.cancel();
  String mb(int bytes) => (bytes / 1e6).toStringAsFixed(2);
  return 'seconds ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(2)}; '
      'source tiles ${plan.sources.length}; '
      'ground $ground tiles ${mb(groundBytes)} MB; '
      'pictures $pictures tiles ${mb(pictureBytes)} MB; '
      'memory ${mb(rssBefore)} MB before, ${mb(rssHighest)} MB at most';
}
