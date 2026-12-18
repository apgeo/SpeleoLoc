import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// A confirmation for an action that replaces the data on the device, with
/// a way to save a copy of it first.
///
/// [exportCopy] runs the app's existing export. The dialog stays open
/// afterwards, so the caver exports, reads the question again and then
/// answers it; the result is only ever the user's answer, `true` for yes.
/// [exportCopy] reports its own failures — the dialog only keeps the button
/// from being pressed twice while the export is running.
class ConfirmWithExportDialog extends StatefulWidget {
  const ConfirmWithExportDialog({
    super.key,
    required this.text,
    required this.exportCopy,
  });

  final String text;
  final Future<void> Function() exportCopy;

  @override
  State<ConfirmWithExportDialog> createState() =>
      _ConfirmWithExportDialogState();
}

class _ConfirmWithExportDialogState extends State<ConfirmWithExportDialog> {
  bool _exporting = false;

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      await widget.exportCopy();
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(LocServ.inst.t('confirm')),
      content: Text(widget.text),
      actions: [
        TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _exporting ? null : _export,
          icon: const Icon(Icons.upload_file),
          label: Text(LocServ.inst.t('export_copy_first')),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: () => Navigator.pop(context, false),
          child: Text(LocServ.inst.t('cancel')),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: () => Navigator.pop(context, true),
          child: Text(LocServ.inst.t('yes')),
        ),
      ],
    );
  }
}
