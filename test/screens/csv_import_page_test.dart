import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/csv_import_page.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

/// Hands the page whichever file the test queues, when the test says so.
class _QueuedPicker extends FilePicker {
  final _answers = <Completer<FilePickerResult?>>[];

  Completer<FilePickerResult?> get next => _answers.last;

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
  }) {
    final answer = Completer<FilePickerResult?>();
    _answers.add(answer);
    return answer.future;
  }
}

FilePickerResult _result(String path) => FilePickerResult([
  PlatformFile(path: path, name: path.split('/').last, size: 0),
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;
  late Directory dir;
  late _QueuedPicker picker;

  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    await SettingsHelper.saveStringConfig('tour_auto_disabled', 'true');
    dir = Directory.systemTemp.createTempSync('csv_import_page_test');
    picker = _QueuedPicker();
    FilePicker.platform = picker;
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  String csv(String name, String content) {
    final file = File('${dir.path}/$name')..writeAsStringSync(content);
    return file.path;
  }

  /// The page reads the picked file with real I/O, which fake async never
  /// completes by itself.
  Future<void> answerPicker(WidgetTester tester, String path) async {
    picker.next.complete(_result(path));
    await tester.pump(); // the page starts reading the file
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: CSVImportPage(
            title: 'Import',
            columnDefinitions: [
              CSVColumnDefinition(key: 'title', label: 'Title', required: true),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a file answered after the page was left changes nothing', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text(LocServ.inst.t('csv_select_file')));
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await answerPicker(tester, csv('a.csv', 'name,depth\nOne,3\n'));

    expect(tester.takeException(), isNull);
  });
}
