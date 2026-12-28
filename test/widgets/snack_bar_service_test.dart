import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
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

  testWidgets('a second press on the button while it closes does nothing', (
    tester,
  ) async {
    await host(tester);
    var pressed = 0;
    SnackBarService.showSuccess(
      'Invented change',
      action: ToastAction(label: 'Act', onPressed: () => pressed++),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Act'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Act'), warnIfMissed: false);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 400));

    expect(pressed, 1);
  });

  testWidgets('a toast with a button is announced, reachable and waits longer '
      'for a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await host(tester);
    SnackBarService.showSuccess(
      'Invented change',
      duration: const Duration(seconds: 8),
      action: ToastAction(label: 'Act', onPressed: () {}),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      tester.getSemantics(find.text('Invented change')),
      isSemantics(isLiveRegion: true),
    );
    expect(
      tester.getSemantics(find.widgetWithText(TextButton, 'Act')),
      isSemantics(label: 'Act', isButton: true, hasTapAction: true),
    );
    await tester.pump(const Duration(seconds: 50));
    expect(find.text('Invented change'), findsOneWidget);

    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Invented change'), findsNothing);
    semantics.dispose();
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

    testWidgets('says what the server said in a SilexGIS failure', (
      tester,
    ) async {
      await shown(tester, const SilexgisAuthException('Invented refusal'));
      expect(find.text('Invented refusal'), findsOneWidget);
      await expire(tester);
    });

    testWidgets('shows the localised generic text for a database failure', (
      tester,
    ) async {
      const uuid = '0b1c2d3e-0000-4000-8000-123456789abc';
      await LocServ.inst.setLocale('ro');
      await LocServ.inst.load();
      addTearDown(() async {
        await LocServ.inst.setLocale('en');
        await LocServ.inst.load();
      });
      for (final error in <Object>[
        const DbException('Cave place $uuid not found'),
        const IoException('Could not read /invented/path'),
        const ValidationException('Another trip is recording'),
      ]) {
        await shown(tester, error);
        expect(find.text('Ceva nu a mers bine.'), findsOneWidget);
        expect(find.textContaining(uuid), findsNothing);
        expect(find.textContaining('Another'), findsNothing);
        expect(find.textContaining('invented'), findsNothing);
        await expire(tester);
      }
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
