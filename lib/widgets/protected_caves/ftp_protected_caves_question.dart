import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_progress.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/protected_cave_names.dart';
import 'package:speleoloc/widgets/protected_caves/protection_unknown_notice.dart';

/// How many protected caves would go to an FTP server, and who may then learn
/// where they are. Shared by the run that waits on the answer and the FTP
/// settings, so both ask in the same words.
class _CavesText extends StatelessWidget {
  const _CavesText({required this.serverName, required this.titles});

  final String serverName;
  final List<String> titles;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        LocServ.inst.plural('ftp_protected_body', titles.length, {
          'count': '${titles.length}',
          'server': serverName,
        }),
      ),
      ProtectedCaveNames(titles: titles),
    ],
  );
}

/// What becomes of the answer.
class _HintText extends StatelessWidget {
  const _HintText(this.textKey);

  final String textKey;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(
      LocServ.inst.t(textKey),
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}

/// Asks in the settings, for good. True sends, false only receives, null when
/// the caver left the question open.
Future<bool?> showFtpProtectedCavesDialog(
  BuildContext context, {
  required String serverName,
  required List<String> titles,
}) => showDialog<bool>(
  context: context,
  builder: (ctx) => AlertDialog(
    scrollable: true,
    title: Text(LocServ.inst.t('ftp_protected_title')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Also asked when nothing is known to be protected, to change an
        // answer given earlier.
        if (titles.isEmpty)
          Text(LocServ.inst.t('ftp_protected_none'))
        else
          _CavesText(serverName: serverName, titles: titles),
        const _HintText('ftp_protected_hint'),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(ctx, false),
        child: Text(LocServ.inst.t('ftp_protected_receive_only')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(ctx, true),
        child: Text(LocServ.inst.t('ftp_protected_send')),
      ),
    ],
  ),
);

/// The question a sync waits on, inline. While marks are missing the answer
/// is for that sync only, and the card says so.
class FtpProtectedCavesCard extends StatefulWidget {
  const FtpProtectedCavesCard({
    super.key,
    required this.question,
    required this.onAnswer,
  });

  final FtpPendingProtectedCaves question;
  final ValueChanged<FtpProtectedCavesAnswer> onAnswer;

  @override
  State<FtpProtectedCavesCard> createState() => _FtpProtectedCavesCardState();
}

class _FtpProtectedCavesCardState extends State<FtpProtectedCavesCard> {
  bool _putAway = false;

  void _answer({required bool send}) =>
      widget.onAnswer((send: send, takeMarksAsComplete: send && _putAway));

  @override
  Widget build(BuildContext context) {
    final question = widget.question;
    final missing = question.marksMissing;
    return Card(
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Colors.orange),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.shield_outlined, color: Colors.orange),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    LocServ.inst.t(
                      question.titles.isEmpty
                          ? 'protection_unknown_title'
                          : 'ftp_protected_title',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (question.titles.isEmpty)
              Text(
                LocServ.inst.t('ftp_protection_unknown_body', {
                  'server': question.serverName,
                }),
              )
            else
              _CavesText(
                serverName: question.serverName,
                titles: question.titles,
              ),
            if (missing) ...[
              const SizedBox(height: 8),
              ProtectionUnknownNotice(
                putAway: _putAway,
                onPutAway: (value) => setState(() => _putAway = value),
              ),
            ],
            _HintText(
              missing ? 'ftp_protection_unknown_hint' : 'ftp_protected_hint',
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => _answer(send: false),
                    child: Text(
                      LocServ.inst.t(
                        missing
                            ? 'ftp_protected_not_now'
                            : 'ftp_protected_receive_only',
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: () => _answer(send: true),
                    child: Text(LocServ.inst.t('ftp_protected_send')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
