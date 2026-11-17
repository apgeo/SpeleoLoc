import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:speleoloc/widgets/field_status/field_status_navigator.dart';

/// The strip is on every screen, the trip page included: tapping it there
/// must not stack the same trip page again.
void main() {
  late GlobalKey<NavigatorState> key;
  late FieldStatusNavigator navigator;

  setUp(() {
    key = GlobalKey<NavigatorState>();
    navigator = FieldStatusNavigator(key);
  });

  Future<void> pumpApp(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      navigatorKey: key,
      navigatorObservers: [navigator],
      home: const Text('home'),
      onGenerateRoute: (settings) => settings.name == caveTripRoute
          ? MaterialPageRoute<bool>(
              settings: settings,
              builder: (_) => Text('trip ${settings.arguments}'),
            )
          : null,
    ),
  );

  testWidgets('opens the trip page once, however often it is tapped', (
    tester,
  ) async {
    await pumpApp(tester);
    final trip = Uuid.v7();

    navigator.openTrip(trip);
    await tester.pumpAndSettle();
    navigator.openTrip(trip);
    await tester.pumpAndSettle();

    // A page stacked under another stays built, offstage.
    expect(find.text('trip $trip', skipOffstage: false), findsOneWidget);
  });

  testWidgets('opens the trip again once its page is closed', (tester) async {
    await pumpApp(tester);
    final trip = Uuid.v7();

    navigator.openTrip(trip);
    await tester.pumpAndSettle();
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);

    navigator.openTrip(trip);
    await tester.pumpAndSettle();
    expect(find.text('trip $trip'), findsOneWidget);
  });
}
