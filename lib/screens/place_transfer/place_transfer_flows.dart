import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_map/cave_map_prompts.dart';
import 'package:speleoloc/services/geo_transfer/geo_waypoint.dart';
import 'package:speleoloc/services/geo_transfer/geo_waypoint_reader.dart';
import 'package:speleoloc/services/geo_transfer/gpx_writer.dart';
import 'package:speleoloc/services/geo_transfer/kml_writer.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/protected_caves/confirm_protected_export.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/utils/name_order.dart';

/// Exports located cave places as a GPX or KML file: format prompt →
/// system save dialog. [caveUuids] restricts the export (null/empty =
/// every cave), matching the home screen's selection semantics.
Future<void> exportPlacesFlow(
  BuildContext context,
  WidgetRef ref, {
  Set<Uuid>? caveUuids,
}) async {
  final loc = LocServ.inst;
  final waypoints = await ref
      .read(placeTransferServiceProvider)
      .collectWaypoints(caveUuids: caveUuids);
  if (!context.mounted) return;
  if (waypoints.isEmpty) {
    SnackBarService.showWarning(loc.t('transfer_no_places'));
    return;
  }

  final format = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.route),
            title: const Text('GPX'),
            subtitle: Text(loc.t('transfer_format_gpx_desc')),
            onTap: () => Navigator.pop(ctx, 'gpx'),
          ),
          ListTile(
            leading: const Icon(Icons.public),
            title: const Text('KML'),
            subtitle: Text(loc.t('transfer_format_kml_desc')),
            onTap: () => Navigator.pop(ctx, 'kml'),
          ),
        ],
      ),
    ),
  );
  if (format == null || !context.mounted) return;

  final places = await ref
      .read(placeTransferServiceProvider)
      .exportedPlaces(caveUuids: caveUuids);
  if (!context.mounted) return;
  if (!await confirmProtectedExport(
    context,
    ref.read(protectedCavesServiceProvider),
    LeavingPlaces(places),
  )) {
    return;
  }
  if (!context.mounted) return;

  final text = format == 'gpx' ? writeGpx(waypoints) : writeKml(waypoints);
  final bytes = utf8.encode(text);
  try {
    final output = await FilePicker.platform.saveFile(
      dialogTitle: loc.t('save'),
      fileName: 'speleoloc_places.$format',
      bytes: bytes,
    );
    if (output == null || !context.mounted) return;
    // On desktop saveFile only picks the path; mobile writes the bytes.
    if (!Platform.isAndroid && !Platform.isIOS) {
      await File(output).writeAsBytes(bytes);
    }
    if (context.mounted) {
      SnackBarService.showSuccess(
        '${loc.t('files_saved')}: ${waypoints.length}',
      );
    }
  } catch (e, st) {
    AppLogger.of('PlaceTransfer').warning('export failed', e, st);
    if (context.mounted) {
      SnackBarService.showError(loc.t('places_export_failed'));
    }
  }
}

/// Imports GPX/KML waypoints as places of a chosen cave: file picker →
/// parse → cave chooser → import. Returns true when places were created
/// (so callers can refresh their lists).
Future<bool> importPlacesFlow(BuildContext context, WidgetRef ref) async {
  final loc = LocServ.inst;
  final FilePickerResult? picked;
  try {
    // FileType.any: Android's picker may not know the gpx/kml MIME types.
    picked = await FilePicker.platform.pickFiles(allowMultiple: false);
  } catch (e, st) {
    AppLogger.of('PlaceTransfer').warning('file not picked', e, st);
    SnackBarService.showError(loc.t('error_opening_file'));
    return false;
  }
  final path = picked?.files.single.path;
  if (path == null || !context.mounted) return false;

  final List<GeoWaypoint> waypoints;
  try {
    waypoints = parseWaypoints(await File(path).readAsString());
  } on FormatException {
    if (context.mounted) {
      SnackBarService.showError(loc.t('transfer_import_unreadable'));
    }
    return false;
  } on FileSystemException {
    // Binary content (readAsString fails to decode) or a path the picker
    // handed back that can no longer be read.
    if (context.mounted) {
      SnackBarService.showError(loc.t('transfer_import_unreadable'));
    }
    return false;
  }
  if (!context.mounted) return false;
  if (waypoints.isEmpty) {
    SnackBarService.showWarning(loc.t('transfer_import_none'));
    return false;
  }

  final caves = await ref.read(caveRepositoryProvider).getCaves()
    ..sort((a, b) => compareNames(a.title, b.title));
  if (!context.mounted) return false;
  if (caves.isEmpty) {
    SnackBarService.showWarning(loc.t('map_no_caves_for_entrance'));
    return false;
  }
  final caveUuid = await showCaveChooser(context, caves);
  if (caveUuid == null || !context.mounted) return false;

  try {
    final result = await ref
        .read(placeTransferServiceProvider)
        .importWaypoints(
          caveUuid,
          waypoints,
          fallbackTitle: loc.t('transfer_waypoint'),
        );
    if (context.mounted) {
      final done = loc.plural('transfer_import_done', result.created, {
        'count': '${result.created}',
      });
      SnackBarService.showSuccess(
        result.skipped == 0
            ? done
            : '$done (${loc.plural('transfer_import_skipped', result.skipped, {'count': '${result.skipped}'})})',
      );
    }
    return result.created > 0;
  } catch (e, st) {
    AppLogger.of('PlaceTransfer').warning('import failed', e, st);
    if (context.mounted) {
      SnackBarService.showError(loc.t('places_import_failed'));
    }
    return false;
  }
}
