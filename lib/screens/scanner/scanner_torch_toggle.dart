import 'dart:async';

import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:speleoloc/services/scanner_torch_memory.dart';
import 'package:speleoloc/utils/app_logger.dart';

final _log = AppLogger.of('ScannerTorch');

/// Switches the scanner's torch and remembers the state it ended in.
///
/// The camera reports the new torch state later, as an event, and not at
/// all when the switch did not happen; remembering the state asked for
/// would let the next scan start with a torch the caver never had. Waits
/// up to [settle] for that report.
///
/// A torch that cannot be switched is not worth an error over the camera:
/// the button simply shows the torch as it still is.
Future<void> toggleScannerTorch(
  MobileScannerController controller,
  ScannerTorchMemory? memory, {
  Duration settle = const Duration(seconds: 1),
}) async {
  final before = controller.value.torchState;
  if (before == TorchState.unavailable) return;
  try {
    await controller.toggleTorch();
    final after = await _stateOnceChanged(controller, before, settle);
    if (after == TorchState.on || after == TorchState.off) {
      await memory?.save(after == TorchState.on);
    }
  } catch (e, st) {
    _log.warning('Switching or remembering the torch failed', e, st);
  }
}

Future<TorchState> _stateOnceChanged(
  MobileScannerController controller,
  TorchState before,
  Duration settle,
) async {
  if (controller.value.torchState != before) return controller.value.torchState;
  final changed = Completer<void>();
  void onChange() {
    if (controller.value.torchState != before && !changed.isCompleted) {
      changed.complete();
    }
  }

  controller.addListener(onChange);
  try {
    await changed.future.timeout(settle, onTimeout: () {});
  } finally {
    controller.removeListener(onChange);
  }
  return controller.value.torchState;
}
