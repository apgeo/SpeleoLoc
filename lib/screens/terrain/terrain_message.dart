import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// What stands in the place of the 3D terrain when it cannot be shown: why,
/// and what to do about it.
class TerrainMessage extends StatelessWidget {
  const TerrainMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.isError = false,
    this.actions = const [],
    this.below,
  });

  final IconData icon;
  final String title;
  final String text;
  final bool isError;

  /// Beside the way back, which is always there.
  final List<Widget> actions;

  /// Shown under it all, over the full width.
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 48,
                color: isError
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(text, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: Text(LocServ.inst.t('back')),
                  ),
                  ...actions,
                ],
              ),
              if (below case final below?) ...[
                const SizedBox(height: 16),
                below,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
