import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';

/// Asks before an imported MBTiles file is deleted. The file may have been
/// a large download made before going out of signal, so keeping it is the
/// answer a stray tap or a dismissed dialog gives.
Future<bool> showMbTilesDeleteDialog(
  BuildContext context, {
  required String name,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => MbTilesDeleteDialog(name: name),
  );
  return confirmed ?? false;
}

class MbTilesDeleteDialog extends StatelessWidget {
  const MbTilesDeleteDialog({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    return AlertDialog(
      title: Text(loc.t('map_mbtiles_delete_title').replaceAll('{name}', name)),
      content: Text(loc.t('map_mbtiles_delete_message')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(loc.t('cancel')),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: Text(loc.t('map_mbtiles_delete_confirm')),
        ),
      ],
    );
  }
}
