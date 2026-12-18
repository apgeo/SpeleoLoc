import 'package:speleoloc/material.dart';

/// How a readiness line reads at a glance. The icon carries it as much as
/// the colour, and the line's words say it outright.
enum ReadinessLevel { ok, attention, neutral }

/// One line of the start-trip card: a state, in words, and when something
/// can be done about it, the fix. The whole line answers a tap, not only the
/// button, so a gloved finger cannot miss it.
class ReadinessLine extends StatelessWidget {
  const ReadinessLine({
    super.key,
    required this.level,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final ReadinessLevel level;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, color) = switch (level) {
      ReadinessLevel.ok => (Icons.check_circle, scheme.primary),
      ReadinessLevel.attention => (Icons.error, scheme.error),
      ReadinessLevel.neutral => (
        Icons.remove_circle_outline,
        scheme.onSurfaceVariant,
      ),
    };
    final action = actionLabel;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyLarge?.copyWith(fontSize: 15),
            ),
          ),
          if (action != null && onAction != null)
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onAction,
              child: Text(action),
            ),
        ],
      ),
    );
    if (onAction == null) return row;
    return InkWell(onTap: onAction, child: row);
  }
}
