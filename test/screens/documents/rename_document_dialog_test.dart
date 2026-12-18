import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/documents/rename_document_dialog.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/localization.dart';

/// The rename dialog starts from the current title, refuses an empty or
/// overlong one, and hands back the trimmed title only when saved.
void main() {
  setUpAll(() => LocServ.inst.load());

  late String? result;
  late bool closed;

  Future<void> open(WidgetTester tester, String currentTitle) async {
    result = null;
    closed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showRenameDocumentDialog(
                context,
                currentTitle: currentTitle,
              );
              closed = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field() => find.byType(TextFormField);
  Finder save() => find.text(LocServ.inst.t('save'));

  testWidgets('is filled with the current title', (tester) async {
    await open(tester, 'Photo 2026-11-28T09:00:00');

    expect(find.text(LocServ.inst.t('rename_document_title')), findsOneWidget);
    expect(
      tester.widget<TextFormField>(field()).controller!.text,
      'Photo 2026-11-28T09:00:00',
    );
  });

  testWidgets('saves the trimmed title', (tester) async {
    await open(tester, 'Photo 2026-11-28T09:00:00');

    await tester.enterText(field(), '  Junction from below  ');
    await tester.tap(save());
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(result, 'Junction from below');
  });

  testWidgets('refuses an empty title and stays open', (tester) async {
    await open(tester, 'Invented');

    await tester.enterText(field(), '   ');
    await tester.tap(save());
    await tester.pumpAndSettle();

    expect(closed, isFalse);
    expect(find.text(LocServ.inst.t('title_required')), findsOneWidget);
  });

  testWidgets('refuses a title longer than a document holds', (tester) async {
    const max = IDocumentationRepository.maxTitleLength;
    // A title from elsewhere may already be longer than the field accepts.
    await open(tester, 'x' * (max + 5));

    await tester.tap(save());
    await tester.pumpAndSettle();

    expect(closed, isFalse);
    expect(
      find.text(LocServ.inst.t('document_title_too_long', {'max': '$max'})),
      findsOneWidget,
    );
  });

  testWidgets('cancel hands back nothing', (tester) async {
    await open(tester, 'Invented');

    await tester.enterText(field(), 'Changed my mind');
    await tester.tap(find.text(LocServ.inst.t('cancel')));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(result, isNull);
  });
}
