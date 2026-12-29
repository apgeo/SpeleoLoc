import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_protected_caves_gate.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/silexgis_protected_caves_question.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// What the caver decided about sending this installation caves that another
/// one protects, with a way to change it. Nothing before a sync has asked.
class SilexgisProtectedCavesNote extends ConsumerStatefulWidget {
  const SilexgisProtectedCavesNote({super.key, required this.profile});

  final SilexgisProfile profile;

  @override
  ConsumerState<SilexgisProtectedCavesNote> createState() =>
      _SilexgisProtectedCavesNoteState();
}

class _SilexgisProtectedCavesNoteState
    extends ConsumerState<SilexgisProtectedCavesNote> {
  static final _log = AppLogger.of('SilexgisProtectedCavesNote');

  bool? _answer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final answer = await ref
          .read(silexgisProtectedCavesConsentProvider)
          .answerFor(widget.profile.profileUuid);
      if (mounted) setState(() => _answer = answer);
    } catch (e, st) {
      // The sync itself goes by the stored answer, not by this note.
      _log.warning('answer not read', e, st);
    }
  }

  Future<void> _change() async {
    final answer = await showDialog<SilexgisProtectedCavesAnswer>(
      context: context,
      builder: (_) => SilexgisProtectedCavesDialog(
        question: SilexgisProtectedCavesQuestion(
          serverName: widget.profile.displayName,
          titles: const [],
          marksMissing: false,
        ),
      ),
    );
    if (answer == null || !mounted) return;
    try {
      await ref
          .read(silexgisProtectedCavesConsentProvider)
          .remember(widget.profile.profileUuid, send: answer.send);
      if (mounted) setState(() => _answer = answer.send);
    } catch (e, st) {
      _log.warning('answer not stored', e, st);
      SnackBarService.showError(LocServ.inst.t('ftp_protected_save_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    // A sync may have asked meanwhile.
    ref.listen<bool>(
      silexgisSyncControllerProvider.select((c) => c.progress.isRunning),
      (wasRunning, running) {
        if (wasRunning == true && !running) unawaited(_load());
      },
    );
    final answer = _answer;
    if (answer == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        children: [
          const Icon(Icons.shield_outlined, size: 20, color: Colors.orange),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              LocServ.inst.t(
                answer
                    ? 'silexgis_protected_note_send'
                    : 'silexgis_protected_note_keep',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          TextButton(
            onPressed: () => unawaited(_change()),
            child: Text(LocServ.inst.t('ftp_protected_change')),
          ),
        ],
      ),
    );
  }
}
