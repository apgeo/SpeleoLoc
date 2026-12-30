import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';

/// How many squares are chosen on the map and what they would take.
class TerrainSelectionBar extends StatelessWidget {
  const TerrainSelectionBar({
    required this.selected,
    required this.again,
    this.tellsSize = true,
    this.notes = const [],
    required this.onClear,
    required this.onDownload,
    required this.onDrawFiner,
    this.onDownloadLacking,
    super.key,
  });

  final int selected;

  /// How many of them are on the phone already.
  final int again;

  /// Whether it is known what they take. It depends on where they come from,
  /// which may be decided later.
  final bool tellsSize;

  /// What the signs on the map mean, beyond the plain ones.
  final List<String> notes;
  final VoidCallback onClear;
  final VoidCallback onDownload;

  /// Begins drawing a rectangle for finer ground.
  final VoidCallback onDrawFiner;

  /// Downloads the squares that finer ground on the phone lies on and that are
  /// missing; null when none is.
  final VoidCallback? onDownloadLacking;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                selected == 0
                    ? loc.t('terrain_picker_tap')
                    : !tellsSize
                    ? loc.plural('terrain_picker_chosen', selected, {
                        'count': '$selected',
                      })
                    : loc.plural('terrain_picker_selected', selected, {
                        'count': '$selected',
                        'download': TerrainAreaTexts.downloadSize(selected),
                        'kept': TerrainAreaTexts.keptSize(selected),
                      }),
              ),
              if (again > 0)
                Text(
                  loc.plural('terrain_picker_again', again, {
                    'count': '$again',
                  }),
                ),
              for (final note in notes)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    note,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (selected == 0) ...[
                if (onDownloadLacking != null) ...[
                  const SizedBox(height: 4),
                  Text(loc.t('terrain_fine_lacks_square')),
                ],
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: onDrawFiner,
                      icon: const Icon(Icons.crop_free),
                      label: Text(loc.t('terrain_fine_begin')),
                    ),
                    if (onDownloadLacking != null)
                      FilledButton.icon(
                        onPressed: onDownloadLacking,
                        icon: const Icon(Icons.download),
                        label: Text(loc.t('terrain_fine_fetch_square')),
                      ),
                  ],
                ),
              ] else
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: onClear,
                      child: Text(loc.t('terrain_picker_clear')),
                    ),
                    FilledButton.icon(
                      onPressed: onDownload,
                      icon: const Icon(Icons.download),
                      label: Text(loc.t('terrain_download')),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
