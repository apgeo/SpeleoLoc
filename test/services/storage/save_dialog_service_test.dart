import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/storage/save_dialog_service.dart';

import '../../support/fake_file_picker.dart';

/// A phone's save dialog writes the file itself and answers with a path
/// the app cannot open; a desktop one only picks where the file goes.
void main() {
  late Directory dir;
  late FakeFilePicker picker;
  final bytes = Uint8List.fromList([1, 2, 3]);
  const service = SaveDialogService();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('speleoloc_save_dialog_');
    picker = FakeFilePicker();
    FilePicker.platform = picker;
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('on a phone the bytes go to the dialog and the path it returns is '
      'never written to', () async {
    picker.savePath = '/document/primary:Pictures/map.png';

    final saved = await service.save(
      dialogTitle: 'Save',
      fileName: 'map.png',
      bytes: bytes,
      desktop: false,
    );

    expect(saved, '/document/primary:Pictures/map.png');
    expect(picker.saved.single.fileName, 'map.png');
    expect(picker.saved.single.bytes, bytes);
    expect(Directory('/document').existsSync(), isFalse);
  });

  test('on a desktop the file is written where the dialog points', () async {
    final target = p.join(dir.path, 'map.png');
    picker.savePath = target;

    final saved = await service.save(
      dialogTitle: 'Save',
      fileName: 'map.png',
      bytes: bytes,
      desktop: true,
    );

    expect(saved, target);
    expect(await File(target).readAsBytes(), bytes);
  });

  test('a cancelled dialog saves nothing', () async {
    picker.savePath = null;

    expect(
      await service.save(
        dialogTitle: 'Save',
        fileName: 'map.png',
        bytes: bytes,
        desktop: true,
      ),
      isNull,
    );
    expect(dir.listSync(), isEmpty);
  });
}
