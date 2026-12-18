import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/settings/archive_sync_decision_card.dart';
import 'package:speleoloc/services/sync/archive_sync_decision.dart';
import 'package:speleoloc/services/sync/sync_merge_state.dart';

/// A cave held for its cave index says so, rather than claiming a name
/// clash, and offers no renaming, which would not resolve it.
void main() {
  Future<void> pump(WidgetTester tester, ArchiveSyncDecision decision) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArchiveSyncDecisionCard(
              decision: decision,
              enabled: true,
              onMerge: () {},
              onKeepBoth: () {},
              onDiscard: () {},
            ),
          ),
        ),
      );

  ArchiveSyncDecision cave({String? caveIndex, required bool isEdit}) {
    final uuid = Uuid.v7();
    return ArchiveSyncDecision(
      root: SyncHeldRow(
        table: 'caves',
        uuid: uuid,
        group: uuid,
        collidesWith: Uuid.v7(),
        row: <String, dynamic>{'uuid': uuid.toString(), 'title': 'Invented B'},
      ),
      waiting: const <SyncHeldRow>[],
      isEdit: isEdit,
      title: 'Invented B',
      localTitle: 'Invented A',
      caveIndex: caveIndex,
    );
  }

  testWidgets('a new cave sharing an index names the index clash', (
    tester,
  ) async {
    await pump(tester, cave(caveIndex: '001', isEdit: false));

    expect(find.text('archive_decision_clash_index_new'), findsOneWidget);
    expect(find.text('archive_decision_keep_both'), findsNothing);
    expect(find.text('archive_decision_merge'), findsOneWidget);
    expect(find.text('archive_decision_discard'), findsOneWidget);
  });

  testWidgets('an edit giving a cave a taken index names the index clash', (
    tester,
  ) async {
    await pump(tester, cave(caveIndex: '001', isEdit: true));

    expect(find.text('archive_decision_clash_index_edit'), findsOneWidget);
  });
}
