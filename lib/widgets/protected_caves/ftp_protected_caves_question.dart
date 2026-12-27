import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/protected_cave_names.dart';

/// The question whether protected caves may be sent to an FTP server: what
/// it means, and that the answer is kept. Shared by the run that waits on it
/// and the FTP settings, so both ask in the same words.
class _QuestionText extends StatelessWidget {
  const _QuestionText({required this.serverName, required this.titles});

  final String serverName;
  final List<String> titles;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // The settings also ask when nothing is protected any more, to change
      // an answer given earlier.
      if (titles.isEmpty)
        Text(LocServ.inst.t('ftp_protected_none'))
      else ...[
        Text(
          LocServ.inst.plural('ftp_protected_body', titles.length, {
            'count': '${titles.length}',
            'server': serverName,
          }),
        ),
        ProtectedCaveNames(titles: titles),
      ],
      const SizedBox(height: 8),
      Text(
        LocServ.inst.t('ftp_protected_hint'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

/// Asks in the settings. True sends, false only receives, null when the
/// caver left the question open.
Future<bool?> showFtpProtectedCavesDialog(
  BuildContext context, {
  required String serverName,
  required List<String> titles,
}) => showDialog<bool>(
  context: context,
  builder: (ctx) => AlertDialog(
    scrollable: true,
    title: Text(LocServ.inst.t('ftp_protected_title')),
    content: _QuestionText(serverName: serverName, titles: titles),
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

/// The same question inline, for a sync that waits on it.
class FtpProtectedCavesCard extends StatelessWidget {
  const FtpProtectedCavesCard({
    super.key,
    required this.serverName,
    required this.titles,
    required this.onAnswer,
  });

  final String serverName;
  final List<String> titles;

  /// True sends, false only receives.
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) => Card(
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
                  LocServ.inst.t('ftp_protected_title'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _QuestionText(serverName: serverName, titles: titles),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => onAnswer(false),
                  child: Text(LocServ.inst.t('ftp_protected_receive_only')),
                ),
                FilledButton(
                  onPressed: () => onAnswer(true),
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
