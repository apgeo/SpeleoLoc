import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/localization.dart';

/// Asks for a document's new title, starting from [currentTitle]. Resolves
/// to the trimmed title when saved, or null on cancel.
Future<String?> showRenameDocumentDialog(
  BuildContext context, {
  required String currentTitle,
}) => showDialog<String>(
  context: context,
  builder: (_) => RenameDocumentDialog(currentTitle: currentTitle),
);

/// The rename dialog itself. It owns its text field: a controller disposed
/// by the caller right after `showDialog` returns would still be drawn by
/// the closing animation.
class RenameDocumentDialog extends StatefulWidget {
  const RenameDocumentDialog({super.key, required this.currentTitle});

  final String currentTitle;

  @override
  State<RenameDocumentDialog> createState() => _RenameDocumentDialogState();
}

class _RenameDocumentDialogState extends State<RenameDocumentDialog> {
  static const int _maxLength = IDocumentationRepository.maxTitleLength;

  late final TextEditingController _controller = TextEditingController(
    text: widget.currentTitle,
  );
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) return LocServ.inst.t('title_required');
    // Counted as the repository counts, so a title the field lets through
    // is never refused on save.
    if (trimmed.runes.length > _maxLength) {
      return LocServ.inst.t('document_title_too_long', {'max': '$_maxLength'});
    }
    return null;
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.pop(context, _controller.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(LocServ.inst.t('rename_document_title')),
    content: Form(
      key: _formKey,
      child: TextFormField(
        controller: _controller,
        autofocus: true,
        maxLength: _maxLength,
        decoration: InputDecoration(labelText: LocServ.inst.t('title')),
        validator: _validate,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(LocServ.inst.t('cancel')),
      ),
      TextButton(onPressed: _save, child: Text(LocServ.inst.t('save'))),
    ],
  );
}
