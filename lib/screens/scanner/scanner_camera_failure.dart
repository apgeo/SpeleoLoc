import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speleoloc/utils/localization.dart';

/// Shown in place of the camera when it could not start although the
/// permission was given: another app holding the camera, a driver fault, a
/// permission revoked meanwhile. The library's own view names an error code
/// and offers nothing to do; underground the caver needs a way on, which is
/// typing the code.
class ScannerCameraFailure extends StatelessWidget {
  const ScannerCameraFailure({
    super.key,
    required this.error,
    required this.onRetry,
    this.onTypeCode,
  });

  final MobileScannerException error;

  /// Starts the camera again; offered only when another try can help.
  final VoidCallback onRetry;

  /// Null where the scanner was not opened to look a place up, and a typed
  /// code would mean nothing.
  final VoidCallback? onTypeCode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    final unsupported = error.errorCode == MobileScannerErrorCode.unsupported;
    return ColoredBox(
      color: scheme.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.no_photography_outlined,
                size: 64,
                color: scheme.error,
              ),
              const SizedBox(height: 16),
              Text(
                LocServ.inst.t('scanner_camera_failed_title'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                LocServ.inst.t(switch ((denied, unsupported)) {
                  (true, _) => 'scanner_camera_failed_permission',
                  (_, true) => 'scanner_camera_unsupported',
                  _ => 'scanner_camera_failed_body',
                }),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 24),
              if (onTypeCode != null)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(200, 56),
                  ),
                  onPressed: onTypeCode,
                  icon: const Icon(Icons.keyboard),
                  label: Text(LocServ.inst.t('scanner_type_code')),
                ),
              if (!denied && !unsupported) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(200, 48),
                  ),
                  onPressed: onRetry,
                  child: Text(LocServ.inst.t('retry')),
                ),
              ],
              if (denied) ...[
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(200, 48),
                  ),
                  onPressed: () => unawaited(openAppSettings()),
                  child: Text(LocServ.inst.t('open_settings')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
