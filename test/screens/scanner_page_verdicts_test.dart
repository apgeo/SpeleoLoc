import 'dart:async';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/scanner/scan_verdict.dart';
import 'package:speleoloc/screens/scanner/scanner_camera_failure.dart';
import 'package:speleoloc/screens/scanner_page.dart';
import 'package:speleoloc/services/scanner_torch_memory.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/localization.dart';

/// The scanner stays open while a code leads nowhere, logs point after
/// point without closing, lets a code be typed, and does not lose the
/// caver to the camera library's error view.
void main() {
  const scannerChannel = MethodChannel(
    'dev.steenbakker.mobile_scanner/scanner/method',
  );

  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(scannerChannel, (call) async => null);
  });

  BarcodeCapture capture(String value) =>
      BarcodeCapture(barcodes: [Barcode(rawValue: value)]);

  Future<void> openScanner(
    WidgetTester tester, {
    void Function(String)? onScan,
    ScanCodeHandler? onCode,
    ScannerTorchMemory? torchMemory,
    Clock? clock,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => ScannerPage(
                    onScan: onScan ?? (_) {},
                    onCode: onCode,
                    torchMemory: torchMemory,
                    clock: clock ?? const SystemClock(),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  void detect(WidgetTester tester, String value) => tester
      .widget<MobileScanner>(find.byType(MobileScanner))
      .onDetect!(capture(value));

  testWidgets('a code that leads nowhere keeps the scanner open with Retry, '
      'and nothing is read until Retry', (tester) async {
    final seen = <String>[];
    await openScanner(
      tester,
      onCode: (_, code) async {
        seen.add(code);
        return code == 'good'
            ? const ScanVerdict.done()
            : const ScanVerdict.retry('Not found here');
      },
    );

    detect(tester, 'mud');
    await tester.pumpAndSettle();
    expect(find.byType(ScannerPage), findsOneWidget);
    expect(find.text('Not found here'), findsOneWidget);

    detect(tester, 'good');
    await tester.pumpAndSettle();
    expect(seen, ['mud'], reason: 'reading waits for Retry');

    await tester.tap(find.text(LocServ.inst.t('retry')));
    await tester.pumpAndSettle();
    expect(find.text('Not found here'), findsNothing);

    detect(tester, 'good');
    await tester.pumpAndSettle();
    expect(seen, ['mud', 'good']);
    expect(find.byType(ScannerPage), findsNothing);
  });

  testWidgets('a done verdict closes the scanner and hands the code over', (
    tester,
  ) async {
    final scanned = <String>[];
    await openScanner(
      tester,
      onScan: scanned.add,
      onCode: (_, _) async => const ScanVerdict.done(),
    );

    detect(tester, 'a1');
    await tester.pumpAndSettle();

    expect(scanned, ['a1']);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a done verdict that comes back after another page opened '
      'over the scanner closes the scanner, not that page', (tester) async {
    final scanned = <String>[];
    await openScanner(
      tester,
      onScan: scanned.add,
      onCode: (scannerContext, _) async {
        unawaited(
          Navigator.push<void>(
            scannerContext,
            MaterialPageRoute(builder: (_) => const Text('over')),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        return const ScanVerdict.done();
      },
    );

    detect(tester, 'a1');
    await tester.pumpAndSettle();

    expect(scanned, ['a1']);
    expect(find.text('over'), findsOneWidget);
    expect(find.byType(ScannerPage, skipOffstage: false), findsNothing);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a code that cannot be read as a place code says so inside '
      'the scanner', (tester) async {
    final seen = <String>[];
    await openScanner(
      tester,
      onCode: (_, code) async {
        seen.add(code);
        return const ScanVerdict.done();
      },
    );

    // A deep link with nothing after its prefix names no place.
    detect(tester, 'sp://');
    await tester.pumpAndSettle();

    expect(seen, isEmpty);
    expect(find.byType(ScannerPage), findsOneWidget);
    expect(
      find.textContaining(LocServ.inst.t('invalid_qr_code_detail')),
      findsOneWidget,
    );
  });

  testWidgets('a multi-kilobyte label that cannot be read is echoed cut and '
      'without control characters', (tester) async {
    await openScanner(tester, onCode: (_, _) async => const ScanVerdict.done());

    // Whitespace-class controls are what trim() leaves empty after the
    // prefix, so the label still lands in the invalid-code panel.
    detect(tester, 'sp://${'\t \u0085\n' * 1000}');
    await tester.pumpAndSettle();

    final shown = tester
        .widget<Text>(
          find.textContaining(LocServ.inst.t('invalid_qr_code_detail')),
        )
        .data!;
    expect(shown.length, lessThan(200));
    expect(shown, contains('…'));
    expect(shown, isNot(matches(RegExp(r'[\u0000-\u001F\u0085 ]'))));
    expect(shown, contains('�'));
  });

  testWidgets('a logged point keeps the scanner open, says so for about two '
      'seconds, and the same label still in view is not logged twice', (
    tester,
  ) async {
    final seen = <String>[];
    await openScanner(
      tester,
      onCode: (_, code) async {
        seen.add(code);
        return ScanVerdict.logged('Chamber $code · point ${seen.length}');
      },
    );

    detect(tester, 'c3');
    await tester.pump();
    await tester.pump();
    expect(find.text('Chamber c3 · point 1'), findsOneWidget);

    detect(tester, 'c3');
    await tester.pump();
    expect(seen, ['c3']);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Chamber c3 · point 1'), findsNothing);
    expect(find.byType(ScannerPage), findsOneWidget);

    detect(tester, 'c4');
    await tester.pump();
    await tester.pump();
    expect(seen, ['c3', 'c4']);
    expect(find.text('Chamber c4 · point 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('two labels in view at once log one point each, until one '
      'has been out of view for a while', (tester) async {
    final clock = FakeClock(DateTime(2026, 11, 17, 10));
    final seen = <String>[];
    await openScanner(
      tester,
      clock: clock,
      onCode: (_, code) async {
        seen.add(code);
        return ScanVerdict.logged('point ${seen.length}');
      },
    );

    Future<void> sees(String code) async {
      detect(tester, code);
      await tester.pump();
      await tester.pump();
    }

    await sees('a1');
    await sees('b2');
    await sees('a1');
    await sees('b2');
    expect(seen, ['a1', 'b2'], reason: 'the frames alternate between them');

    // Still in view a little later: the wait counts from the last sighting.
    clock.advance(const Duration(seconds: 5));
    await sees('a1');
    clock.advance(const Duration(seconds: 5));
    await sees('a1');
    expect(seen, ['a1', 'b2']);

    clock.advance(const Duration(seconds: 9));
    await sees('a1');
    expect(seen, ['a1', 'b2', 'a1'], reason: 'back at the same place later');
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a typed code is logged even right after the camera logged it', (
    tester,
  ) async {
    final seen = <String>[];
    await openScanner(
      tester,
      clock: FakeClock(DateTime(2026, 11, 17, 10)),
      onCode: (_, code) async {
        seen.add(code);
        return ScanVerdict.logged('point ${seen.length}');
      },
    );

    detect(tester, 'k7');
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text(LocServ.inst.t('scanner_type_code')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'k7');
    await tester.tap(
      find.text(LocServ.inst.t('search_place_by_qr_code_by_identifier')),
    );
    await tester.pumpAndSettle();

    expect(seen, ['k7', 'k7']);
  });

  testWidgets('a retry verdict\'s own action runs, then reading resumes', (
    tester,
  ) async {
    var resumed = false;
    var calls = 0;
    await openScanner(
      tester,
      onCode: (_, _) async => ++calls == 1
          ? ScanVerdict.retry(
              'Paused',
              action: ScanVerdictAction(
                label: 'Resume',
                onPressed: () => resumed = true,
              ),
            )
          : const ScanVerdict.done(),
    );

    detect(tester, 'p1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(resumed, isTrue);
    expect(find.text('Paused'), findsNothing);

    detect(tester, 'p1');
    await tester.pumpAndSettle();
    expect(find.byType(ScannerPage), findsNothing);
  });

  testWidgets('Type code sends the typed code through the same handler', (
    tester,
  ) async {
    final seen = <String>[];
    await openScanner(
      tester,
      onCode: (_, code) async {
        seen.add(code);
        return const ScanVerdict.retry('Not found here');
      },
    );

    await tester.tap(find.text(LocServ.inst.t('scanner_type_code')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' k7 ');
    await tester.tap(
      find.text(LocServ.inst.t('search_place_by_qr_code_by_identifier')),
    );
    await tester.pumpAndSettle();

    expect(seen, ['k7']);
    expect(find.text('Not found here'), findsOneWidget);
    expect(find.byType(ScannerPage), findsOneWidget);
  });

  testWidgets('a camera that fails to start shows a plain explanation and '
      'Type code instead of the library\'s error', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(scannerChannel, (call) async {
          if (call.method == 'start') {
            throw PlatformException(code: 'MobileScanner', message: 'busy');
          }
          return null;
        });
    await openScanner(tester, onCode: (_, _) async => const ScanVerdict.done());

    expect(find.byType(ScannerCameraFailure), findsOneWidget);
    expect(
      find.text(LocServ.inst.t('scanner_camera_failed_title')),
      findsOneWidget,
    );
    expect(
      find.text(LocServ.inst.t('scanner_type_code')),
      findsOneWidget,
      reason: 'one Type code, on the failure screen',
    );
  });

  testWidgets('a scanner that only reads a code offers no Type code', (
    tester,
  ) async {
    await openScanner(tester);

    expect(find.text(LocServ.inst.t('scanner_type_code')), findsNothing);
  });

  group('torch', () {
    late AppDatabase db;
    late ScannerTorchMemory memory;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      memory = ScannerTorchMemory(ConfigurationRepository(db));
    });
    tearDown(() => db.close());

    test('remembers the last state on this device only', () async {
      expect(await memory.load(), isFalse);
      await memory.save(true);
      expect(await memory.load(), isTrue);
      final row =
          await (db.select(db.configurations)
                ..where((c) => c.title.equals(ScannerTorchMemory.configKey)))
              .getSingle();
      expect(row.isSynced, 0);
      await memory.save(false);
      expect(await memory.load(), isFalse);
    });

    testWidgets('the scanner opens with the torch as it was last left', (
      tester,
    ) async {
      await tester.runAsync(() => memory.save(true));
      await openScanner(tester, torchMemory: memory);

      final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
      expect(scanner.controller!.torchEnabled, isTrue);
    });
  });
}
