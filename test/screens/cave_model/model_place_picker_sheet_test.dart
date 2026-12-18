import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_model/model_place_picker_sheet.dart';

/// Picking the cave place to map to a station: unmapped places first, the
/// ones mapped already saying where.
void main() {
  final cave = Uuid.v7();
  CavePlace place(String title) => CavePlace(
    uuid: Uuid.v7(),
    title: title,
    caveUuid: cave,
    isEntrance: 0,
    isMainEntrance: 0,
    updatedAt: 0,
  );

  CavePlace? picked;
  var closed = false;

  setUp(() {
    picked = null;
    closed = false;
  });

  Future<void> open(
    WidgetTester tester,
    List<CavePlace> places, {
    Map<Uuid, String> mapped = const {},
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              picked = await showModalBottomSheet<CavePlace>(
                context: context,
                isScrollControlled: true,
                builder: (_) => ModelPlacePickerSheet(
                  places: places,
                  stationOf: (p) => mapped[p.uuid],
                ),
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

  List<String> titles(WidgetTester tester) => [
    for (final t in tester.widgetList<ListTile>(find.byType(ListTile)))
      (t.title! as Text).data!,
  ];

  testWidgets('says so when the cave has no places', (tester) async {
    await open(tester, const []);

    expect(find.text('model_no_places'), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('lists unmapped places first, each group in name order', (
    tester,
  ) async {
    final chamber = place('Chamber');
    final sump = place('Sump');
    final alpha = place('Alpha gallery');
    final zed = place('Zed');
    await open(
      tester,
      [zed, sump, chamber, alpha],
      mapped: {alpha.uuid: 'inv.main.1'},
    );

    expect(titles(tester), ['Chamber', 'Sump', 'Zed', 'Alpha gallery']);
    // Only the mapped one says where.
    expect(find.text('model_mapped_at'), findsOneWidget);
  });

  testWidgets('narrows by part of the title whatever the case', (tester) async {
    await open(tester, [place('Chamber'), place('Sump'), place('Big chamber')]);

    await tester.enterText(find.byType(TextField), 'CHAMB');
    await tester.pump();
    expect(titles(tester), ['Big chamber', 'Chamber']);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('model_no_places'), findsOneWidget);
  });

  testWidgets('a tapped place is handed back, mapped or not', (tester) async {
    final chamber = place('Chamber');
    await open(tester, [chamber], mapped: {chamber.uuid: 'inv.main.1'});

    await tester.tap(find.text('Chamber'));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(picked?.uuid, chamber.uuid);
  });

  testWidgets('closing without a pick hands back nothing', (tester) async {
    await open(tester, [place('Chamber')]);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(picked, isNull);
  });
}
