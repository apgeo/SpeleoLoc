import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/geofeature_documents_page.dart';
import 'package:speleoloc/services/documents_controller.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

/// Fails the first [failures] reads, then lists nothing.
class _FlakyDocuments implements IDocumentationRepository {
  _FlakyDocuments(this.failures);

  int failures;
  int reads = 0;

  @override
  Future<List<DocumentationFile>> getDocumentationFiles({
    DocumentationGeofeatureLink? parentLink,
  }) async {
    reads++;
    if (failures > 0) {
      failures--;
      throw StateError('invented read failure');
    }
    return const <DocumentationFile>[];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A documents list that could not be read says so and offers Retry, rather
/// than passing for a place with no documents.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyDocuments documents;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '/invented-docs',
        );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    documents = _FlakyDocuments(1);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        documentationRepositoryProvider.overrideWithValue(documents),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('a failed read shows an error with Retry, which reads again', (
    tester,
  ) async {
    await tester.runAsync(() => setAutoToursDisabled(true));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: GeofeatureDocumentsPage(
            source: DocumentsSource.all(geofeatureTitle: 'All'),
          ),
        ),
      ),
    );
    await settle(tester);

    expect(documents.reads, 1);
    expect(find.text(LocServ.inst.t('documents_load_failed')), findsOneWidget);

    await tester.tap(find.text(LocServ.inst.t('retry')));
    await settle(tester);

    expect(documents.reads, 2);
    expect(find.text(LocServ.inst.t('documents_load_failed')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
