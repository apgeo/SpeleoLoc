import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Asks for a place's code by hand and returns it trimmed, or `null` when
/// the caver cancelled or typed nothing. The same dialog serves the manual
/// search and the scanner's Type code, so a half-readable label is typed
/// the same way wherever the caver is.
Future<String?> showManualQrCodeDialog(BuildContext context) async {
  final typed = await showDialog<String>(
    context: context,
    builder: (_) => const _ManualQrCodeDialog(),
  );
  return typed == null || typed.isEmpty ? null : typed;
}

/// Owns its text controller, so the field outlives the call that opened it
/// for as long as the closing animation still draws it.
class _ManualQrCodeDialog extends StatefulWidget {
  const _ManualQrCodeDialog();

  @override
  State<_ManualQrCodeDialog> createState() => _ManualQrCodeDialogState();
}

class _ManualQrCodeDialogState extends State<_ManualQrCodeDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(LocServ.inst.t('manual_qr_search')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: LocServ.inst.t('qr_code_identifier'),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(LocServ.inst.t('cancel')),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: Text(LocServ.inst.t('search_place_by_qr_code_by_identifier')),
        ),
      ],
    );
  }
}
