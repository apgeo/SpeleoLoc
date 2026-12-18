import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// A configuration key and the value typed for it. The key is trimmed; the
/// value is kept exactly as typed.
typedef DebugConfigEntry = ({String key, String value});

/// Asks for a configuration value. With [fixedKey] only the value of that
/// key is edited; without it the key is asked for too. Resolves to null on
/// cancel.
///
/// The dialog owns its text fields: controllers disposed by the caller right
/// after `showDialog` returns would still be drawn by the closing animation.
Future<DebugConfigEntry?> showDebugConfigDialog(
  BuildContext context, {
  String? fixedKey,
  String initialValue = '',
}) => showDialog<DebugConfigEntry>(
  context: context,
  builder: (_) =>
      _DebugConfigDialog(fixedKey: fixedKey, initialValue: initialValue),
);

class _DebugConfigDialog extends StatefulWidget {
  const _DebugConfigDialog({
    required this.fixedKey,
    required this.initialValue,
  });

  final String? fixedKey;
  final String initialValue;

  @override
  State<_DebugConfigDialog> createState() => _DebugConfigDialogState();
}

class _DebugConfigDialogState extends State<_DebugConfigDialog> {
  late final TextEditingController _key = TextEditingController();
  late final TextEditingController _value = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _key.dispose();
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fixedKey = widget.fixedKey;
    final valueField = TextField(
      controller: _value,
      decoration: InputDecoration(
        labelText: LocServ.inst.t('debug_info_config_value'),
        border: const OutlineInputBorder(),
      ),
      maxLines: null,
      keyboardType: TextInputType.multiline,
    );
    return AlertDialog(
      title: Text(fixedKey ?? LocServ.inst.t('debug_info_add_config')),
      content: fixedKey != null
          ? valueField
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: _key,
                  decoration: InputDecoration(
                    labelText: LocServ.inst.t('debug_info_config_key'),
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                valueField,
              ],
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(LocServ.inst.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop<DebugConfigEntry>(context, (
            key: fixedKey ?? _key.text.trim(),
            value: _value.text,
          )),
          child: Text(LocServ.inst.t('save')),
        ),
      ],
    );
  }
}
