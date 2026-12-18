import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/cave_model/model_mode_banner.dart';
import 'package:speleoloc/screens/cave_model/model_view_menu_button.dart';
import 'package:speleoloc/services/cave_model/model_viewer_command.dart';

/// The small controls around the 3D viewer: the instruction banner and the
/// menu that turns the view.
void main() {
  group('ModelModeBanner', () {
    testWidgets('shows its line with the actions that end or move it on', (
      tester,
    ) async {
      var done = 0;
      var skipped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ModelModeBanner(
              text: 'Tap the station of Chamber',
              actions: [
                TextButton(
                  onPressed: () => skipped++,
                  child: const Text('Skip'),
                ),
                TextButton(onPressed: () => done++, child: const Text('Done')),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Tap the station of Chamber'), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await tester.tap(find.text('Done'));
      expect((skipped, done), (1, 1));
    });

    testWidgets('a result with no actions is just the line', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ModelModeBanner(text: '12.5 m', actions: []),
          ),
        ),
      );

      expect(find.text('12.5 m'), findsOneWidget);
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('a long line wraps instead of overflowing a narrow screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(240, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ModelModeBanner(
              text: 'Tap the station of a place with a very long invented name',
              actions: [
                IconButton(onPressed: () {}, icon: const Icon(Icons.close)),
              ],
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('ModelViewMenuButton', () {
    testWidgets('offers the five directions, in order', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ModelViewMenuButton(onSelected: (_) {})),
        ),
      );
      expect(find.byTooltip('model_viewer_views'), findsOneWidget);
      // Closed, the items are not built.
      expect(find.text('model_view_plan'), findsNothing);

      await tester.tap(find.byType(PopupMenuButton<ModelView>));
      await tester.pumpAndSettle();

      final items = tester.widgetList<PopupMenuItem<ModelView>>(
        find.byType(PopupMenuItem<ModelView>),
      );
      expect([for (final i in items) i.value], ModelView.values);
      expect([for (final i in items) i.enabled], everyElement(isTrue));
      for (final key in [
        'model_view_plan',
        'model_view_north',
        'model_view_east',
        'model_view_south',
        'model_view_west',
      ]) {
        expect(find.text(key), findsOneWidget);
      }
    });

    for (final view in ModelView.values) {
      testWidgets('choosing ${view.name} reports it once', (tester) async {
        final chosen = <ModelView>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: ModelViewMenuButton(onSelected: chosen.add)),
          ),
        );

        await tester.tap(find.byType(PopupMenuButton<ModelView>));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is PopupMenuItem<ModelView> && w.value == view,
          ),
        );
        await tester.pumpAndSettle();

        expect(chosen, [view]);
      });
    }
  });
}
