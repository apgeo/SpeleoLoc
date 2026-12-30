import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/silexgis/silexgis_protected_caves_gate.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/protected_cave_names.dart';
import 'package:speleoloc/widgets/protected_caves/protection_unknown_notice.dart';

/// Asks the caver, from the screen that started the run, whether caves that
/// another installation protects may go to this one.
class SilexgisProtectedCavesDialogDecider
    implements SilexgisProtectedCavesDecider {
  const SilexgisProtectedCavesDialogDecider(this._context);

  /// The screen's context while it is still mounted, or null once it is gone
  /// — then nobody is asked and the caves stay.
  final BuildContext? Function() _context;

  @override
  Future<SilexgisProtectedCavesAnswer?> askToSendProtectedCaves(
    SilexgisProtectedCavesQuestion question,
  ) async {
    final context = _context();
    if (context == null) return null;
    return showDialog<SilexgisProtectedCavesAnswer>(
      context: context,
      builder: (_) => SilexgisProtectedCavesDialog(question: question),
    );
  }
}

/// "Send protected caves to this server?", for good, or for one sync while
/// marks are missing. Without names it is the general question, asked to
/// change an answer given earlier.
class SilexgisProtectedCavesDialog extends StatefulWidget {
  const SilexgisProtectedCavesDialog({super.key, required this.question});

  final SilexgisProtectedCavesQuestion question;

  @override
  State<SilexgisProtectedCavesDialog> createState() =>
      _SilexgisProtectedCavesDialogState();
}

class _SilexgisProtectedCavesDialogState
    extends State<SilexgisProtectedCavesDialog> {
  bool _putAway = false;

  void _answer({required bool send}) => Navigator.pop(context, (
    send: send,
    takeMarksAsComplete: send && _putAway,
  ));

  @override
  Widget build(BuildContext context) {
    final question = widget.question;
    final missing = question.marksMissing;
    final titles = question.titles;
    final server = {'server': question.serverName};
    return AlertDialog(
      scrollable: true,
      title: Text(
        LocServ.inst.t(
          titles.isEmpty && missing
              ? 'protection_unknown_title'
              : 'ftp_protected_title',
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (titles.isEmpty)
            Text(
              LocServ.inst.t(
                missing
                    ? 'silexgis_protected_unknown_body'
                    : 'silexgis_protected_any',
                server,
              ),
            )
          else ...[
            Text(
              LocServ.inst.plural('silexgis_protected_body', titles.length, {
                'count': '${titles.length}',
                ...server,
              }),
            ),
            ProtectedCaveNames(titles: titles),
          ],
          if (missing) ...[
            const SizedBox(height: 8),
            ProtectionUnknownNotice(
              putAway: _putAway,
              onPutAway: (value) => setState(() => _putAway = value),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            LocServ.inst.t(
              missing
                  ? 'silexgis_protected_unknown_hint'
                  : 'silexgis_protected_hint',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => _answer(send: false),
          child: Text(
            LocServ.inst.t(
              missing ? 'ftp_protected_not_now' : 'silexgis_protected_keep',
            ),
          ),
        ),
        FilledButton(
          onPressed: () => _answer(send: true),
          child: Text(LocServ.inst.t('ftp_protected_send')),
        ),
      ],
    );
  }
}
