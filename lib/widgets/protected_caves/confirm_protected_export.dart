import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/protected_cave_names.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Asks before [selection] leaves the phone with protected caves in it. True
/// means go on: none is in it, or the caver chose to export anyway.
///
/// Every export a caver starts by hand goes through here before it asks
/// where to save. When the check itself fails the export stops: going on
/// would pass for "nothing protected in it".
Future<bool> confirmProtectedExport(
  BuildContext context,
  ProtectedCavesService service,
  LeavingSelection selection,
) async {
  final List<ProtectedCave> caves;
  try {
    caves = await service.protectedCavesIn(selection);
  } catch (e, st) {
    AppLogger.of(
      'ProtectedExport',
    ).warning('protected caves not checked', e, st);
    SnackBarService.showError(LocServ.inst.t('protected_check_failed'));
    return false;
  }
  if (caves.isEmpty) return true;
  if (!context.mounted) return false;
  final export = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(LocServ.inst.t('protected_export_title')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            LocServ.inst.plural('protected_export_body', caves.length, {
              'count': '${caves.length}',
            }),
          ),
          ProtectedCaveNames(titles: [for (final c in caves) c.title]),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(LocServ.inst.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(LocServ.inst.t('protected_export_anyway')),
        ),
      ],
    ),
  );
  return export ?? false;
}
