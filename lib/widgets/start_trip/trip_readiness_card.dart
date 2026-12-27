import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/trip_readiness_providers.dart';
import 'package:speleoloc/screens/settings/ftp_sync_progress_page.dart';
import 'package:speleoloc/screens/settings/ftp_sync_settings_page.dart';
import 'package:speleoloc/screens/settings/settings_beacons_page.dart';
import 'package:speleoloc/screens/settings/users_page.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/start_trip/last_sync_text.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/start_trip/readiness_line.dart';

/// The checks a caver would otherwise make from memory before going down:
/// who the points are recorded as, the camera, beacon detection, a report
/// template and how recent the data is. Each line offers its fix in one tap,
/// and is read again when the caver comes back from fixing it, so the card
/// never shows a state that was just changed.
///
/// It only informs: a missing item never holds the trip back.
class TripReadinessCard extends ConsumerStatefulWidget {
  const TripReadinessCard({super.key});

  @override
  ConsumerState<TripReadinessCard> createState() => _TripReadinessCardState();
}

class _TripReadinessCardState extends ConsumerState<TripReadinessCard>
    with WidgetsBindingObserver {
  static final _log = AppLogger.of('TripReadinessCard');

  TripReadiness? _readiness;
  bool _unreadable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The camera permission is granted in the system settings, outside the
  /// app; coming back is the only sign that it may have changed.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final readiness = await ref.read(tripReadinessServiceProvider).read();
      if (mounted) setState(() => _readiness = readiness);
    } catch (e, st) {
      // The card is advice; failing to read it must not cost the trip, so
      // it steps aside and leaves the title and Start.
      _log.warning('could not read trip readiness', e, st);
      if (mounted) setState(() => _unreadable = true);
    }
  }

  Future<void> _fixThen(Future<void> Function() fix) async {
    try {
      await fix();
    } catch (e, st) {
      _log.warning('a readiness fix failed', e, st);
      SnackBarService.showError(e);
    }
    if (mounted) await _load();
  }

  Future<void> _push(Widget page) =>
      Navigator.push<void>(context, MaterialPageRoute(builder: (_) => page));

  Future<void> _sync(bool configured) async {
    if (!configured) return _push(const FtpSyncSettingsPage());
    unawaited(ref.read(ftpSyncControllerProvider).startDefault());
    return _push(const FtpSyncProgressPage());
  }

  @override
  Widget build(BuildContext context) {
    final r = _readiness;
    if (r == null && _unreadable) return const SizedBox.shrink();
    if (r == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: LinearProgressIndicator(),
      );
    }
    final service = ref.read(tripReadinessServiceProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _userLine(r),
        _cameraLine(r, service.allowCamera),
        if (r.detection != DetectionReadiness.unavailable)
          _detectionLine(r, service.turnOnDetection),
        _templateLine(r),
        _syncLine(r),
      ],
    );
  }

  Widget _userLine(TripReadiness r) {
    final name = r.username;
    return ReadinessLine(
      key: const ValueKey('trip_ready_user'),
      level: name == null ? ReadinessLevel.attention : ReadinessLevel.ok,
      text: name == null
          ? LocServ.inst.t('trip_ready_user_none')
          : LocServ.inst.t('trip_ready_user', {'user': name}),
      actionLabel: LocServ.inst.t('trip_ready_change'),
      onAction: () => _fixThen(() => _push(const UsersPage())),
    );
  }

  Widget _cameraLine(TripReadiness r, Future<void> Function() allow) {
    final granted = r.camera == CameraReadiness.granted;
    return ReadinessLine(
      key: const ValueKey('trip_ready_camera'),
      level: granted ? ReadinessLevel.ok : ReadinessLevel.attention,
      text: granted
          ? LocServ.inst.t('trip_ready_camera_ok')
          : LocServ.inst.t('trip_ready_camera_missing'),
      actionLabel: switch (r.camera) {
        CameraReadiness.granted => null,
        CameraReadiness.askable => LocServ.inst.t('trip_ready_allow_now'),
        CameraReadiness.blocked => LocServ.inst.t('open_settings'),
      },
      onAction: granted ? null : () => _fixThen(allow),
    );
  }

  Widget _detectionLine(TripReadiness r, Future<void> Function() turnOn) {
    return switch (r.detection) {
      DetectionReadiness.running => ReadinessLine(
        key: const ValueKey('trip_ready_detection'),
        level: ReadinessLevel.ok,
        text: LocServ.inst.t('trip_ready_detection_running'),
      ),
      // Plenty of caves have no beacons, so detection left off is a choice,
      // not a fault.
      DetectionReadiness.off || DetectionReadiness.unavailable => ReadinessLine(
        key: const ValueKey('trip_ready_detection'),
        level: ReadinessLevel.neutral,
        text: LocServ.inst.t('trip_ready_detection_off'),
        actionLabel: LocServ.inst.t('trip_ready_turn_on'),
        onAction: () => _fixThen(turnOn),
      ),
      DetectionReadiness.notRunning => ReadinessLine(
        key: const ValueKey('trip_ready_detection'),
        level: ReadinessLevel.attention,
        text: LocServ.inst.t('trip_ready_detection_not_running'),
        actionLabel: LocServ.inst.t('settings'),
        onAction: () => _fixThen(() => _push(const SettingsBeaconsPage())),
      ),
    };
  }

  Widget _templateLine(TripReadiness r) {
    return ReadinessLine(
      key: const ValueKey('trip_ready_template'),
      level: r.hasReportTemplate ? ReadinessLevel.ok : ReadinessLevel.attention,
      text: r.hasReportTemplate
          ? LocServ.inst.t('trip_ready_template_ok')
          : LocServ.inst.t('trip_ready_template_none'),
      actionLabel: r.hasReportTemplate ? null : LocServ.inst.t('add'),
      onAction: r.hasReportTemplate
          ? null
          : () => _fixThen(() => AppRoutes.pushTripReportTemplates(context)),
    );
  }

  Widget _syncLine(TripReadiness r) {
    final last = r.lastSync;
    final now = ref.read(clockProvider).now();
    final attention =
        last == null ||
        last.receivedOnly ||
        now.difference(last.at) > lastSyncStaleAfter;
    return ReadinessLine(
      key: const ValueKey('trip_ready_sync'),
      level: attention ? ReadinessLevel.attention : ReadinessLevel.ok,
      text: last == null
          ? LocServ.inst.t('trip_ready_sync_never')
          : LocServ.inst.t(
              last.receivedOnly
                  ? 'trip_ready_sync_received_only'
                  : 'trip_ready_sync_at',
              {'when': lastSyncWhen(last.at, now)},
            ),
      actionLabel: LocServ.inst.t('trip_ready_sync'),
      onAction: () => _fixThen(() => _sync(r.ftpConfigured)),
    );
  }
}
