import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/archive_sync_decisions_page.dart';
import 'package:speleoloc/services/sync/archive_sync_decision.dart';
import 'package:speleoloc/services/sync/archive_sync_decisions_service.dart';
import 'package:speleoloc/services/sync/sync_merge_state.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

class _Service implements ArchiveSyncDecisionsService {
  Object? listFailure;
  List<ArchiveSyncDecision> listed = const <ArchiveSyncDecision>[];
  Completer<void>? mergeGate;

  @override
  Future<void> refresh() async {}

  @override
  Future<List<ArchiveSyncDecision>> decisions() async {
    final failure = listFailure;
    if (failure != null) throw failure;
    return listed;
  }

  @override
  Future<void> mergeIntoLocal(ArchiveSyncDecision decision) async =>
      mergeGate?.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The held-records page says when it cannot list them and offers to try
/// again, and closing it while a choice is being carried out is harmless.
void main() {
  late _Service service;
  late GlobalKey<NavigatorState> navigator;

  Future<void> open(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: <Override>[
        archiveSyncDecisionsServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(navigatorKey: navigator, home: const Scaffold()),
      ),
    );
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const ArchiveSyncDecisionsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() => service = _Service());

  testWidgets('a list that cannot be read is reported, with a retry', (
    tester,
  ) async {
    service.listFailure = Exception('invented failure');
    await open(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text('archive_decisions_load_failed'), findsOneWidget);
    expect(find.text('load_failed_message'), findsNothing);

    service.listFailure = null;
    await tester.tap(find.text('retry'));
    await tester.pumpAndSettle();

    expect(find.text('archive_decisions_load_failed'), findsNothing);
    expect(find.text('archive_decisions_none'), findsOneWidget);
  });

  testWidgets('closing the page while a merge runs raises nothing', (
    tester,
  ) async {
    final hall = Uuid.v7();
    service.listed = <ArchiveSyncDecision>[
      ArchiveSyncDecision(
        root: SyncHeldRow(
          table: 'cave_areas',
          uuid: hall,
          group: hall,
          row: const <String, dynamic>{'title': 'Invented hall'},
          collidesWith: Uuid.v7(),
        ),
        waiting: const <SyncHeldRow>[],
        isEdit: false,
        title: 'Invented hall',
        localTitle: 'Invented hall',
      ),
    ];
    service.mergeGate = Completer<void>();
    await open(tester);

    await tester.tap(find.text('archive_decision_merge'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('archive_decision_merge'),
      ),
    );
    await tester.pumpAndSettle();

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    service.mergeGate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(ArchiveSyncDecisionsPage), findsNothing);
  });
}
