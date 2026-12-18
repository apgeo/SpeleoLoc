import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/cave_model/model_station_search_sheet.dart';

/// Finding a station of the model by typing part of its name.
void main() {
  String? picked;
  var closed = false;

  setUp(() {
    picked = null;
    closed = false;
  });

  Future<void> open(WidgetTester tester, List<String> names) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              picked = await showModalBottomSheet<String>(
                context: context,
                isScrollControlled: true,
                builder: (_) => ModelStationSearchSheet(names: names),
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

  const names = ['inv.main.1', 'inv.main.2', 'inv.Side.1', 'other.7'];

  Finder tiles() => find.byType(ListTile);

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
  }

  testWidgets('lists nothing until a few letters are typed', (tester) async {
    await open(tester, names);

    expect(tiles(), findsNothing);
    // The hint tells how many stations there are to search.
    expect(find.text('model_search_station_hint_other'), findsOneWidget);
  });

  testWidgets('narrows by any part of the name, whatever the case', (
    tester,
  ) async {
    await open(tester, names);

    await type(tester, 'SIDE');
    expect(find.text('inv.Side.1'), findsOneWidget);
    expect(tiles(), findsOneWidget);

    await type(tester, 'main');
    expect(tiles(), findsNWidgets(2));

    await type(tester, 'nothing like it');
    expect(tiles(), findsNothing);

    await type(tester, '');
    expect(tiles(), findsNothing);
  });

  testWidgets('a survey of thousands lists at most 200 matches', (
    tester,
  ) async {
    await open(tester, [for (var i = 0; i < 5000; i++) 'inv.main.$i']);

    await type(tester, 'inv');
    final list = tester.widget<ListView>(find.byType(ListView));
    final delegate = list.childrenDelegate as SliverChildBuilderDelegate;
    expect(delegate.estimatedChildCount, 200);
  });

  testWidgets('a tapped name is handed back', (tester) async {
    await open(tester, names);

    await type(tester, 'other');
    await tester.tap(find.text('other.7'));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(picked, 'other.7');
  });

  testWidgets('a survey with no stations still opens', (tester) async {
    await open(tester, const []);

    await type(tester, 'a');
    expect(tiles(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing without a pick hands back nothing', (tester) async {
    await open(tester, names);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(picked, isNull);
  });
}
