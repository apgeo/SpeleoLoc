import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/viewers/documentation_file_viewer.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

/// Answers the "save as" dialog with a path the test chose.
class _SavePicker extends FilePicker {
  _SavePicker(this.answer);

  final String answer;
  String? askedName;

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
    askedName = fileName;
    return answer;
  }
}

/// A file the viewer cannot show offers to save a copy where the caver
/// chooses, not into the app's temporary folder.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppDatabase db;
  late ProviderContainer container;

  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('speleoloc_viewer_save_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  testWidgets('Save asks where to put the copy and writes it there', (
    tester,
  ) async {
    final source = (await tester.runAsync(
      () => File('${dir.path}/survey.xyz').writeAsBytes([1, 2, 3, 4]),
    ))!;
    final picker = _SavePicker('${dir.path}/copy.xyz');
    FilePicker.platform = picker;
    await tester.runAsync(() => setAutoToursDisabled(true));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: DocumentationFileViewer(
            file: source,
            doc: DocumentationFile(
              uuid: Uuid.v7(),
              title: 'Invented export',
              fileName: 'documentation_files/survey.xyz',
              fileSize: 4,
              fileType: 'other',
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text(LocServ.inst.t('save')));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(picker.askedName, 'survey.xyz');
    final copy = File('${dir.path}/copy.xyz');
    expect(copy.existsSync(), isTrue);
    expect(copy.readAsBytesSync(), [1, 2, 3, 4]);
  });
}
