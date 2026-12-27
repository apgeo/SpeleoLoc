import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Says that marks are missing, so a cave not named as protected may still
/// be. Nothing but a sync with the club server settles that, so a caver who
/// has none any more can put the notice away for good.
class ProtectionUnknownNotice extends StatelessWidget {
  const ProtectionUnknownNotice({
    super.key,
    required this.putAway,
    required this.onPutAway,
  });

  final bool putAway;
  final ValueChanged<bool> onPutAway;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(LocServ.inst.t('protection_unknown')),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          LocServ.inst.t('protection_unknown_put_away'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        value: putAway,
        onChanged: (value) => onPutAway(value ?? false),
      ),
    ],
  );
}
