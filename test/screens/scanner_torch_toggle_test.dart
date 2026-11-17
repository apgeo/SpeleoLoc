import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/scanner/scanner_torch_toggle.dart';
import 'package:speleoloc/services/scanner_torch_memory.dart';

/// A torch whose switching the test decides: the real one reports its new
/// state later, through an event, or not at all when the switch failed.
class _Controller extends MobileScannerController {
  _Controller(TorchState initial, this._toggle) {
    value = value.copyWith(torchState: initial);
  }

  final Future<void> Function(_Controller) _toggle;

  void report(TorchState state) => value = value.copyWith(torchState: state);

  @override
  Future<void> toggleTorch() => _toggle(this);
}

/// The torch remembered for the next scan is the state the torch really
/// ended in, and a torch that refuses to switch costs nothing but a log line.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ScannerTorchMemory memory;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    memory = ScannerTorchMemory(ConfigurationRepository(db));
  });
  tearDown(() => db.close());

  test('the state reported after the switch is the one remembered', () async {
    final controller = _Controller(TorchState.off, (c) async {
      Future<void>.delayed(
        const Duration(milliseconds: 20),
        () => c.report(TorchState.on),
      ).ignore();
    });

    await toggleScannerTorch(controller, memory);

    expect(await memory.load(), isTrue);
  });

  test('a torch that did not switch is remembered as it is', () async {
    await memory.save(false);
    final controller = _Controller(TorchState.off, (_) async {});

    await toggleScannerTorch(
      controller,
      memory,
      settle: const Duration(milliseconds: 50),
    );

    expect(await memory.load(), isFalse);
  });

  test(
    'a torch that fails to switch neither throws nor changes the memory',
    () async {
      await memory.save(false);
      final controller = _Controller(
        TorchState.off,
        (_) async => throw PlatformException(code: 'torch', message: 'busy'),
      );

      await expectLater(toggleScannerTorch(controller, memory), completes);

      expect(await memory.load(), isFalse);
    },
  );
}
