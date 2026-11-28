import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// A [FilePicker] that answers at once with what the test set, and counts
/// how often it was asked. Install it with `FilePicker.platform = picker`.
class FakeFilePicker extends FilePicker {
  /// The path [pickFiles] hands back; null stands for a cancelled dialog.
  String? filePath;

  /// The folder [getDirectoryPath] hands back; null stands for a cancel.
  String? directoryPath;

  /// The path [saveFile] hands back; null stands for a cancelled dialog.
  String? savePath;

  /// The bytes and suggested name of every [saveFile] call, in order.
  final List<({String? fileName, Uint8List? bytes})> saved = [];

  int pickFilesCalls = 0;
  int getDirectoryPathCalls = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool? allowCompression,
    int? compressionQuality,
    bool allowMultiple = false,
    bool? withData,
    bool? withReadStream,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    pickFilesCalls++;
    final path = filePath;
    if (path == null) return null;
    return FilePickerResult([
      PlatformFile(path: path, name: path.split('/').last, size: 0),
    ]);
  }

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    getDirectoryPathCalls++;
    return directoryPath;
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    saved.add((fileName: fileName, bytes: bytes));
    return savePath;
  }
}
