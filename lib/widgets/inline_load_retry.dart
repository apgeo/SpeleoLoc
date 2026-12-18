import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// A one-line "could not be read" notice with a retry button, for a part of
/// a form or page whose data failed to load while the rest still works.
///
/// The text is fixed and generic for the same reason as in
/// [LoadErrorView]: the exception text can carry stored values.
class InlineLoadRetry extends StatelessWidget {
  const InlineLoadRetry({
    super.key,
    required this.onRetry,
    this.padding = EdgeInsets.zero,
  });

  final VoidCallback onRetry;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Icon(
            Icons.error_outline,
            size: 18,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              LocServ.inst.t('load_failed_message'),
              style: const TextStyle(fontSize: 13),
            ),
          ),
          TextButton(onPressed: onRetry, child: Text(LocServ.inst.t('retry'))),
        ],
      ),
    );
  }
}
