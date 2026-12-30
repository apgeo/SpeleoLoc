import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/silexgis_after_sync_hint.dart';
import 'package:speleoloc/screens/settings/silexgis_decision_card.dart';
import 'package:speleoloc/screens/settings/silexgis_use_server_dialog.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_decision.dart';
import 'package:speleoloc/services/silexgis/silexgis_decisions_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/silexgis_server_text.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// What an installation did not write and only the caver can settle, for
/// every section: rows a reviewer turned down or that failed when written,
/// items that met a later version on the server, and pins whose place another
/// pin already marks.
///
/// Nothing is decided for the caver: until they choose, each item stays on
/// the device as they left it and is not sent again.
class SilexgisDecisionsPage extends ConsumerStatefulWidget {
  const SilexgisDecisionsPage({super.key});

  @override
  ConsumerState<SilexgisDecisionsPage> createState() =>
      _SilexgisDecisionsPageState();
}

class _SilexgisDecisionsPageState extends ConsumerState<SilexgisDecisionsPage>
    with AppBarMenuMixin<SilexgisDecisionsPage> {
  SilexgisProfile? _profile;
  List<SilexgisDecision> _decisions = const <SilexgisDecision>[];
  bool _loading = true;
  bool _loadFailed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  SilexgisDecisionsService get _service =>
      ref.read(silexgisDecisionsServiceProvider);

  Future<void> _reload() async {
    final SilexgisProfile? profile;
    final List<SilexgisDecision> decisions;
    try {
      profile = await ref
          .read(silexgisProfileRepositoryProvider)
          .getDefaultProfile();
      decisions = profile == null
          ? const <SilexgisDecision>[]
          : await _service.decisions(profile.profileUuid);
    } catch (e, st) {
      log.warning('listing the SilexGIS decisions failed', e, st);
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _profile = profile;
      _decisions = decisions;
      _loadFailed = false;
      _loading = false;
    });
  }

  void _retry() {
    setState(() {
      _loadFailed = false;
      _loading = true;
    });
    unawaited(_reload());
  }

  /// A run builds what it sends from the held entries and settles them with
  /// its answers; a choice made in between would be undone by those answers,
  /// or undo them.
  bool get _runInProgress =>
      ref.read(silexgisSyncControllerProvider).progress.isRunning;

  Future<void> _act(Future<String?> Function(SilexgisProfile) action) async {
    final profile = _profile;
    if (profile == null || _busy) return;
    // A run may have started while a confirmation was open.
    if (_runInProgress) {
      SnackBarService.showInfo(LocServ.inst.t('silexgis_available_after_sync'));
      return;
    }
    setState(() => _busy = true);
    try {
      final message = await action(profile);
      if (message != null) SnackBarService.showSuccess(message);
    } on SilexgisException catch (e) {
      // What the server said, never a diagnosis this application invented.
      SnackBarService.showError(silexgisFailureText(e));
    } on Exception catch (e, st) {
      log.warning('a decision could not be applied', e, st);
      SnackBarService.showError(LocServ.inst.t('silexgis_decision_failed'));
    } finally {
      // The page may have closed while the choice was carried out; there is
      // nothing left to show it on.
      if (mounted) {
        setState(() => _busy = false);
        await _reload();
      }
    }
  }

  Future<void> _useServer(SilexgisDecision decision) async {
    // Giving up an edit cannot be undone; giving up a removal only brings the
    // server's row back, which the caver can delete again.
    if (!decision.held.isDelete && !await _confirmUseServer(decision)) return;
    await _act((p) async {
      final now = await _service.useServerVersion(p, decision);
      return LocServ.inst.t(
        now ? 'silexgis_review_server_now' : 'silexgis_review_server_next_run',
      );
    });
  }

  /// The caver sees what the server's version changes before giving theirs
  /// up, rather than choosing blind.
  Future<bool> _confirmUseServer(SilexgisDecision decision) async {
    final comparison = ref
        .read(silexgisVersionComparisonProvider)
        .compare(decision.held);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => SilexgisUseServerDialog(comparison: comparison),
    );
    return confirmed == true;
  }

  /// Overwriting the server's newer version loses whatever was changed there,
  /// so the caver is told what goes before choosing it.
  Future<void> _sendMine(SilexgisDecision decision) async {
    if (!await _confirm(
      'silexgis_review_send_mine_title',
      'silexgis_review_send_mine_body',
      'silexgis_review_send_mine',
    )) {
      return;
    }
    await _act((p) async {
      await _service.sendMineAnyway(p.profileUuid, decision);
      return LocServ.inst.t('silexgis_review_send_mine_done');
    });
  }

  /// Keeping a row the server removed is also the caver's consent that an
  /// edit sends it up again as new, so that is said before they choose it.
  Future<void> _keepMine(SilexgisDecision decision) async {
    if (decision.isDeletedOnServer &&
        !await _confirm(
          'silexgis_decision_keep_title',
          'silexgis_decision_keep_body',
          'silexgis_review_keep_mine',
        )) {
      return;
    }
    await _act((p) async {
      await _service.keepMine(p.profileUuid, decision);
      return LocServ.inst.t(
        decision.isDeletedOnServer
            ? 'silexgis_decision_deleted_kept'
            : 'silexgis_review_kept',
      );
    });
  }

  Future<void> _sendAgain(SilexgisDecision decision) async {
    if (!await _confirm(
      'silexgis_review_send_again_title',
      decision.section == SyncUploadSection.documentLinks
          ? 'silexgis_review_send_again_link_body'
          : 'silexgis_review_send_again_body',
      'silexgis_review_send_again',
    )) {
      return;
    }
    await _act((p) async {
      await _service.sendAgainAsNew(p.profileUuid, decision);
      return LocServ.inst.t('silexgis_review_send_again_done');
    });
  }

  /// Asks before a choice that the caver should understand first. The body
  /// may name the installation as `{server}`.
  Future<bool> _confirm(String title, String body, String action) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(LocServ.inst.t(title)),
        content: Text(
          LocServ.inst.t(body, <String, String>{
            'server': _profile?.displayName ?? '',
          }),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(LocServ.inst.t(action)),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _delete(SilexgisDecision decision) async {
    final pin = decision.canRemovePin;
    final remove = decision.isPlaceStationExists
        ? 'silexgis_decision_remove_mapping'
        : 'silexgis_decision_remove_pin';
    final draft = decision.isDeletedOnServer
        ? 'silexgis_decision_deleted'
        : 'silexgis_review_delete';
    // Where a photo hangs goes alone; the photo stays. Of the caver's own
    // document only the record goes. The question must not promise more.
    final body = pin
        ? '${remove}_body'
        : decision.isReturned &&
              decision.section == SyncUploadSection.documentLinks
        ? 'silexgis_decision_returned_link_body'
        : decision.section == SyncUploadSection.documents &&
              !decision.isDeletedOnServer
        ? 'silexgis_review_delete_document_body'
        : '${draft}_body';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(LocServ.inst.t(pin ? '${remove}_title' : '${draft}_title')),
        content: Text(LocServ.inst.t(body)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(
              LocServ.inst.t(pin ? remove : 'silexgis_review_delete'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _act((p) async {
      await _service.delete(p, decision);
      return null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final running = ref
        .watch(silexgisSyncControllerProvider)
        .progress
        .isRunning;
    // What a run settled shows once it ends.
    ref.listen<bool>(
      silexgisSyncControllerProvider.select((c) => c.progress.isRunning),
      (wasRunning, running) {
        if (wasRunning == true && !running) unawaited(_reload());
      },
    );
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('silexgis_decisions')),
        actions: [buildAppBarMenuButton()],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? LoadErrorView(onRetry: _retry)
          : _decisions.isEmpty
          ? Center(child: Text(LocServ.inst.t('silexgis_review_none')))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                if (running) const SilexgisAfterSyncHint(),
                for (final decision in _decisions)
                  SilexgisDecisionCard(
                    decision: decision,
                    enabled: !_busy && !running,
                    onUseServer: () => _useServer(decision),
                    onKeepMine: () => _keepMine(decision),
                    onSendMine: () => _sendMine(decision),
                    onSendAgain: () => _sendAgain(decision),
                    onDelete: () => _delete(decision),
                  ),
              ],
            ),
    );
  }
}
