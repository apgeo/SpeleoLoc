import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/dialogs/confirm_with_export_dialog.dart';
import 'package:speleoloc/utils/localization.dart';

/// "Export a copy first" runs the export and comes back to the same
/// question; only Yes and Cancel answer it.
void main() {
  Object? answer = 'unanswered';
  late int exports;
  Completer<void>? exportRunning;

  Future<void> open(WidgetTester tester) async {
    answer = 'unanswered';
    exports = 0;
    exportRunning = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                answer = await showDialog<bool>(
                  context: context,
                  builder: (_) => ConfirmWithExportDialog(
                    text: 'Replace everything?',
                    exportCopy: () async {
                      exports++;
                      await exportRunning?.future;
                    },
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final exportButton = find.text(LocServ.inst.t('export_copy_first'));

  testWidgets('exporting keeps the question open and unanswered', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(exportButton);
    await tester.pumpAndSettle();

    expect(exports, 1);
    expect(find.text('Replace everything?'), findsOneWidget);
    expect(answer, 'unanswered');
  });

  testWidgets('the button is off while an export runs', (tester) async {
    await open(tester);
    exportRunning = Completer<void>();

    await tester.tap(exportButton);
    await tester.pump();
    await tester.tap(exportButton, warnIfMissed: false);
    await tester.pump();
    expect(exports, 1);

    exportRunning!.complete();
    await tester.pumpAndSettle();
    await tester.tap(exportButton);
    await tester.pumpAndSettle();
    expect(exports, 2);
  });

  testWidgets('Yes answers true and Cancel answers false', (tester) async {
    await open(tester);
    await tester.tap(find.text(LocServ.inst.t('yes')));
    await tester.pumpAndSettle();
    expect(answer, isTrue);

    await open(tester);
    await tester.tap(find.text(LocServ.inst.t('cancel')));
    await tester.pumpAndSettle();
    expect(answer, isFalse);
  });

  testWidgets('the three buttons stay reachable on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester);

    expect(tester.takeException(), isNull);
    for (final key in ['export_copy_first', 'cancel', 'yes']) {
      final button = find.ancestor(
        of: find.text(LocServ.inst.t(key)),
        matching: find.byType(TextButton),
      );
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    }
  });
}
