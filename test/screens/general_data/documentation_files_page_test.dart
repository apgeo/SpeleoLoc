import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/general_data/documentation_files_page.dart';
import 'package:speleoloc/screens/geofeature_documents_page.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/documents_controller.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../../support/invented_beacons.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';

/// The documentation entry page resolves what it lists from the geofeature
/// it was opened for, and says so when that cannot be read instead of
/// spinning for ever.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyCaves caves;
  late Directory docsDir;
  late Uuid cave;
  late Uuid place;
  late Uuid area;

  setUp(() {
    docsDir = Directory.systemTemp.createTempSync('speleoloc_docs_files_');
    mockPathProvider(documents: docsDir);
    addTearDown(() => docsDir.deleteSync(recursive: true));
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveRepositoryProvider.overrideWith(
          (ref) => caves = _FlakyCaves(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  String t(String key) => LocServ.inst.t(key);

  Future<void> seed(WidgetTester tester) async {
    await tester.runAsync(() async {
      (cave, place) = await seedPlace(container, 'Invented cave', 'Hall');
      area = await container
          .read(caveRepositoryProvider)
          .addCaveArea(cave, 'Invented gallery');
    });
  }

  Future<void> open(WidgetTester tester, Widget page) async {
    await pumpScreen(tester, container, page);
    await tester.pumpAndSettle();
  }

  DocumentsSource shown(WidgetTester tester) => tester
      .widget<GeofeatureDocumentsPage>(find.byType(GeofeatureDocumentsPage))
      .source;

  testWidgets('without a filter it lists every document', (tester) async {
    await seed(tester);
    await open(tester, const DocumentationFilesPage());
    expect(shown(tester).isAll, isTrue);
    expect(find.text(t('documentation_files')), findsWidgets);
  });

  testWidgets('for a place it is titled by the place, under its cave', (
    tester,
  ) async {
    await seed(tester);
    await open(tester, DocumentationFilesPage(cavePlaceUuid: place));
    expect(shown(tester).geofeatureTitle, 'Hall');
    expect(shown(tester).parentTitle, 'Invented cave');
    expect(find.text('Invented cave'), findsOneWidget);
  });

  testWidgets('for a cave it is titled by the cave', (tester) async {
    await seed(tester);
    await open(tester, DocumentationFilesPage(caveUuid: cave));
    expect(shown(tester).geofeatureTitle, 'Invented cave');
    expect(shown(tester).geofeatureUuid, cave);
  });

  testWidgets('for an area it is titled by the area', (tester) async {
    await seed(tester);
    await open(tester, DocumentationFilesPage(caveAreaUuid: area));
    expect(shown(tester).geofeatureTitle, 'Invented gallery');
    expect(shown(tester).geofeatureUuid, area);
  });

  testWidgets('a geofeature that is gone still opens, with no title', (
    tester,
  ) async {
    await seed(tester);
    await open(tester, DocumentationFilesPage(caveUuid: Uuid.v7()));
    expect(shown(tester).geofeatureTitle, '');
  });

  testWidgets('a failed lookup says so and retries, instead of '
      'spinning for ever', (tester) async {
    await seed(tester);
    caves.failReads = true;
    await open(tester, DocumentationFilesPage(caveUuid: cave));

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);

    caves.failReads = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();

    expect(find.byType(LoadErrorView), findsNothing);
    expect(shown(tester).geofeatureTitle, 'Invented cave');
  });
}

class _FlakyCaves extends CaveRepository {
  _FlakyCaves(super.db, super.user, super.logger);

  bool failReads = false;

  @override
  Future<Cave?> findById(Uuid id) async {
    if (failReads) throw StateError('invented failure');
    return super.findById(id);
  }
}
