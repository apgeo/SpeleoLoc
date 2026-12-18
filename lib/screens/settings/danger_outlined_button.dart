import 'package:speleoloc/material.dart';

/// An outlined button in the error colour, for actions that delete or
/// replace data. The outline and colour set it apart from the plain filled
/// buttons beside it, so it is not pressed by mistake with a gloved thumb.
class DangerOutlinedButton extends StatelessWidget {
  const DangerOutlinedButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
  });

  final VoidCallback onPressed;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: error,
        side: BorderSide(color: error, width: 1.5),
        minimumSize: const Size.fromHeight(48),
      ),
      onPressed: onPressed,
      icon: Icon(icon),
      label: Text(label),
    );
  }
}
