import 'package:speleoloc/material.dart';

/// Heading above a group of entries on the main settings page. Announced as
/// a heading to screen readers; [danger] marks the group that deletes or
/// replaces data by colouring it in the error colour.
class SettingsGroupHeader extends StatelessWidget {
  const SettingsGroupHeader({
    super.key,
    required this.title,
    this.danger = false,
  });

  final String title;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: danger ? scheme.error : scheme.primary,
          ),
        ),
      ),
    );
  }
}
