import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/settings/silexgis_decisions_page.dart';
import 'package:speleoloc/screens/settings/silexgis_sync_settings_page.dart'
    show SilexgisActionLabel;
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_runner.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/silexgis_files_waiting_tile.dart';
import 'package:speleoloc/widgets/silexgis_server_text.dart';

/// What a run left for a caver to decide.
///
/// Three different things end up here and they are not the same. A refused row
/// is the server saying no to one write. A conflict is two people editing the
/// same row, and the server's own version rides back beside it so a caver can
/// see what they are merging against — except where it may not, in which case
/// the answer is to read again rather than to guess. A duplicate report is not
/// a verdict at all: the row was written, and whether it is the same cave as
/// the one nearby is a question only a caver can answer.
///
/// Rows held for a reviewer are counted here as well. Rows a reviewer turned
/// down, and items that met a later version on the server, lead to the page
/// where the caver decides what happens to each.
class SilexgisSyncReportCard extends StatelessWidget {
  const SilexgisSyncReportCard({required this.progress, super.key});

  final SilexgisSyncProgress progress;

  @override
  Widget build(BuildContext context) {
    final refusals = progress.refusals;
    final unresolved = progress.download?.unresolved ?? const [];
    final duplicates = progress.upload?.duplicates ?? const [];
    final reviews = progress.reviews;
    final tripCollisions = progress.trips?.collisions ?? const [];
    final mapCollisions = progress.rasters?.applied.collisions ?? const [];
    final picturesMissing = progress.rasters?.pictures.notFetched ?? 0;
    final mappingsDropped = progress.surveyModels?.unsentMappingsDropped ?? 0;

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.rule),
            title: Text(LocServ.inst.t('silexgis_attention')),
          ),
          if (reviews.toDecide > 0)
            ListTile(
              leading: Icon(
                Icons.rate_review_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_decisions_to_make',
                  reviews.toDecide,
                  <String, String>{'count': '${reviews.toDecide}'},
                ),
              ),
              subtitle: Text(LocServ.inst.t('silexgis_decisions_to_make_desc')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SilexgisDecisionsPage(),
                ),
              ),
            ),
          if (reviews.keptAfterRemoval > 0)
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_kept_after_removal',
                  reviews.keptAfterRemoval,
                  <String, String>{'count': '${reviews.keptAfterRemoval}'},
                ),
              ),
              subtitle: Text(
                LocServ.inst.t('silexgis_kept_after_removal_desc'),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SilexgisDecisionsPage(),
                ),
              ),
            ),
          if (reviews.waiting > 0)
            ListTile(
              leading: const Icon(Icons.hourglass_empty),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_review_waiting',
                  reviews.waiting,
                  <String, String>{'count': '${reviews.waiting}'},
                ),
              ),
              subtitle: Text(LocServ.inst.t('silexgis_review_waiting_desc')),
            ),
          if (progress.protectedUndecided > 0)
            ListTile(
              leading: const Icon(Icons.shield_outlined),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_protected_undecided',
                  progress.protectedUndecided,
                  <String, String>{'count': '${progress.protectedUndecided}'},
                ),
              ),
              subtitle: Text(
                LocServ.inst.t('silexgis_protected_undecided_desc'),
              ),
            ),
          if (progress.files.held > 0)
            SilexgisFilesWaitingTile(files: progress.files),
          for (final refusal in refusals) _RefusalTile(refusal: refusal),
          if (duplicates.isNotEmpty)
            for (final report in duplicates)
              ExpansionTile(
                leading: const Icon(Icons.content_copy_outlined),
                title: Text(LocServ.inst.t('silexgis_duplicate')),
                subtitle: Text(LocServ.inst.t('silexgis_duplicate_desc')),
                children: <Widget>[
                  for (final near in report.nearby)
                    ListTile(
                      dense: true,
                      title: Text(near.name ?? near.id),
                      subtitle: near.distanceMeters == null
                          ? null
                          : Text(
                              LocServ.inst.t('silexgis_metres_away', {
                                'distance': near.distanceMeters!
                                    .toStringAsFixed(0),
                              }),
                            ),
                    ),
                ],
              ),
          if (unresolved.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.link_off),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_unresolved',
                  unresolved.length,
                  <String, String>{'count': '${unresolved.length}'},
                ),
              ),
              // Carried but not stored: the caller may read the row and not
              // the cave above it, and a place with no cave is not a shape
              // this application has.
              subtitle: Text(LocServ.inst.t('silexgis_unresolved_desc')),
            ),
          if (tripCollisions.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.route_outlined),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_trip_collisions',
                  tripCollisions.length,
                  <String, String>{'count': '${tripCollisions.length}'},
                ),
              ),
              subtitle: Text(LocServ.inst.t('silexgis_trip_collisions_desc')),
            ),
          if (mapCollisions.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.map_outlined),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_raster_collisions',
                  mapCollisions.length,
                  <String, String>{'count': '${mapCollisions.length}'},
                ),
              ),
              subtitle: Text(LocServ.inst.t('silexgis_raster_collisions_desc')),
            ),
          if (picturesMissing > 0)
            ListTile(
              leading: const Icon(Icons.image_not_supported_outlined),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_raster_pictures_missing',
                  picturesMissing,
                  <String, String>{'count': '$picturesMissing'},
                ),
              ),
              subtitle: Text(
                LocServ.inst.t('silexgis_raster_pictures_missing_desc'),
              ),
            ),
          if (mappingsDropped > 0)
            ListTile(
              leading: const Icon(Icons.view_in_ar_outlined),
              title: Text(
                LocServ.inst.plural(
                  'silexgis_model_mappings_dropped',
                  mappingsDropped,
                  <String, String>{'count': '$mappingsDropped'},
                ),
              ),
              subtitle: Text(
                LocServ.inst.t('silexgis_model_mappings_dropped_desc'),
              ),
            ),
        ],
      ),
    );
  }
}

class _RefusalTile extends StatelessWidget {
  const _RefusalTile({required this.refusal});

  final SilexgisRefusal refusal;

  @override
  Widget build(BuildContext context) {
    final server = refusal.serverRow;
    final code = refusal.result.code;
    final known = silexgisCodeText(code) != null;
    return ListTile(
      leading: Icon(
        refusal.isConflict ? Icons.merge_type : Icons.block_outlined,
        color: Theme.of(context).colorScheme.error,
      ),
      title: Text(
        refusal.isConflict
            ? LocServ.inst.t('silexgis_conflict')
            : (known || code == null
                  ? LocServ.inst.t('silexgis_refused')
                  : code),
      ),
      // What the server said: the sentence for its code, or for a code this
      // build does not know its own words. Never a diagnosis this application
      // made up, which would leave a support call with nothing to go on.
      subtitle: Text(
        <String>[
          ?silexgisRefusalText(code, refusal.result.detail),
          if (refusal.needsReread)
            LocServ.inst.t('silexgis_conflict_reread')
          else if (server?.name != null)
            LocServ.inst.t('silexgis_server_version', <String, String>{
              'name': server!.name!,
            }),
          LocServ.inst.t(refusal.action.locKey),
        ].join('\n'),
      ),
      isThreeLine: true,
    );
  }
}
