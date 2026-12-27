import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/protected_cave_names.dart';
import 'package:speleoloc/widgets/protected_caves/protection_unknown_notice.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Asks before [selection] leaves the phone with protected caves in it, or
/// while it is not known which caves are. True means go on: neither is so,
/// or the caver chose to export anyway.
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
  final bool complete;
  try {
    caves = await service.protectedCavesIn(selection);
    complete = await service.coverage.isComplete();
  } catch (e, st) {
    AppLogger.of(
      'ProtectedExport',
    ).warning('protected caves not checked', e, st);
    SnackBarService.showError(LocServ.inst.t('protected_check_failed'));
    return false;
  }
  if (caves.isEmpty && complete) return true;
  if (!context.mounted) return false;
  final answer = await showDialog<_Answer>(
    context: context,
    builder: (_) => _ProtectedExportDialog(
      titles: [for (final c in caves) c.title],
      marksMissing: !complete,
    ),
  );
  if (answer == null) return false;
  if (answer.putAway) {
    try {
      await service.coverage.takeAsComplete();
    } catch (e, st) {
      // The export was agreed to; the notice comes once more at worst.
      AppLogger.of('ProtectedExport').warning('notice not put away', e, st);
    }
  }
  return true;
}

/// Export anyway, and whether to put the notice of missing marks away.
typedef _Answer = ({bool putAway});

class _ProtectedExportDialog extends StatefulWidget {
  const _ProtectedExportDialog({
    required this.titles,
    required this.marksMissing,
  });

  final List<String> titles;
  final bool marksMissing;

  @override
  State<_ProtectedExportDialog> createState() => _ProtectedExportDialogState();
}

class _ProtectedExportDialogState extends State<_ProtectedExportDialog> {
  bool _putAway = false;

  @override
  Widget build(BuildContext context) {
    final titles = widget.titles;
    return AlertDialog(
      scrollable: true,
      title: Text(
        LocServ.inst.t(
          titles.isEmpty
              ? 'protection_unknown_title'
              : 'protected_export_title',
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (titles.isNotEmpty) ...[
            Text(
              LocServ.inst.plural('protected_export_body', titles.length, {
                'count': '${titles.length}',
              }),
            ),
            ProtectedCaveNames(titles: titles),
          ],
          if (widget.marksMissing)
            ProtectionUnknownNotice(
              putAway: _putAway,
              onPutAway: (value) => setState(() => _putAway = value),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(LocServ.inst.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (putAway: _putAway)),
          child: Text(LocServ.inst.t('protected_export_anyway')),
        ),
      ],
    );
  }
}
