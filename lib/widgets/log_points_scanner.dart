import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/scanner/scan_verdict.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/location/last_located_place.dart';
import 'package:speleoloc/services/qr_code_lookup_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/trip_record_outcome.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/untrusted_text.dart';
import 'package:speleoloc/widgets/end_trip_dialog.dart';
import 'package:speleoloc/widgets/qr_scanner_launcher.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

/// Opens the scanner in "Log points" mode for the trip recording on this
/// device, and resolves to the number of points it recorded.
///
/// The entry point for every "Log points" button. [context] must lie under
/// the app's navigator; a widget above it, such as one placed by
/// `MaterialApp.builder`, passes `navigatorKey.currentContext`.
Future<int> openLogPointsScanner(BuildContext context) =>
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(logPointsScannerProvider).open(context);

/// Logging a trip point by point: the scanner stays open after each label,
/// says which place went in as which point, and waits for the next label,
/// so a whole trip costs no navigation between points. Back ends it.
///
/// Codes are looked up in the trip's own cave only, which is where the
/// caver is, so no other cave's place can be logged by mistake and no
/// choice between caves interrupts the camera.
class LogPointsScanner {
  LogPointsScanner(
    this._lookup,
    this._trips,
    this._tripRepo,
    this._caves,
    this._lastLocated,
  );

  final QrCodeLookupService _lookup;
  final CaveTripService _trips;
  final ICaveTripRepository _tripRepo;
  final ICaveRepository _caves;
  final LastLocatedPlace _lastLocated;

  Future<int> open(BuildContext context) async {
    if (_trips.activeTripIdNotifier.value == null) {
      SnackBarService.showWarning(LocServ.inst.t('log_points_no_trip'));
      return 0;
    }
    var recorded = 0;
    await openQrScanner(
      context,
      title: LocServ.inst.t('log_points'),
      hint: LocServ.inst.t('log_points_hint'),
      onCode: (scannerContext, code) async {
        final verdict = await _log(scannerContext, code);
        if (verdict is ScanLogged) recorded++;
        return verdict;
      },
    );
    return recorded;
  }

  Future<ScanVerdict> _log(BuildContext scannerContext, String code) async {
    final tripUuid = _trips.activeTripIdNotifier.value;
    final caveUuid = await _trips.getActiveTripCaveId();
    if (tripUuid == null || caveUuid == null) {
      SnackBarService.showWarning(LocServ.inst.t('log_points_no_trip'));
      return const ScanVerdict.done();
    }
    final found = await _lookup.lookup(code, currentCaveId: caveUuid);
    if (found.isEmpty) {
      return ScanVerdict.retry(
        '${LocServ.inst.t('cave_place_not_found')}: '
        '\'${UntrustedText.forDisplay(code)}\'',
      );
    }
    final place = found.first.cavePlace;
    _lastLocated.record(place.uuid);

    if (place.isEntrance == 1 || place.isMainEntrance == 1) {
      if (!scannerContext.mounted) return const ScanVerdict.done();
      if (await _endsTripAtEntrance(scannerContext, caveUuid)) {
        await _trips.stopTrip();
        SnackBarService.showSuccess(LocServ.inst.t('trip_stopped'));
        return const ScanVerdict.done();
      }
    }

    final outcome = await _trips.recordPoint(
      place.uuid,
      placeTitle: place.title,
    );
    switch (outcome) {
      case TripRecordOutcome.recorded:
        final number = (await _tripRepo.getTripPoints(tripUuid)).length;
        return ScanVerdict.logged(
          LocServ.inst.t('log_points_logged', {
            'place': place.title,
            'number': '$number',
          }),
        );
      case TripRecordOutcome.paused:
        return ScanVerdict.retry(
          LocServ.inst.t('trip_point_not_recorded_paused'),
          action: ScanVerdictAction(
            label: LocServ.inst.t('trip_resume'),
            onPressed: _trips.resumeTrip,
          ),
        );
      case TripRecordOutcome.failed:
        return ScanVerdict.retry(LocServ.inst.t('trip_point_record_failed'));
      case TripRecordOutcome.noActiveTrip:
        SnackBarService.showWarning(LocServ.inst.t('log_points_no_trip'));
        return const ScanVerdict.done();
    }
  }

  /// The entrance may be passed mid-trip, so ending stays a question, asked
  /// over the camera, with keeping the trip as the default.
  Future<bool> _endsTripAtEntrance(
    BuildContext scannerContext,
    Uuid caveUuid,
  ) async {
    final cave = await _caves.findById(caveUuid);
    if (!scannerContext.mounted) return false;
    return showEndTripDialog(
      scannerContext,
      caveTitle: cave?.title ?? '',
      message: LocServ.inst.t('trip_end_dialog_entrance_body'),
    );
  }
}
