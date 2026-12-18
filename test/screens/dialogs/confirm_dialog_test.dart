import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/dialogs/confirm_dialog.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/layout_harness.dart';

/// The plain yes/cancel question: it shows the text it was given and
/// answers true only for yes. Dismissing it by tapping outside is no
/// answer at all (null), which callers must not read as consent.
void main() {
  useLayoutHarness();

  String t(String key) => LocServ.inst.t(key);

  Future<void> open(WidgetTester tester, void Function(bool?) onAnswer) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => onAnswer(
              await showDialog<bool>(
                context: context,
                builder: (_) =>
                    const ConfirmDialog(text: 'Remove the invented thing?'),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the title and the question', (tester) async {
    await open(tester, (_) {});
    expect(find.text(t('confirm')), findsOneWidget);
    expect(find.text('Remove the invented thing?'), findsOneWidget);
  });

  testWidgets('yes answers true', (tester) async {
    final answers = <bool?>[];
    await open(tester, answers.add);
    await tester.tap(find.text(t('yes')));
    await tester.pumpAndSettle();
    expect(answers, [true]);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('cancel answers false', (tester) async {
    final answers = <bool?>[];
    await open(tester, answers.add);
    await tester.tap(find.text(t('cancel')));
    await tester.pumpAndSettle();
    expect(answers, [false]);
  });

  testWidgets('tapping outside answers nothing', (tester) async {
    final answers = <bool?>[];
    await open(tester, answers.add);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(answers, [null]);
  });
}
