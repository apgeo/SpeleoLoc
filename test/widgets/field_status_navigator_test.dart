import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:speleoloc/widgets/field_status/field_status_navigator.dart';
import 'package:speleoloc/widgets/qr_scanner_launcher.dart';

/// The strip is on every screen, the trip page included: tapping it there
/// must not stack the same trip page again.
void main() {
  late GlobalKey<NavigatorState> key;
  late FieldStatusNavigator navigator;
  late List<BuildContext> logPointsOpened;

  setUp(() {
    key = GlobalKey<NavigatorState>();
    logPointsOpened = [];
    navigator = FieldStatusNavigator(
      key,
      logPoints: (context) async {
        logPointsOpened.add(context);
        return 0;
      },
    );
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

  testWidgets('a tap while a dialog is open pushes nothing, so the dialog '
      'closing itself still closes the dialog', (tester) async {
    await pumpApp(tester);
    final trip = Uuid.v7();
    late BuildContext dialogContext;
    unawaited(
      showDialog<void>(
        context: key.currentContext!,
        barrierDismissible: false,
        builder: (context) {
          dialogContext = context;
          return const CircularProgressIndicator();
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    navigator.openTrip(trip);
    navigator.openDetectionSettings();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('trip $trip', skipOffstage: false), findsNothing);

    // A progress dialog closes the way most of them do here.
    Navigator.pop(dialogContext);
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('a tap while a menu is open over the trip page does not '
      'stack the trip page again', (tester) async {
    await pumpApp(tester);
    final trip = Uuid.v7();
    navigator.openTrip(trip);
    await tester.pumpAndSettle();

    unawaited(
      showMenu<void>(
        context: key.currentContext!,
        position: RelativeRect.fill,
        items: const [PopupMenuItem(child: Text('item'))],
      ),
    );
    await tester.pumpAndSettle();

    navigator.openTrip(trip);
    await tester.pumpAndSettle();
    expect(find.text('item'), findsOneWidget);
    expect(find.text('trip $trip', skipOffstage: false), findsOneWidget);
  });

  group('Log points', () {
    testWidgets('opens from the navigator, under which the scanner goes', (
      tester,
    ) async {
      await pumpApp(tester);

      navigator.openLogPoints();
      await tester.pump();

      expect(logPointsOpened, hasLength(1));
      expect(Navigator.of(logPointsOpened.single), same(key.currentState));
    });

    testWidgets('waits while a dialog is open', (tester) async {
      await pumpApp(tester);
      unawaited(
        showDialog<void>(
          context: key.currentContext!,
          builder: (_) => const Text('dialog'),
        ),
      );
      await tester.pumpAndSettle();

      navigator.openLogPoints();
      await tester.pump();

      expect(logPointsOpened, isEmpty);
    });

    testWidgets('does nothing over a scanner already showing', (tester) async {
      await pumpApp(tester);
      unawaited(
        key.currentState!.push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: qrScannerRouteName),
            builder: (_) => const Text('scanner'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      navigator.openLogPoints();
      await tester.pump();

      expect(logPointsOpened, isEmpty);
    });
  });
}
