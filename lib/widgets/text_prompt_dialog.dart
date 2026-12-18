import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Asks for one line of text. Resolves to the trimmed text when confirmed
/// (by the button or the keyboard's submit key), or null on cancel.
///
/// The dialog owns its text field: a controller disposed by the caller right
/// after `showDialog` returns would still be drawn by the closing animation.
Future<String?> showTextPromptDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  String initialText = '',
  bool submitOnEnter = false,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextPromptDialog(
    title: title,
    label: label,
    confirmLabel: confirmLabel,
    initialText: initialText,
    submitOnEnter: submitOnEnter,
  ),
);

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    required this.initialText,
    required this.submitOnEnter,
  });

  final String title;
  final String label;
  final String confirmLabel;
  final String initialText;
  final bool submitOnEnter;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: InputDecoration(labelText: widget.label),
      onSubmitted: widget.submitOnEnter ? (_) => _confirm() : null,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(LocServ.inst.t('cancel')),
      ),
      TextButton(onPressed: _confirm, child: Text(widget.confirmLabel)),
    ],
  );
}
