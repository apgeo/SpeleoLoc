import 'package:flutter/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Shown in place of a page's content when its data could not be read.
///
/// The message is deliberately generic: the exception text can carry names
/// and values from the stored data, so it goes to the log, not to the screen.
class LoadErrorView extends StatelessWidget {
  const LoadErrorView({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(
              LocServ.inst.t('load_failed_message'),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: onRetry,
              child: Text(LocServ.inst.t('retry')),
            ),
          ],
        ),
      ),
    );
  }
}
