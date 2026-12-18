import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/start_trip/trip_readiness_card.dart';

/// Asks for the title of a new trip in [caveTitle], with the readiness card
/// under it. Every way of starting a trip — the cave's menu, the trip list,
/// an entrance scan — asks through here, so the checks before going down are
/// the same whichever way the caver comes.
///
/// Returns the title to start the trip with ([suggestedTitle] when the field
/// was emptied), or null when the caver cancelled. Nothing on the card holds
/// Start back.
Future<String?> showStartTripDialog(
  BuildContext context, {
  required String caveTitle,
  required String suggestedTitle,
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      StartTripDialog(caveTitle: caveTitle, suggestedTitle: suggestedTitle),
);

class StartTripDialog extends StatefulWidget {
  const StartTripDialog({
    super.key,
    required this.caveTitle,
    required this.suggestedTitle,
  });

  final String caveTitle;
  final String suggestedTitle;

  @override
  State<StartTripDialog> createState() => _StartTripDialogState();
}

class _StartTripDialogState extends State<StartTripDialog> {
  late final TextEditingController _title = TextEditingController(
    text: widget.suggestedTitle,
  );

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _start() {
    final entered = _title.text.trim();
    Navigator.pop(context, entered.isEmpty ? widget.suggestedTitle : entered);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.caveTitle.isEmpty
            ? LocServ.inst.t('trip_name_dialog_title')
            : LocServ.inst.t('trip_start_dialog_title', {
                'cave': widget.caveTitle,
              }),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Not focused on open: the title is already filled in, and a
            // keyboard would cover the checks below it.
            TextField(
              key: const ValueKey('start_trip_title'),
              controller: _title,
              decoration: InputDecoration(
                labelText: LocServ.inst.t('trip_title_hint'),
              ),
            ),
            const SizedBox(height: 8),
            const TripReadinessCard(),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('start_trip_cancel'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.pop(context),
          child: Text(LocServ.inst.t('cancel')),
        ),
        FilledButton(
          key: const ValueKey('start_trip_start'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _start,
          child: Text(LocServ.inst.t('trip_start')),
        ),
      ],
    );
  }
}
