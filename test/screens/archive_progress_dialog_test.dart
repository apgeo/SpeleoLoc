import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/settings/archive_progress_dialog.dart';

/// Back during an export or import leaves the progress dialog up, so the
/// page's own pop at the end closes the dialog and not the page under it.
void main() {
  testWidgets('Back does not close the progress dialog', (tester) async {
    final progressKey = GlobalKey<ArchiveProgressDialogState>();
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (context) {
                  pageContext = context;
                  return const Scaffold(body: Text('settings page'));
                },
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    unawaited(
      showDialog<void>(
        context: pageContext,
        barrierDismissible: false,
        builder: (_) => ArchiveProgressDialog(key: progressKey),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    progressKey.currentState!.updateMessage('Merging invented rows');
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(ArchiveProgressDialog), findsOneWidget);
    expect(find.text('Merging invented rows'), findsOneWidget);

    // The work ends: the page closes the dialog, and stays itself.
    Navigator.pop(pageContext);
    await tester.pumpAndSettle();

    expect(find.byType(ArchiveProgressDialog), findsNothing);
    expect(find.text('settings page'), findsOneWidget);
  });
}
