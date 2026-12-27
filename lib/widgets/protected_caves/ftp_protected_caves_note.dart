import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/ftp_protected_caves_question.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// What happens to protected caves on one FTP server, under its entry in the
/// settings, with a way to change it. Nothing while the phone holds no
/// protected cave and nothing was ever answered.
///
/// While marks are missing a yes is not taken here: it would be for good, and
/// about caves nobody has named yet. Each sync asks instead.
class FtpProtectedCavesNote extends ConsumerStatefulWidget {
  const FtpProtectedCavesNote({
    super.key,
    required this.profile,
    this.askNow = false,
  });

  final FtpProfile profile;

  /// Asks as soon as the state is known, when there is something to ask: the
  /// server was just set up.
  final bool askNow;

  @override
  ConsumerState<FtpProtectedCavesNote> createState() =>
      _FtpProtectedCavesNoteState();
}

class _FtpProtectedCavesNoteState extends ConsumerState<FtpProtectedCavesNote> {
  bool? _answer;
  List<String> _titles = const [];
  bool _marksMissing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final service = ref.read(protectedCavesServiceProvider);
      final (answer, caves, complete) = await (
        ref.read(ftpProtectedCavesConsentProvider).answerFor(widget.profile),
        service.protectedCavesIn(const LeavingEverything()),
        service.coverage.isComplete(),
      ).wait;
      if (!mounted) return;
      setState(() {
        _answer = answer;
        _titles = [for (final cave in caves) cave.title];
        _marksMissing = !complete;
      });
    } on Object catch (e, st) {
      // The sync itself checks again before it sends anything.
      AppLogger.of(
        'FtpProtectedCavesNote',
      ).warning('protected caves not checked', e, st);
      return;
    }
    if (widget.askNow &&
        _answer == null &&
        _titles.isNotEmpty &&
        !_marksMissing) {
      await _ask();
    }
  }

  Future<void> _ask() async {
    final send = await showFtpProtectedCavesDialog(
      context,
      serverName: widget.profile.displayName,
      titles: _titles,
    );
    if (send == null || !mounted) return;
    try {
      await ref
          .read(ftpProtectedCavesConsentProvider)
          .remember(widget.profile, send: send);
      if (mounted) setState(() => _answer = send);
    } catch (e, st) {
      AppLogger.of('FtpProtectedCavesNote').warning('answer not stored', e, st);
      SnackBarService.showError(LocServ.inst.t('ftp_protected_save_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_answer == null && _titles.isEmpty && !_marksMissing) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        children: [
          const Icon(Icons.shield_outlined, size: 20, color: Colors.orange),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              LocServ.inst.t(switch (_answer) {
                true => 'ftp_protected_note_send',
                false when _titles.isNotEmpty || !_marksMissing =>
                  'ftp_protected_note_receive_only',
                _ when _marksMissing => 'ftp_protection_unknown_note',
                false => 'ftp_protected_note_receive_only',
                null => 'ftp_protected_note_open',
              }),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (!_marksMissing || _answer == true)
            TextButton(
              onPressed: () => unawaited(_ask()),
              child: Text(
                LocServ.inst.t(
                  _answer == null
                      ? 'ftp_protected_choose'
                      : 'ftp_protected_change',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
