import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/scanner/scan_verdict.dart';
import 'package:speleoloc/screens/scanner_page.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Opens the camera scanner and returns the code it read, or `null` when the
/// user backed out or the camera may not be used.
///
/// Every place that starts a scan goes through here so that a denied camera
/// permission always ends in an explanation (and a way to the system
/// settings when the denial is permanent) instead of the scanner library's
/// bare error view.
///
/// [onCode], [title] and [hint] are passed to [ScannerPage]: with [onCode]
/// the scanner stays open until a verdict says it is done, and the code
/// returned is the one it closed on.
Future<String?> openQrScanner(
  BuildContext context, {
  ScanCodeHandler? onCode,
  String? title,
  String? hint,
}) async {
  // A gloved tap often lands twice, and the second arrives while the first
  // is still asking about the camera; whichever button started it, no
  // scanner opens over a scanner. A page opened over the scanner may still
  // start its own scan.
  final navigator = Navigator.of(context);
  final showing = _scanners[navigator];
  if (showing != null && showing.blocksAnother) return null;
  final scanner = _OpenScanner();
  _scanners[navigator] = scanner;
  try {
    return await _open(
      context,
      scanner,
      onCode: onCode,
      title: title,
      hint: hint,
    );
  } finally {
    if (identical(_scanners[navigator], scanner)) _scanners[navigator] = null;
  }
}

/// The name the scanner's route carries, for whoever must not open a page
/// or another scanner over it.
const String qrScannerRouteName = 'qr_scanner';

/// Kept per navigator: a navigator torn down with its scanner still open
/// never completes the scanner's route, and must not block the next one.
final _scanners = Expando<_OpenScanner>();

class _OpenScanner {
  /// Null while the camera permission is being asked for.
  Route<void>? route;

  bool get blocksAnother => route?.isCurrent ?? true;
}

Future<String?> _open(
  BuildContext context,
  _OpenScanner scanner, {
  required ScanCodeHandler? onCode,
  required String? title,
  required String? hint,
}) async {
  var status = await Permission.camera.status;
  if (!status.isGranted) {
    status = await Permission.camera.request();
  }
  if (!context.mounted) return null;

  if (status.isGranted) {
    final torchMemory = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(scannerTorchMemoryProvider);
    String? scannedCode;
    final route = MaterialPageRoute<void>(
      settings: const RouteSettings(name: qrScannerRouteName),
      builder: (_) => ScannerPage(
        onScan: (code) => scannedCode = code,
        onCode: onCode,
        title: title,
        hint: hint,
        torchMemory: torchMemory,
      ),
    );
    scanner.route = route;
    await Navigator.push<void>(context, route);
    return scannedCode;
  }

  if (status.isPermanentlyDenied) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('permission_required')),
        content: Text(LocServ.inst.t('camera_permission_required')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () {
              openAppSettings();
              Navigator.of(ctx).pop();
            },
            child: Text(LocServ.inst.t('open_settings')),
          ),
        ],
      ),
    );
  } else {
    SnackBarService.showWarning(LocServ.inst.t('camera_permission_denied'));
  }
  return null;
}
