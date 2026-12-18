import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/cave_model/trip_replay_panel.dart';

/// Stepping through a trip's points on the model: the scrubber, play and
/// pause, and the ends of the trip.
void main() {
  const labels = ['08:00 · Entrance', '08:20 · Chamber', '08:45 · Sump'];
  final steps = <int>[];
  var closed = 0;

  setUp(() {
    steps.clear();
    closed = 0;
  });

  Future<void> show(WidgetTester tester, {List<String> pointLabels = labels}) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TripReplayPanel(
              pointLabels: pointLabels,
              onStep: steps.add,
              onClose: () => closed++,
            ),
          ),
        ),
      );

  Finder play() => find.byTooltip('model_replay_play');
  Finder pause() => find.byTooltip('model_replay_pause');

  testWidgets('starts on the first point, paused, and reports no step', (
    tester,
  ) async {
    await show(tester);

    expect(find.text(labels[0]), findsOneWidget);
    expect(play(), findsOneWidget);
    expect(pause(), findsNothing);
    expect(steps, isEmpty);
  });

  testWidgets('play steps on every interval and stops at the last point', (
    tester,
  ) async {
    await show(tester);

    await tester.tap(play());
    await tester.pump();
    expect(pause(), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(steps, [1]);
    expect(find.text(labels[1]), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1500));
    expect(steps, [1, 2]);
    expect(find.text(labels[2]), findsOneWidget);

    // The tick after the last point ends the replay instead of stepping.
    await tester.pump(const Duration(milliseconds: 1500));
    expect(steps, [1, 2]);
    expect(play(), findsOneWidget);
    expect(pause(), findsNothing);
  });

  testWidgets('pause holds the point, and play continues from it', (
    tester,
  ) async {
    await show(tester);

    await tester.tap(play());
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.tap(pause());
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(steps, [1]);
    expect(find.text(labels[1]), findsOneWidget);

    await tester.tap(play());
    await tester.pump(const Duration(milliseconds: 1500));
    expect(steps, [1, 2]);
  });

  testWidgets('play at the last point starts again from the first', (
    tester,
  ) async {
    await show(tester);

    await tester.drag(find.byType(Slider), const Offset(1000, 0));
    await tester.pump();
    expect(find.text(labels[2]), findsOneWidget);
    steps.clear();

    await tester.tap(play());
    await tester.pump();
    expect(steps, [0]);
    expect(find.text(labels[0]), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(steps, [0, 1]);
  });

  testWidgets('the scrubber jumps to a point and reports it', (tester) async {
    await show(tester);

    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.max, 2);
    expect(slider.divisions, 2);

    await tester.tap(find.byType(Slider));
    await tester.pump();
    // A tap in the middle lands on the middle point.
    expect(steps.last, 1);
    expect(find.text(labels[1]), findsOneWidget);
  });

  testWidgets('a single point has nothing to play or scrub', (tester) async {
    await show(tester, pointLabels: const ['08:00 · Entrance']);

    expect(find.byType(Slider), findsNothing);
    final button = tester.widget<IconButton>(
      find.ancestor(of: play(), matching: find.byType(IconButton)),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('close is reported', (tester) async {
    await show(tester);

    await tester.tap(find.byTooltip('close'));
    expect(closed, 1);
  });

  testWidgets('taking the panel down while playing leaves no timer behind', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(play());
    await tester.pump(const Duration(milliseconds: 1500));
    expect(steps, [1]);

    await tester.pumpWidget(const SizedBox());
    // A live periodic timer would step a disposed state (and fail the test
    // for the timer left pending).
    await tester.pump(const Duration(seconds: 10));
    expect(steps, [1]);
    expect(tester.takeException(), isNull);
  });
}
