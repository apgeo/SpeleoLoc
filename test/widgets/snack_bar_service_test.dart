import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// A toast can be closed from several places at once — a tap on it, its
/// close icon, its action button and its own timer. Whichever comes second
/// while the first is still sliding it out must do nothing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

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

  group('an error toast', () {
    Future<void> shown(WidgetTester tester, Object error) async {
      await host(tester);
      SnackBarService.showError(error);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Lets the toast's own timer run out.
    Future<void> expire(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('says what an application exception says', (tester) async {
      await shown(tester, const ValidationException('Invented rule broken'));
      expect(find.text('Invented rule broken'), findsOneWidget);
      await expire(tester);
    });

    testWidgets('shows a message already worded for the screen', (
      tester,
    ) async {
      await shown(tester, 'Invented sentence');
      expect(find.text('Invented sentence'), findsOneWidget);
      await expire(tester);
    });

    testWidgets('keeps the text of any other failure off the screen', (
      tester,
    ) async {
      await shown(tester, StateError('invented /private/path value'));
      expect(find.textContaining('private'), findsNothing);
      expect(find.text(LocServ.inst.t('error_unexpected')), findsOneWidget);
      await expire(tester);
    });
  });
}
