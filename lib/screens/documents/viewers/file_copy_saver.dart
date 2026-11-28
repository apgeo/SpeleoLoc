import 'dart:io';

import 'package:file_picker/file_picker.dart';

/// How offering a copy of a document file ended.
enum FileCopyOutcome { saved, cancelled, tooLarge }

/// Writes a copy of a stored file wherever the caver chooses in the system
/// "save as" dialog.
class FileCopySaver {
  const FileCopySaver({
    bool? pickerWritesBytes,
    this.maxInMemoryBytes = defaultMaxInMemoryBytes,
  }) : _pickerWritesBytes = pickerWritesBytes;

  /// On a phone the file has to pass through memory twice, once in Dart and
  /// once on the platform side; a cave video of a few gigabytes would end the
  /// app instead of being saved.
  static const int defaultMaxInMemoryBytes = 100 * 1024 * 1024;

  /// Whether the dialog writes the bytes itself, as on Android and iOS, where
  /// the pinned file_picker accepts only bytes, not a source path or stream.
  /// Elsewhere it only returns the chosen path.
  final bool? _pickerWritesBytes;

  final int maxInMemoryBytes;

  bool get pickerWritesBytes =>
      _pickerWritesBytes ?? (Platform.isAndroid || Platform.isIOS);

  /// Asks where to put a copy of [source] named [fileName] and writes it
  /// there. Returns the outcome and, when saved, where the copy went.
  Future<(FileCopyOutcome, String?)> save(
    File source, {
    required String fileName,
    String? dialogTitle,
  }) async {
    if (!pickerWritesBytes) {
      final output = await FilePicker.platform.saveFile(
        dialogTitle: dialogTitle,
        fileName: fileName,
      );
      if (output == null) return (FileCopyOutcome.cancelled, null);
      await source.copy(output);
      return (FileCopyOutcome.saved, output);
    }
    if (await source.length() > maxInMemoryBytes) {
      return (FileCopyOutcome.tooLarge, null);
    }
    final output = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: await source.readAsBytes(),
    );
    if (output == null) return (FileCopyOutcome.cancelled, null);
    return (FileCopyOutcome.saved, output);
  }
}
