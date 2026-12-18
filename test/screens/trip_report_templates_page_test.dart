import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/trip_report_templates_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_report_template_repository.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/fake_file_picker.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The trip report templates: the stored list, adding one from the device,
/// and deleting one with its file.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;
  late FakeFilePicker picker;
  late _Faults faults;

  setUp(() {
    faults = _Faults();
    root = Directory.systemTemp.createTempSync('trip_report_templates_test');
    mockPathProvider(
      documents: Directory(p.join(root.path, 'docs'))..createSync(),
    );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        tripReportTemplateRepositoryProvider.overrideWith(
          (ref) => _UnstableTemplates(
            faults,
            ref.watch(appDatabaseProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    picker = FakeFilePicker();
    FilePicker.platform = picker;
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> open(WidgetTester tester) =>
      pumpScreenWithToasts(tester, container, const TripReportTemplatesPage());

  File storedFile(String name) =>
      File(p.join(root.path, 'docs', 'templates', name));

  /// A template row with its file in the templates folder.
  Future<Uuid> seedTemplate(
    WidgetTester tester,
    String title, {
    String fileName = 'invented.odt',
    int size = 700,
    String format = 'odt',
  }) => run(tester, () async {
    storedFile(fileName)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(List.filled(size, 1));
    return container
        .read(tripReportTemplateRepositoryProvider)
        .insertTripReportTemplate(
          title: title,
          fileName: fileName,
          fileSize: size,
          format: format,
        );
  });

  /// A file on the device the picker will offer.
  String deviceFile(String name, {int size = 300}) {
    final file = File(p.join(root.path, name))
      ..writeAsBytesSync(List.filled(size, 2));
    return file.path;
  }

  Future<void> tapAdd(WidgetTester tester) async {
    await tester.tap(find.byType(FloatingActionButton));
    await settleWithRealTime(tester);
  }

  Future<List<TripReportTemplate>> rows(WidgetTester tester) => run(
    tester,
    () => container
        .read(tripReportTemplateRepositoryProvider)
        .getTripReportTemplates(),
  );

  testWidgets('says so when there is no template', (tester) async {
    await open(tester);

    expect(find.text(LocServ.inst.t('template_none')), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('the add button is named for screen readers', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester);

    expect(
      find.byTooltip(LocServ.inst.t('template_add_title')),
      findsOneWidget,
    );
    expect(
      tester.getSemantics(find.byType(FloatingActionButton)).tooltip,
      LocServ.inst.t('template_add_title'),
    );
    handle.dispose();
  });

  testWidgets('lists the templates by title with their format and size', (
    tester,
  ) async {
    await seedTemplate(
      tester,
      'Zonal report',
      fileName: 'z.docx',
      size: 2048,
      format: 'docx',
    );
    await seedTemplate(tester, 'Annual report', fileName: 'a.odt', size: 700);
    await seedTemplate(
      tester,
      'Big report',
      fileName: 'b.odt',
      size: 3 * 1024 * 1024,
    );

    await open(tester);

    final tiles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map(
          (t) => '${(t.title! as Text).data} | ${(t.subtitle! as Text).data}',
        )
        .toList();
    expect(tiles, [
      'Annual report | ODT · 700 B',
      'Big report | ODT · 3.0 MB',
      'Zonal report | DOCX · 2.0 KB',
    ]);
    expect(find.text(LocServ.inst.t('template_none')), findsNothing);
  });

  testWidgets('a read that fails says so and retries', (tester) async {
    faults.failReads = true;
    await open(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text(LocServ.inst.t('template_none')), findsNothing);

    faults.failReads = false;
    await tester.tap(find.text(LocServ.inst.t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text(LocServ.inst.t('template_none')), findsOneWidget);
  });

  group('adding', () {
    testWidgets('names the template after the file, and stores both', (
      tester,
    ) async {
      picker.filePath = deviceFile('Site visit.odt', size: 1500);
      await open(tester);

      await tapAdd(tester);
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Site visit',
        reason: 'the extension is not part of the suggested name',
      );
      await tester.tap(find.text(LocServ.inst.t('ok')));
      await settleWithRealTime(tester, rounds: 12);

      final stored = await rows(tester);
      expect(stored, hasLength(1));
      expect(stored.single.title, 'Site visit');
      expect(stored.single.format, 'odt');
      expect(stored.single.fileSize, 1500);
      expect(storedFile(stored.single.fileName).existsSync(), isTrue);
      expect(find.text('Site visit'), findsOneWidget);
      expect(find.text('ODT · 1.5 KB'), findsOneWidget);
      expect(find.text(LocServ.inst.t('template_added')), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('keeps the title the user typed', (tester) async {
      picker.filePath = deviceFile('scan.docx');
      await open(tester);

      await tapAdd(tester);
      await tester.enterText(find.byType(TextField), 'Rescue drill');
      await tester.tap(find.text(LocServ.inst.t('ok')));
      await settleWithRealTime(tester, rounds: 12);

      final stored = await rows(tester);
      expect(stored.single.title, 'Rescue drill');
      expect(stored.single.format, 'docx');
      await drainToasts(tester);
    });

    testWidgets('a name taken by a stored file does not overwrite it', (
      tester,
    ) async {
      await seedTemplate(tester, 'First', fileName: 'same.odt', size: 10);
      picker.filePath = deviceFile('same.odt', size: 20);
      await open(tester);

      await tapAdd(tester);
      await tester.enterText(find.byType(TextField), 'Second');
      await tester.tap(find.text(LocServ.inst.t('ok')));
      await settleWithRealTime(tester, rounds: 12);

      final stored = await rows(tester);
      expect(stored.map((t) => t.title), ['First', 'Second']);
      expect(stored.map((t) => t.fileName).toSet(), hasLength(2));
      expect(storedFile('same.odt').lengthSync(), 10);
      await drainToasts(tester);
    });

    testWidgets('a cancelled picker adds nothing', (tester) async {
      picker.filePath = null;
      await open(tester);

      await tapAdd(tester);

      expect(picker.pickFilesCalls, 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(await rows(tester), isEmpty);
    });

    testWidgets('a file that is neither ODT nor DOCX is refused', (
      tester,
    ) async {
      picker.filePath = deviceFile('notes.txt');
      await open(tester);

      await tapAdd(tester);

      expect(
        find.text(LocServ.inst.t('template_unsupported_format')),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(await rows(tester), isEmpty);
      await drainToasts(tester);
    });

    testWidgets('an empty title is refused', (tester) async {
      picker.filePath = deviceFile('blank.odt');
      await open(tester);

      await tapAdd(tester);
      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.text(LocServ.inst.t('ok')));
      await settleWithRealTime(tester, rounds: 12);

      expect(find.text(LocServ.inst.t('title_required')), findsOneWidget);
      expect(await rows(tester), isEmpty);
      expect(
        Directory(p.join(root.path, 'docs', 'templates')).existsSync(),
        isFalse,
        reason: 'nothing was copied',
      );
      await drainToasts(tester);
    });

    testWidgets('cancelling the name adds nothing', (tester) async {
      picker.filePath = deviceFile('later.odt');
      await open(tester);

      await tapAdd(tester);
      await tester.tap(find.text(LocServ.inst.t('cancel')));
      await settleWithRealTime(tester, rounds: 12);

      expect(await rows(tester), isEmpty);
      expect(find.text(LocServ.inst.t('template_none')), findsOneWidget);
    });

    testWidgets('a failed store says so and lists nothing', (tester) async {
      picker.filePath = deviceFile('broken.odt');
      faults.failInserts = true;
      await open(tester);

      await tapAdd(tester);
      await tester.tap(find.text(LocServ.inst.t('ok')));
      await settleWithRealTime(tester, rounds: 12);

      expect(find.text(LocServ.inst.t('template_add_failed')), findsOneWidget);
      expect(find.text(LocServ.inst.t('template_none')), findsOneWidget);
      await drainToasts(tester);
    });
  });

  group('deleting', () {
    Future<void> askToDelete(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.delete).first);
      await tester.pumpAndSettle();
    }

    testWidgets('asks first, naming the template, and cancelling keeps '
        'everything', (tester) async {
      await seedTemplate(tester, 'Annual report');
      await open(tester);

      await askToDelete(tester);
      expect(
        find.text(
          LocServ.inst.t('template_delete_confirm', {'name': 'Annual report'}),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(LocServ.inst.t('cancel')));
      await tester.pumpAndSettle();

      expect(find.text('Annual report'), findsOneWidget);
      expect(await rows(tester), hasLength(1));
      expect(storedFile('invented.odt').existsSync(), isTrue);
    });

    testWidgets('confirming removes the row and its file', (tester) async {
      await seedTemplate(tester, 'Annual report');
      await seedTemplate(tester, 'Other report', fileName: 'other.odt');
      await open(tester);

      await askToDelete(tester);
      await tester.tap(find.text(LocServ.inst.t('yes')));
      await settleWithRealTime(tester, rounds: 12);

      expect(find.text('Annual report'), findsNothing);
      expect(find.text('Other report'), findsOneWidget);
      expect((await rows(tester)).map((t) => t.title), ['Other report']);
      expect(storedFile('invented.odt').existsSync(), isFalse);
      expect(storedFile('other.odt').existsSync(), isTrue);
      expect(find.text(LocServ.inst.t('template_deleted')), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('a failure says so and keeps the file', (tester) async {
      await seedTemplate(tester, 'Annual report');
      faults.failDeletes = true;
      await open(tester);

      await askToDelete(tester);
      await tester.tap(find.text(LocServ.inst.t('yes')));
      await settleWithRealTime(tester, rounds: 12);

      expect(
        find.text(LocServ.inst.t('template_delete_failed')),
        findsOneWidget,
      );
      expect(find.text('Annual report'), findsOneWidget);
      expect(storedFile('invented.odt').existsSync(), isTrue);
      await drainToasts(tester);
    });
  });
}

class _Faults {
  bool failReads = false;
  bool failInserts = false;
  bool failDeletes = false;
}

/// Reads, inserts and deletes fail as they would on a locked database while
/// their flag is set.
class _UnstableTemplates extends TripReportTemplateRepository {
  _UnstableTemplates(this._faults, super.db, super.logger);

  final _Faults _faults;

  @override
  Future<List<TripReportTemplate>> getTripReportTemplates() async {
    if (_faults.failReads) throw StateError('invented failure');
    return super.getTripReportTemplates();
  }

  @override
  Future<Uuid> insertTripReportTemplate({
    required String title,
    required String fileName,
    required int fileSize,
    required String format,
  }) async {
    if (_faults.failInserts) throw StateError('invented failure');
    return super.insertTripReportTemplate(
      title: title,
      fileName: fileName,
      fileSize: fileSize,
      format: format,
    );
  }

  @override
  Future<void> deleteTripReportTemplate(Uuid uuid) async {
    if (_faults.failDeletes) throw StateError('invented failure');
    return super.deleteTripReportTemplate(uuid);
  }
}
