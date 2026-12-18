import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/screens/scanner/scan_logged_banner.dart';
import 'package:speleoloc/screens/scanner/scan_retry_panel.dart';
import 'package:speleoloc/screens/scanner/scan_verdict.dart';

import '../support/layout_harness.dart';

/// The two panels the scanner lays over the camera after a code was read.
void main() {
  useLayoutHarness();

  /// Shows [child] over a camera-sized backdrop, at a phone width and with
  /// the large text a caver may have set.
  Future<void> show(
    WidgetTester tester,
    Widget child, {
    double width = 320,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 640),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(padding: const EdgeInsets.all(8), child: child),
            ),
          ),
        ),
      ),
    );
  }

  group('ScanLoggedBanner', () {
    testWidgets('names what was logged next to a check mark', (tester) async {
      await show(tester, const ScanLoggedBanner(message: 'Gallery 3 (#12)'));
      expect(find.text('Gallery 3 (#12)'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byKey(const ValueKey('scan_logged_banner')), findsOneWidget);
    });

    testWidgets('a long place name wraps at large text without overflow', (
      tester,
    ) async {
      await show(
        tester,
        const ScanLoggedBanner(
          message:
              'A very long invented gallery name that cannot fit one line (#1234)',
        ),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      final size = tester.getSize(
        find.byKey(const ValueKey('scan_logged_banner')),
      );
      expect(size.width, lessThanOrEqualTo(320));
    });

    testWidgets('an empty message still lays out', (tester) async {
      await show(tester, const ScanLoggedBanner(message: ''));
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
    });
  });

  group('ScanRetryPanel', () {
    testWidgets('shows the reason and Retry, and Retry reports a tap', (
      tester,
    ) async {
      var retries = 0;
      await show(
        tester,
        ScanRetryPanel(
          retry: const ScanRetry('This label belongs to another cave.'),
          onRetry: () => retries++,
          onAction: () => fail('no action was offered'),
        ),
      );
      expect(find.text('This label belongs to another cave.'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Resume trip'), findsNothing);

      await tester.tap(find.text('Retry'));
      expect(retries, 1);
    });

    testWidgets('offers the fix beside Retry and runs only that on tap', (
      tester,
    ) async {
      var retries = 0;
      var actions = 0;
      await show(
        tester,
        ScanRetryPanel(
          retry: ScanRetry(
            'The trip is paused.',
            action: ScanVerdictAction(label: 'Resume trip', onPressed: () {}),
          ),
          onRetry: () => retries++,
          onAction: () => actions++,
        ),
      );
      await tester.tap(find.text('Resume trip'));
      expect((retries, actions), (0, 1));
      await tester.tap(find.text('Retry'));
      expect((retries, actions), (1, 1));
    });

    testWidgets('both buttons are large enough for gloves', (tester) async {
      await show(
        tester,
        ScanRetryPanel(
          retry: ScanRetry(
            'Paused.',
            action: ScanVerdictAction(label: 'Resume', onPressed: () {}),
          ),
          onRetry: () {},
          onAction: () {},
        ),
      );
      for (final label in ['Resume', 'Retry']) {
        final size = tester.getSize(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
        expect(size.width, greaterThanOrEqualTo(48), reason: label);
      }
    });

    testWidgets('a long reason and long action label fit a narrow phone at '
        'large text', (tester) async {
      await show(
        tester,
        ScanRetryPanel(
          retry: ScanRetry(
            'This invented label was printed for a different cave and place '
            'range, so it cannot be logged on the running trip.',
            action: ScanVerdictAction(
              label: 'Switch to the other cave',
              onPressed: () {},
            ),
          ),
          onRetry: () {},
          onAction: () {},
        ),
        width: 300,
        textScale: 1.8,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Switch to the other cave'), findsOneWidget);
    });
  });
}
