import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// Saves bytes where the caver picks in the system save dialog.
class SaveDialogService {
  const SaveDialogService();

  /// Asks where to save [bytes] under the suggested [fileName], and returns
  /// where they went, or null when the caver cancelled.
  ///
  /// On a phone the dialog writes the bytes itself and returns a path this
  /// app may not be able to open (on Android the path part of a content
  /// URI), so nothing is written to it. On a desktop the dialog only picks
  /// the path, and the file is written there.
  Future<String?> save({
    required String dialogTitle,
    required String fileName,
    required Uint8List bytes,
    bool? desktop,
  }) async {
    final output = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      bytes: bytes,
    );
    if (output == null) return null;
    if (desktop ?? _isDesktop) {
      await File(output).writeAsBytes(bytes, flush: true);
    }
    return output;
  }

  bool get _isDesktop =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;
}
