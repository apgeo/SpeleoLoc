import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';

/// Whether automatic beacon detection is switched on.
///
/// A plain [Provider] over the service's listenable rather than a
/// `ChangeNotifierProvider`: the latter would dispose the singleton's
/// notifier together with a container, and the next container (a restored
/// database, the next test) would find it dead.
final beaconDetectionEnabledProvider = Provider<ValueListenable<bool>>(
  (ref) => BeaconDetectionService.instance.enabledListenable,
);

/// True while a trip is open on this device or beacon detection is on —
/// the caver is likely underground, where nothing should get in the way.
final inTheFieldProvider = Provider<bool>((ref) {
  final trips = ref.watch(caveTripServiceProvider);
  final detection = ref.watch(beaconDetectionEnabledProvider);
  final watched = Listenable.merge([trips.activeTripIdNotifier, detection]);
  void changed() => ref.invalidateSelf();
  watched.addListener(changed);
  ref.onDispose(() => watched.removeListener(changed));
  return trips.activeTripIdNotifier.value != null || detection.value;
});

/// What the status strip says about an open trip.
typedef TripStatusSummary = ({DateTime startedAt, int pointCount});

/// The start time and point count of [tripUuid], refreshed on every write
/// to trips or their points, so a scan or a sync shows at once. Null when
/// the trip row is gone.
final tripStatusSummaryProvider = StreamProvider.autoDispose
    .family<TripStatusSummary?, Uuid>((ref, tripUuid) async* {
      final repo = ref.watch(caveTripRepositoryProvider);
      Future<TripStatusSummary?> load() async {
        final trip = await repo.findById(tripUuid);
        if (trip == null) return null;
        final points = await repo.getTripPoints(tripUuid);
        return (
          startedAt: DateTime.fromMillisecondsSinceEpoch(trip.tripStartedAt),
          pointCount: points.length,
        );
      }

      yield await load();
      await for (final _ in repo.watchTripChanges()) {
        yield await load();
      }
    });
