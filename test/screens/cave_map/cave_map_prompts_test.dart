import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_map/cave_map_prompts.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/layout_harness.dart';

/// The questions asked when a point is placed on the surface map: which cave
/// gets the new entrance, and what a new cave and its entrance are called.
/// What they answer is written as it is, so an empty name must never come
/// out. All names are invented.
void main() {
  useLayoutHarness();

  tearDown(() => LocServ.inst.setLocale('en'));

  String t(String key) => LocServ.inst.t(key);

  Object? answer;
  var answered = false;

  setUp(() {
    answer = null;
    answered = false;
  });

  Future<void> ask(
    WidgetTester tester,
    Future<Object?> Function(BuildContext) open,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                answer = await open(context);
                answered = true;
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

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('a new cave', () {
    Finder field(String labelKey) =>
        find.widgetWithText(TextField, t(labelKey));

    testWidgets('both names come out trimmed', (tester) async {
      await ask(tester, showNewCavePrompt);
      await tester.enterText(field('cave_title'), '  Invented cave ');
      await tester.enterText(field('map_entrance_title'), ' Upper mouth ');
      await tap(tester, find.text(t('add')));

      final input = answer! as NewCaveInput;
      expect(input.caveTitle, 'Invented cave');
      expect(input.entranceTitle, 'Upper mouth');
    });

    testWidgets('without a cave name nothing is answered and the typed '
        'entrance stays', (tester) async {
      await ask(tester, showNewCavePrompt);
      await tester.enterText(field('cave_title'), '   ');
      await tester.enterText(field('map_entrance_title'), 'Upper mouth');
      await tap(tester, find.text(t('add')));

      expect(answered, isFalse);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Upper mouth'), findsOneWidget);
    });

    testWidgets('an emptied entrance name falls back to the usual one, in '
        'Romanian too', (tester) async {
      await tester.runAsync(() => LocServ.inst.setLocale('ro'));
      await ask(tester, showNewCavePrompt);
      expect(find.widgetWithText(TextField, 'Intrare'), findsOneWidget);
      await tester.enterText(field('cave_title'), 'Peștera inventată');
      await tester.enterText(field('map_entrance_title'), '');
      await tap(tester, find.text(t('add')));

      expect((answer! as NewCaveInput).entranceTitle, 'Intrare');
    });

    testWidgets('cancel answers with nothing', (tester) async {
      await ask(tester, showNewCavePrompt);
      await tester.enterText(field('cave_title'), 'Invented cave');
      await tap(tester, find.text(t('cancel')));

      expect(answered, isTrue);
      expect(answer, isNull);
    });
  });

  group('a single name', () {
    Future<void> open(WidgetTester tester) => ask(
      tester,
      (context) => showTextPrompt(
        context,
        titleKey: 'map_new_entrance',
        labelKey: 'title',
        initial: 'Entrance',
      ),
    );

    testWidgets('starts from the suggestion and comes out trimmed', (
      tester,
    ) async {
      await open(tester);
      expect(find.widgetWithText(TextField, 'Entrance'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '  Side mouth ');
      await tap(tester, find.text(t('ok')));
      expect(answer, 'Side mouth');
    });

    testWidgets('left blank answers with nothing', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), '   ');
      await tap(tester, find.text(t('ok')));

      expect(answered, isTrue);
      expect(answer, isNull);
    });
  });

  group('choosing the cave', () {
    Cave cave(String title) => Cave(uuid: Uuid.v7(), title: title);

    final caves = [
      for (var i = 1; i <= 100; i++) cave('Invented cave $i'),
      cave('Bear hall'),
    ];

    Future<void> open(WidgetTester tester, List<Cave> list) =>
        ask(tester, (context) => showCaveChooser(context, list));

    testWidgets('a long list is narrowed by typing, whatever the case, and '
        'the tapped cave is the answer', (tester) async {
      await open(tester, caves);
      expect(find.text('Bear hall'), findsNothing);
      await tester.enterText(find.byType(TextField), '  BEAR ');
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsOneWidget);
      await tap(tester, find.text('Bear hall'));

      expect(answer, caves.last.uuid);
    });

    testWidgets('a text no cave has leaves an empty list, and closing answers '
        'with nothing', (tester) async {
      await open(tester, caves);
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.byType(ListTile), findsNothing);
      // The barrier above the sheet.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(answered, isTrue);
      expect(answer, isNull);
    });
  });
}
