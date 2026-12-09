import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// What a save wrote: how many files, and where when there is one place
/// to name.
class FilesSaveOutcome {
  final int count;
  final String? location;

  const FilesSaveOutcome({required this.count, this.location});
}

/// Saves files the app built in memory wherever the caver picks.
///
/// Android and iOS let the app write only where the system save dialog
/// grants it, and that dialog writes the bytes itself; a folder in the
/// app's own storage would be out of the caver's reach. Desktop dialogs
/// only pick a path, which this then writes.
class GeneratedFilesExportService {
  final bool? _savesThroughDialog;

  /// [savesThroughDialog] defaults to whether this is a phone platform.
  const GeneratedFilesExportService({bool? savesThroughDialog})
    : _savesThroughDialog = savesThroughDialog;

  bool get savesThroughDialog =>
      _savesThroughDialog ?? (Platform.isAndroid || Platform.isIOS);

  /// Saves one file through the save dialog. Returns null when cancelled.
  Future<FilesSaveOutcome?> saveOne(
    String name,
    Uint8List bytes, {
    required String dialogTitle,
  }) async {
    final output = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: name,
      bytes: bytes,
    );
    if (output == null) return null;
    if (!savesThroughDialog) await File(output).writeAsBytes(bytes);
    return FilesSaveOutcome(count: 1, location: output);
  }

  /// Saves every entry of [files] (name to bytes). On phones each file gets
  /// its own save dialog and cancelling one stops the rest; on desktop one
  /// folder is chosen for all of them. Returns null when nothing was saved.
  Future<FilesSaveOutcome?> saveMany(
    Map<String, Uint8List> files, {
    required String saveDialogTitle,
    required String folderDialogTitle,
  }) async {
    if (savesThroughDialog) {
      var saved = 0;
      for (final f in files.entries) {
        final output = await FilePicker.platform.saveFile(
          dialogTitle: saveDialogTitle,
          fileName: f.key,
          bytes: f.value,
        );
        if (output == null) break;
        saved++;
      }
      return saved == 0 ? null : FilesSaveOutcome(count: saved);
    }

    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: folderDialogTitle,
    );
    if (dir == null) return null;
    for (final f in files.entries) {
      await File('$dir${Platform.pathSeparator}${f.key}').writeAsBytes(f.value);
    }
    return FilesSaveOutcome(count: files.length, location: dir);
  }
}
