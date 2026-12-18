import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/scanner/scan_verdict.dart';
import 'package:speleoloc/utils/localization.dart';

/// Why the last code led nowhere, over the running camera, with Retry.
///
/// Reading stays paused until Retry, so a bad label still in view does not
/// repeat the same message many times a second. Text and buttons are sized
/// for gloves and a headlamp: the panel is read at arm's length in the dark.
class ScanRetryPanel extends StatelessWidget {
  const ScanRetryPanel({
    super.key,
    required this.retry,
    required this.onRetry,
    required this.onAction,
  });

  final ScanRetry retry;
  final VoidCallback onRetry;

  /// Runs [ScanRetry.action]; only called when the verdict has one.
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final action = retry.action;
    return Material(
      key: const ValueKey('scan_retry_panel'),
      color: scheme.errorContainer,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: scheme.onErrorContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    retry.message,
                    style: TextStyle(
                      fontSize: 16,
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (action != null)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: onAction,
                    child: Text(action.label),
                  ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: Text(LocServ.inst.t('retry')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
