import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:speleoloc/utils/app_logger.dart';

final _log = AppLogger.of('PickedFileCache');

/// Removes the copies the file picker made of picked files in the app cache.
///
/// On Android and iOS the picker hands back a copy of each picked file, not
/// the original, and never removes it; once the import has stored its own
/// copy nothing reads these again, so a large pick would otherwise sit in the
/// cache twice over until the system evicts it. Other platforms hand back the
/// original files and have no such cache (the call is not implemented there).
Future<void> clearPickedFileCopies({TargetPlatform? platform}) async {
  final target = platform ?? defaultTargetPlatform;
  if (kIsWeb ||
      (target != TargetPlatform.android && target != TargetPlatform.iOS)) {
    return;
  }
  try {
    await FilePicker.platform.clearTemporaryFiles();
  } catch (e, st) {
    // Leftover cache files are harmless; a failed clean-up must not turn a
    // finished import into a reported failure.
    _log.fine('Could not clear the file picker cache', e, st);
  }
}
