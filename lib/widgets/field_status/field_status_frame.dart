import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/field_status_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:speleoloc/widgets/field_status/detection_status_strip.dart';
import 'package:speleoloc/widgets/field_status/trip_status_strip.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Puts the trip status strip — or, with no trip open but detection on, the
/// detection strip — above every screen of the app.
///
/// Mounted once around the navigator, so no screen has to be wired for it.
/// While a strip shows it takes the status bar's inset, and the screens
/// below get none, so their app bars do not pad twice.
class FieldStatusFrame extends ConsumerWidget {
  const FieldStatusFrame({
    super.key,
    required this.child,
    required this.onOpenTrip,
    required this.onOpenDetection,
    required this.onLogPoints,
  });

  final Widget child;
  final void Function(Uuid tripUuid) onOpenTrip;
  final VoidCallback onOpenDetection;
  final VoidCallback onLogPoints;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trips = ref.watch(caveTripServiceProvider);
    final detection = ref.watch(beaconDetectionEnabledProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([
        trips.activeTripIdNotifier,
        trips.isPausedNotifier,
        detection,
      ]),
      // The navigator is passed through untouched, so a strip coming or
      // going never rebuilds the screens.
      child: child,
      builder: (context, screens) {
        final tripUuid = trips.activeTripIdNotifier.value;
        final Widget? strip;
        if (tripUuid != null) {
          strip = _TripStrip(
            tripUuid: tripUuid,
            paused: trips.isPausedNotifier.value,
            detectionOn: detection.value,
            onOpen: () => onOpenTrip(tripUuid),
            onLogPoints: onLogPoints,
          );
        } else if (detection.value) {
          strip = DetectionStatusStrip(onOpen: onOpenDetection);
        } else {
          strip = null;
        }
        // Always two children in the same order, so the navigator keeps its
        // place in the tree whether or not a strip shows.
        return Column(
          children: [
            strip ?? const SizedBox.shrink(),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: strip != null,
                child: screens!,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The trip strip with its live summary and its Pause/Resume wired to the
/// trip service.
class _TripStrip extends ConsumerWidget {
  const _TripStrip({
    required this.tripUuid,
    required this.paused,
    required this.detectionOn,
    required this.onOpen,
    required this.onLogPoints,
  });

  final Uuid tripUuid;
  final bool paused;
  final bool detectionOn;
  final VoidCallback onOpen;
  final VoidCallback onLogPoints;

  static final _log = AppLogger.of('FieldStatusFrame');

  Future<void> _togglePause(WidgetRef ref) async {
    final trips = ref.read(caveTripServiceProvider);
    try {
      if (paused) {
        await trips.resumeTrip(tripUuid);
      } else {
        await trips.pauseTrip(tripUuid);
      }
    } catch (e, st) {
      _log.warning('pausing or resuming from the status strip failed', e, st);
      SnackBarService.showError(e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(tripStatusSummaryProvider(tripUuid)).valueOrNull;
    return TripStatusStrip(
      paused: paused,
      detectionOn: detectionOn,
      startedAt: summary?.startedAt,
      pointCount: summary?.pointCount,
      clock: ref.watch(clockProvider),
      onOpen: onOpen,
      onLogPoints: onLogPoints,
      onTogglePause: () => unawaited(_togglePause(ref)),
    );
  }
}
