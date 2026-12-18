import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import 'pump_app.dart';

/// Like [pumpScreen], with the toast host the app places above its
/// navigator, so a test can read what a screen told the user. [routes]
/// stand in for the named routes a screen pushes.
Future<void> pumpScreenWithToasts(
  WidgetTester tester,
  ProviderContainer container,
  Widget home, {
  Map<String, WidgetBuilder> routes = const {},
}) async {
  await tester.runAsync(() => setAutoToursDisabled(true));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (context, child) => Stack(
          children: [
            SizedBox.expand(child: child),
            const AppToastHost(),
          ],
        ),
        // Typed like the routes the app pushes by name, which complete with
        // a bool.
        onGenerateRoute: (settings) {
          final builder = routes[settings.name];
          if (builder == null) return null;
          return MaterialPageRoute<bool>(settings: settings, builder: builder);
        },
        home: home,
      ),
    ),
  );
  await settleWithRealTime(tester, rounds: 5);
}

/// Leaves the toasts time to go, so no timer outlives the test.
Future<void> drainToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pump(const Duration(seconds: 1));
}
