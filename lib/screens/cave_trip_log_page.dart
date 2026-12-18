import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip/trip_log_stale_banner.dart';
import 'package:speleoloc/services/trip_log_edit_merge.dart';
import 'package:speleoloc/services/trip_log_method.dart';
import 'package:speleoloc/services/trip_log_update.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/coalescing_runner.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// How the stored log differs from the one the editor was filled from.
enum _StoredLogChange { none, appended, rewritten }

class CaveTripLogPage extends ConsumerStatefulWidget {
  const CaveTripLogPage({super.key, required this.tripUuid});
  final Uuid tripUuid;

  @override
  ConsumerState<CaveTripLogPage> createState() => _CaveTripLogPageState();
}

class _CaveTripLogPageState extends ConsumerState<CaveTripLogPage>
    with ProductTourMixin<CaveTripLogPage> {
  @override
  String get tourId => 'cave_trip_log';
  @override
  final tourKeys = TourKeySet(['editor', 'save']);
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'editor',
      titleLocKey: 'tour_cave_trip_log_editor_title',
      bodyLocKey: 'tour_cave_trip_log_editor_body',
      align: ContentAlign.top,
    ),
    const TourStepDef(
      keyId: 'save',
      titleLocKey: 'tour_cave_trip_log_save_title',
      bodyLocKey: 'tour_cave_trip_log_save_body',
    ),
  ];
  final TextEditingController _controller = TextEditingController();
  bool _loading = true;
  bool _loadFailed = false;
  bool _saving = false;
  TripLogMethod _activeMethod = TripLogMethod.classic;

  /// The trip as last read: carries whether its log has fallen behind.
  CaveTrip? _trip;

  /// The user's setting, so the page can say what editing points does here.
  bool _regeneratesOnEdit = false;

  /// The log the editor was filled from. Points logged while the page is
  /// open are appended to the stored log, and saving compares against this
  /// so their lines are not overwritten by the older text.
  String _loadedLog = '';

  _StoredLogChange _storedChange = _StoredLogChange.none;

  StreamSubscription<void>? _tripChangesSub;
  late final CoalescingRunner _storedLogFollower = CoalescingRunner(
    _followStoredLog,
  );

  @override
  void initState() {
    super.initState();
    _load();
    // While a trip is recording, the status strip, a beacon or a deep link
    // can log a point with this page open.
    _tripChangesSub = ref
        .read(caveTripRepositoryProvider)
        .watchTripChanges()
        .listen((_) => unawaited(_storedLogFollower.request()));
  }

  @override
  void dispose() {
    _tripChangesSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Fills the editor from [trip]'s log, dropping whatever was typed.
  void _showLog(CaveTrip? trip) {
    _loadedLog = trip?.log ?? '';
    _controller.text = _loadedLog;
    _storedChange = _StoredLogChange.none;
  }

  /// Keeps an untouched editor in step with the stored log, and says so when
  /// the caver's unsaved edits now sit on an older log.
  Future<void> _followStoredLog() async {
    if (!mounted || _loading || _loadFailed || _saving) return;
    final CaveTrip? trip;
    try {
      trip = await ref
          .read(caveTripRepositoryProvider)
          .findById(widget.tripUuid);
    } catch (e, st) {
      AppLogger.of('CaveTripLog').warning('trip log not re-read', e, st);
      return;
    }
    if (!mounted || trip == null || _saving) return;
    final stored = trip.log ?? '';
    setState(() {
      _trip = trip;
      if (stored == _loadedLog) {
        _storedChange = _StoredLogChange.none;
      } else if (_controller.text == _loadedLog) {
        _showLog(trip);
      } else {
        _storedChange = stored.startsWith(_loadedLog)
            ? _StoredLogChange.appended
            : _StoredLogChange.rewritten;
      }
    });
  }

  Future<void> _load() async {
    final CaveTrip? trip;
    final TripLogMethod method;
    final bool regenerates;
    try {
      trip = await ref
          .read(caveTripRepositoryProvider)
          .findById(widget.tripUuid);
      method = await ref.read(currentUserServiceProvider).getTripLogMethod();
      regenerates = await ref
          .read(caveTripServiceProvider)
          .regeneratesLogOnEdit();
    } catch (e, st) {
      AppLogger.of('CaveTripLog').warning('trip log not loaded', e, st);
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _trip = trip;
        _showLog(trip);
        _activeMethod = method;
        _regeneratesOnEdit = regenerates;
        _loadFailed = false;
        _loading = false;
      });
    }
  }

  void _retry() {
    setState(() {
      _loadFailed = false;
      _loading = true;
    });
    unawaited(_load());
  }

  /// Re-reads the trip and the setting without touching the text, which may
  /// hold edits not saved yet.
  Future<void> _refreshStatus() async {
    final trip = await ref
        .read(caveTripRepositoryProvider)
        .findById(widget.tripUuid);
    final regenerates = await ref
        .read(caveTripServiceProvider)
        .regeneratesLogOnEdit();
    if (mounted) {
      setState(() {
        _trip = trip;
        _regeneratesOnEdit = regenerates;
      });
    }
  }

  Future<void> _openSettings() async {
    await AppRoutes.pushTripLogSettings(context);
    await _refreshStatus();
  }

  /// What editing this trip's points does to this log, and where that is
  /// decided — always in view, since it decides whether typing here lasts.
  Widget _buildModeStrip() {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
      child: Row(
        children: [
          Icon(
            _regeneratesOnEdit ? Icons.sync : Icons.edit_note,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              LocServ.inst.t(
                _regeneratesOnEdit
                    ? 'trip_log_mode_regenerates'
                    : 'trip_log_mode_keeps',
              ),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.settings_outlined, size: 20),
            tooltip: LocServ.inst.t('trip_log_settings_link'),
            onPressed: () => unawaited(_openSettings()),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final trips = ref.read(caveTripRepositoryProvider);
      final stored = (await trips.findById(widget.tripUuid))?.log ?? '';
      final merge = TripLogEditMerge.of(
        loaded: _loadedLog,
        edited: _controller.text,
        stored: stored,
      );
      final text = merge.text;
      if (text != null) await trips.updateTripLog(widget.tripUuid, text);
      if (merge.fellBehind) {
        await ref
            .read(caveTripServiceProvider)
            .settleLog(widget.tripUuid, TripLogUpdate.markStale);
      }
      if (mounted) {
        if (merge.fellBehind) {
          SnackBarService.showWarning(LocServ.inst.t('trip_log_saved_behind'));
        } else {
          SnackBarService.showSuccess(LocServ.inst.t('trip_log_saved'));
        }
        Navigator.pop(context);
      }
    } catch (e, st) {
      // The page stays open: the text lives only in the editor.
      AppLogger.of('CaveTripLog').warning('trip log not saved', e, st);
      SnackBarService.showError(LocServ.inst.t('trip_log_save_failed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildStoredChangeNotice() {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              LocServ.inst.t(
                _storedChange == _StoredLogChange.appended
                    ? 'trip_log_changed_appended'
                    : 'trip_log_changed_rewritten',
              ),
              style: TextStyle(fontSize: 12, color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _onMethodSelected(TripLogMethod method) async {
    if (method == _activeMethod) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('trip_log_method_change_confirm_title')),
        content: Text(LocServ.inst.t('trip_log_method_change_confirm_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(LocServ.inst.t('trip_log_method_change_confirm_ok')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(caveTripServiceProvider)
          .regenerateLogWithMethod(widget.tripUuid, method);
      // Reload the trip text from DB after regeneration.
      final trip = await ref
          .read(caveTripRepositoryProvider)
          .findById(widget.tripUuid);
      if (mounted) {
        setState(() {
          _trip = trip;
          _showLog(trip);
          _activeMethod = method;
        });
      }
    } catch (e, st) {
      AppLogger.of('CaveTripLog').warning('trip log not regenerated', e, st);
      SnackBarService.showError(LocServ.inst.t('trip_log_regenerate_failed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(LocServ.inst.t('trip_log_title')),
        actions: [
          PopupMenuButton<TripLogMethod>(
            tooltip: LocServ.inst.t('trip_log_method_picker_tooltip'),
            icon: const Icon(Icons.auto_stories),
            onSelected: _onMethodSelected,
            itemBuilder: (ctx) => [
              for (final m in TripLogMethod.values)
                PopupMenuItem<TripLogMethod>(
                  value: m,
                  child: Row(
                    children: [
                      Icon(
                        m == _activeMethod
                            ? Icons.check
                            : Icons.radio_button_unchecked,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(LocServ.inst.t(m.i18nKey))),
                    ],
                  ),
                ),
            ],
          ),
          if (_saving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              key: tourKeys['save'],
              icon: const Icon(Icons.save),
              tooltip: LocServ.inst.t('save'),
              // Saving before the log is read would store an empty one over it.
              onPressed: _loading || _loadFailed ? null : _save,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? LoadErrorView(onRetry: _retry)
          : Column(
              children: [
                _buildModeStrip(),
                if (_storedChange != _StoredLogChange.none)
                  _buildStoredChangeNotice(),
                if (_trip?.logStaleSince != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: TripLogStaleBanner(
                      trip: _trip!,
                      onRegenerated: () => unawaited(_load()),
                      onKept: () => unawaited(_refreshStatus()),
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      key: tourKeys['editor'],
                      controller: _controller,
                      maxLines: null,
                      expands: true,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: LocServ.inst.t('trip_log_title'),
                      ),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
