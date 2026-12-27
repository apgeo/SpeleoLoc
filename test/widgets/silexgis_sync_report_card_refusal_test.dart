import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_result.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_runner.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/silexgis_sync_report_card.dart';

import '../support/layout_harness.dart';

/// A refused row is explained in the caver's language when the server named
/// a code this build knows, and in the server's own words when it did not.
void main() {
  useLayoutHarness();

  tearDown(() => LocServ.inst.setLocale('en'));

  Future<void> pump(WidgetTester tester, String code, String detail) async {
    final refusal = SilexgisRefusal(
      entityUuid: Uuid.v7(),
      entityTable: 'cave_places',
      result: SyncRowResult(
        id: 'invented',
        status: SyncRowStatus.rejected,
        code: code,
        detail: detail,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SilexgisSyncReportCard(
              progress: SilexgisSyncProgress(
                phase: SilexgisSyncPhase.completed,
                upload: SilexgisUploadReport(
                  batches: 1,
                  written: 0,
                  refused: 1,
                  refusals: <SilexgisRefusal>[refusal],
                  duplicates: const [],
                  replayed: 0,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a known code is said in Romanian, not in the server\'s '
      'English', (tester) async {
    await tester.runAsync(() => LocServ.inst.setLocale('ro'));
    await pump(tester, 'sync.row_forbidden', 'The account may not write it');

    expect(find.text('Refuzat'), findsOneWidget);
    expect(
      find.textContaining(
        'Acest cont poate vedea elementul, dar nu îl poate modifica.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('may not write it'), findsNothing);
    expect(find.text('sync.row_forbidden'), findsNothing);
  });

  testWidgets('an unknown code shows the code and the server\'s sentence', (
    tester,
  ) async {
    await pump(tester, 'sync.from_a_newer_server', 'Server words');

    expect(find.text('sync.from_a_newer_server'), findsOneWidget);
    expect(find.textContaining('Server words'), findsOneWidget);
  });
}
