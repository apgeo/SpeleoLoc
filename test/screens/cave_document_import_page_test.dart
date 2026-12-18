import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_document_import_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/fake_file_picker.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// Bulk import of documents from a folder of folders: each subfolder is
/// matched to a cave by its name, the user can override or skip, and nothing
/// is attached before Run. All folders, files and caves are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late FakeFilePicker picker;
  late Directory scratch;
  late Directory source;
  late List<Cave> caves;
  bool? result;
  var pops = 0;

  setUp(() {
    result = null;
    pops = 0;
    picker = FakeFilePicker();
    FilePicker.platform = picker;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    scratch = Directory.systemTemp.createTempSync('speleoloc_doc_import_');
    addTearDown(() => scratch.deleteSync(recursive: true));
    for (final d in ['documents', 'temporary', 'source']) {
      Directory('${scratch.path}/$d').createSync();
    }
    source = Directory('${scratch.path}/source');
    mockPathProvider(
      documents: Directory('${scratch.path}/documents'),
      temporary: Directory('${scratch.path}/temporary'),
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  String t(String key) => LocServ.inst.t(key);

  /// A folder under the import root with [files] invented text files.
  void folder(String name, int files) {
    final dir = Directory('${source.path}/$name')..createSync();
    for (var i = 0; i < files; i++) {
      File('${dir.path}/note$i.txt').writeAsStringSync('invented $name $i');
    }
  }

  Future<void> open(WidgetTester tester, {bool cancel = false}) async {
    caves = (await tester.runAsync(() async {
      final repo = container.read(caveRepositoryProvider);
      await repo.addCave('Alpha Cave');
      await repo.addCave('Beta Cave');
      return repo.getCaves();
    }))!;
    picker.directoryPath = cancel ? null : source.path;
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await Navigator.push<bool>(
              context,
              MaterialPageRoute(
                builder: (_) => CaveDocumentImportPage(caves: caves),
              ),
            );
            pops++;
          },
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
  }

  Future<int> storedDocuments(WidgetTester tester) async {
    final docs = await tester.runAsync(
      () => container
          .read(documentationRepositoryProvider)
          .getDocumentationFiles(),
    );
    return docs!.length;
  }

  Finder runButton() =>
      find.widgetWithText(ElevatedButton, t('import_docs_run'));

  bool runEnabled(WidgetTester tester) =>
      tester.widget<ElevatedButton>(runButton()).onPressed != null;

  /// Taps Run and waits, a bounded time, for the summary: each file is
  /// copied through a part file, many real file steps the fake clock does
  /// not drive on its own.
  Future<void> runToSummary(WidgetTester tester) async {
    await tester.tap(runButton());
    final summary = find.text(t('import_docs_summary_title'));
    for (var i = 0; i < 100 && summary.evaluate().isEmpty; i++) {
      await settleWithRealTime(tester, rounds: 1);
    }
    await tester.pumpAndSettle();
  }

  testWidgets('a cancelled folder picker closes the page without a '
      'result', (tester) async {
    folder('Alpha Cave', 1);
    await open(tester, cancel: true);
    expect(picker.getDirectoryPathCalls, 1);
    expect(find.byType(CaveDocumentImportPage), findsNothing);
    expect(pops, 1);
    expect(result, isNull);
  });

  testWidgets('a folder is matched to the cave of that name; the others '
      'wait for the user', (tester) async {
    folder('Alpha Cave', 2);
    folder('Mystery', 1);
    await open(tester);

    expect(find.text('Alpha Cave'), findsWidgets);
    expect(find.text(t('import_docs_match_by_title')), findsOneWidget);
    expect(find.text(t('import_docs_unmatched')), findsOneWidget);
    expect(
      find.text(
        LocServ.inst.plural('import_docs_files_count', 2, {'count': '2'}),
      ),
      findsOneWidget,
    );
    expect(runEnabled(tester), isTrue);
    expect(await storedDocuments(tester), 0);
  });

  testWidgets('with nothing matched Run is off until a cave is chosen, and '
      'the choice is marked as manual', (tester) async {
    folder('Mystery', 1);
    await open(tester);
    expect(runEnabled(tester), isFalse);

    await tester.tap(find.byType(DropdownButtonFormField<Uuid?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta Cave').last);
    await tester.pumpAndSettle();

    expect(find.text(t('import_docs_match_manual')), findsOneWidget);
    expect(runEnabled(tester), isTrue);
  });

  testWidgets('skipping a matched folder takes it out of the import', (
    tester,
  ) async {
    folder('Alpha Cave', 1);
    await open(tester);
    expect(runEnabled(tester), isTrue);

    await tester.tap(find.byType(DropdownButtonFormField<Uuid?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('import_docs_skip_option')).last);
    await tester.pumpAndSettle();

    expect(find.text(t('import_docs_unmatched')), findsOneWidget);
    expect(runEnabled(tester), isFalse);
  });

  testWidgets('folders that all scanned empty offer a rescan, and a row with '
      'no files cannot be assigned', (tester) async {
    folder('Alpha Cave', 0);
    await open(tester);

    expect(find.text(t('import_docs_zero_files_hint')), findsOneWidget);
    expect(runEnabled(tester), isFalse);
    expect(
      tester
          .widget<DropdownButtonFormField<Uuid?>>(
            find.byType(DropdownButtonFormField<Uuid?>),
          )
          .onChanged,
      isNull,
    );

    File('${source.path}/Alpha Cave/late.txt').writeAsStringSync('invented');
    await tester.tap(find.text(t('import_docs_rescan')));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
    expect(find.text(t('import_docs_zero_files_hint')), findsNothing);
    expect(runEnabled(tester), isTrue);
  });

  testWidgets('a root without subfolders says so and offers to pick '
      'again', (tester) async {
    await open(tester);
    expect(find.text(t('import_docs_no_subdirs')), findsOneWidget);
    expect(find.text(t('import_docs_select_dir_button')), findsOneWidget);
    expect(picker.getDirectoryPathCalls, 1);

    await tester.tap(find.text(t('import_docs_select_dir_button')));
    await settleWithRealTime(tester);
    expect(picker.getDirectoryPathCalls, 2);
  });

  testWidgets('Run attaches the files to the chosen cave, shows the '
      'summary and answers true', (tester) async {
    folder('Alpha Cave', 2);
    folder('Mystery', 3);
    await open(tester);

    await runToSummary(tester);

    expect(find.text(t('import_docs_summary_title')), findsOneWidget);
    expect(
      find.text(t('import_docs_summary_imported').replaceAll('{count}', '2')),
      findsOneWidget,
    );
    await tester.tap(find.text(t('ok')));
    await tester.pumpAndSettle();

    expect(find.byType(CaveDocumentImportPage), findsNothing);
    expect(pops, 1);
    expect(result, isTrue);
    expect(await storedDocuments(tester), 2);
    expect(
      Directory('${scratch.path}/temporary/bulk_import').existsSync(),
      isFalse,
      reason: 'the working copies do not outlive the import',
    );
    expect(tester.takeException(), isNull);
    await drainToasts(tester);
  });

  testWidgets('running the same folder again skips what is attached and '
      'answers false', (tester) async {
    folder('Alpha Cave', 2);
    await open(tester);
    await runToSummary(tester);
    await tester.tap(find.text(t('ok')));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    await tester.tap(find.text('open'));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();
    await runToSummary(tester);
    expect(
      find.text(t('import_docs_summary_skipped').replaceAll('{count}', '2')),
      findsOneWidget,
    );
    await tester.tap(find.text(t('ok')));
    await tester.pumpAndSettle();

    expect(result, isFalse);
    expect(await storedDocuments(tester), 2);
    await drainToasts(tester);
  });

  testWidgets('a working folder that cannot be found does not trap the user '
      'on the importing view', (tester) async {
    folder('Alpha Cave', 1);
    await open(tester);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method == 'getTemporaryDirectory') {
          throw PlatformException(code: 'unavailable');
        }
        return '${scratch.path}/documents';
      },
    );

    await tester.tap(runButton());
    await settleWithRealTime(tester, rounds: 10);
    await tester.pumpAndSettle();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(runButton(), findsOneWidget);
    expect(find.text(t('documents_import_failed')), findsOneWidget);
    expect(await storedDocuments(tester), 0);
    await drainToasts(tester);
  });
}
