import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speleoloc/utils/localization.dart';

/// What the scanner shows in place of the camera picture when the camera
/// cannot be used, in the app's words and with the one thing that can help:
/// the system settings for a refused permission, another try for a camera
/// that failed to start. The scanner library's own error view is English
/// and offers neither.
class ScannerCameraError extends StatelessWidget {
  const ScannerCameraError({
    super.key,
    required this.errorCode,
    required this.onRetry,
  });

  final MobileScannerErrorCode errorCode;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (String messageKey, Widget? action) = switch (errorCode) {
      MobileScannerErrorCode.permissionDenied => (
        'camera_permission_denied',
        FilledButton(
          onPressed: openAppSettings,
          child: Text(LocServ.inst.t('open_settings')),
        ),
      ),
      MobileScannerErrorCode.unsupported => (
        'scanner_camera_unsupported',
        null,
      ),
      _ => (
        'scanner_camera_failed',
        FilledButton(onPressed: onRetry, child: Text(LocServ.inst.t('retry'))),
      ),
    };
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.no_photography_outlined,
                size: 48,
                color: Theme.of(context).colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(LocServ.inst.t(messageKey), textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: 16), action],
            ],
          ),
        ),
      ),
    );
  }
}
