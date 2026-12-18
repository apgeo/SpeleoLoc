import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/viewers/documentation_file_viewer.dart';
import 'package:speleoloc/screens/documents/viewers/file_copy_saver.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Answers the "save as" dialog with a path the test chose.
class _SavePicker extends FilePicker {
  _SavePicker(this.answer);

  final String answer;
  String? askedName;
  Uint8List? handedBytes;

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
    handedBytes = bytes;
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

  Future<File> store(WidgetTester tester) async => (await tester.runAsync(
    () => File('${dir.path}/survey.xyz').writeAsBytes([1, 2, 3, 4]),
  ))!;

  Future<void> openAndSave(
    WidgetTester tester,
    File source, {
    FileCopySaver copySaver = const FileCopySaver(),
  }) async {
    await tester.runAsync(() => setAutoToursDisabled(true));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: DocumentationFileViewer(
            file: source,
            copySaver: copySaver,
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
  }

  Future<void> clearToasts(WidgetTester tester) =>
      tester.pumpAndSettle(const Duration(seconds: 6));

  testWidgets('Save asks where to put the copy and writes it there', (
    tester,
  ) async {
    final source = await store(tester);
    final picker = _SavePicker('${dir.path}/copy.xyz');
    FilePicker.platform = picker;
    await openAndSave(
      tester,
      source,
      copySaver: const FileCopySaver(pickerWritesBytes: false),
    );

    expect(picker.askedName, 'survey.xyz');
    // The copy is written from the file, never held in memory whole.
    expect(picker.handedBytes, isNull);
    final copy = File('${dir.path}/copy.xyz');
    expect(copy.existsSync(), isTrue);
    expect(copy.readAsBytesSync(), [1, 2, 3, 4]);
    await clearToasts(tester);
  });

  testWidgets('on a phone the dialog is handed the bytes of a small file', (
    tester,
  ) async {
    final source = await store(tester);
    final picker = _SavePicker('content://invented/copy.xyz');
    FilePicker.platform = picker;
    await openAndSave(
      tester,
      source,
      copySaver: const FileCopySaver(pickerWritesBytes: true),
    );

    expect(picker.askedName, 'survey.xyz');
    expect(picker.handedBytes, [1, 2, 3, 4]);
    await clearToasts(tester);
  });

  testWidgets('on a phone a file over the limit is refused with a message', (
    tester,
  ) async {
    final source = await store(tester);
    final picker = _SavePicker('content://invented/copy.xyz');
    FilePicker.platform = picker;
    await openAndSave(
      tester,
      source,
      copySaver: const FileCopySaver(
        pickerWritesBytes: true,
        maxInMemoryBytes: 3,
      ),
    );

    expect(picker.askedName, isNull);
    expect(
      find.text(LocServ.inst.t('document_copy_too_large', {'limit': '0'})),
      findsOne,
    );
    await clearToasts(tester);
  });
}
