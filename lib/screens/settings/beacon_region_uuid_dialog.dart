import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/beacon/bp1003_advertisement_parser.dart';
import 'package:speleoloc/utils/localization.dart';

/// Asks for a proximity UUID to range. Resolves to the trimmed text when
/// confirmed, or null on cancel; checking its form is left to the caller.
///
/// The dialog owns its text field: a controller disposed by the caller right
/// after `showDialog` returns would still be drawn by the closing animation.
Future<String?> showBeaconRegionUuidDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (_) => const _BeaconRegionUuidDialog(),
    );

class _BeaconRegionUuidDialog extends StatefulWidget {
  const _BeaconRegionUuidDialog();

  @override
  State<_BeaconRegionUuidDialog> createState() =>
      _BeaconRegionUuidDialogState();
}

class _BeaconRegionUuidDialogState extends State<_BeaconRegionUuidDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(LocServ.inst.t('beacon_lab_add_uuid')),
    content: TextField(
      controller: _controller,
      autofocus: true,
      // An example of the expected form, gone once typing starts, so it is
      // not mistaken for a value already entered.
      decoration: const InputDecoration(
        hintText: honeyCommDefaultProximityUuid,
        border: OutlineInputBorder(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(LocServ.inst.t('cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: Text(LocServ.inst.t('ok')),
      ),
    ],
  );
}
