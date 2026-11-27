import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// A toast can be closed from several places at once — a tap on it, its
/// close icon, its action button and its own timer. Whichever comes second
/// while the first is still sliding it out must do nothing.
void main() {
  Future<void> host(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => Stack(
        children: [
          SizedBox.expand(child: child),
          const AppToastHost(),
        ],
      ),
      home: const Scaffold(),
    ),
  );

  testWidgets('two taps on the close icon close the toast once', (
    tester,
  ) async {
    await host(tester);
    SnackBarService.showInfo('Invented message');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byIcon(Icons.close), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(find.text('Invented message'), findsNothing);
  });

  testWidgets('the timer running out while the action closes it is harmless', (
    tester,
  ) async {
    await host(tester);
    var pressed = 0;
    SnackBarService.showWarning(
      'Invented warning',
      duration: const Duration(seconds: 1),
      action: ToastAction(label: 'Act', onPressed: () => pressed++),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('Act'));
    // The 1 s timer fires here, halfway through the slide out.
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(pressed, 1);
    expect(find.text('Invented warning'), findsNothing);
  });
}
