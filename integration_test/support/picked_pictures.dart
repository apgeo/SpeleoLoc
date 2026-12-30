import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Stands in for the system's photo picker, which no flow can tap: it is
/// another app's window. It hands over the invented pictures the runner put
/// beside the app's data (`run_cell.sh --media`) the way the real one does —
/// as fresh copies in the cache, stamped with the moment of copying.
class PickedPictures extends ImagePicker {
  /// Where the runner puts them, inside the app's documents directory.
  static const String directoryName = 'matrix_media';

  @override
  Future<List<XFile>> pickMultipleMedia({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    final docs = await getApplicationDocumentsDirectory();
    final pictures = Directory('${docs.path}/$directoryName');
    if (!pictures.existsSync()) {
      throw StateError('no pictures on the device: run the cell with --media');
    }
    final cache = await getTemporaryDirectory();
    final picked = <XFile>[];
    for (final file in pictures.listSync().whereType<File>()) {
      final folder = await cache.createTemp('picked_');
      final copy = File('${folder.path}/${file.uri.pathSegments.last}');
      await copy.writeAsBytes(await file.readAsBytes());
      picked.add(XFile(copy.path));
    }
    return picked;
  }
}
