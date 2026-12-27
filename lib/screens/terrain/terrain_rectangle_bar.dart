import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain/areas/drawn_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';

/// What a drawn rectangle would download, given what is on the phone.
class TerrainRectangleNeeds {
  TerrainRectangleNeeds(
    TerrainRectangle rectangle,
    Iterable<TerrainArea> onPhone,
  ) {
    final cells = {
      for (final area in onPhone)
        if (area.isUsableCell && area.key.isFromService) area.key.cell,
    };
    isOnOtherGround = rectangle.parts.any(
      (part) => switch (onPhone.drawnAt(part.cell)) {
        final drawn? => !drawn.key.isFromService,
        null => false,
      },
    );
    final known = [
      for (final area in onPhone)
        if (area.isUsable && area.key.part != null) area,
    ];
    var anyGround = false;
    for (final part in rectangle.parts) {
      final covering = known.where((area) => area.key.cell == part.cell);
      final missing = part.tiles.any(
        (tile) => !covering.any((area) => area.key.part!.contains(tile)),
      );
      if (missing) parts.add(part);
      final here = covering.any(
        (area) => !area.isKnownEmpty && part.tiles.any(area.key.part!.contains),
      );
      anyGround |= here;
      if ((missing || here) && !cells.contains(part.cell)) {
        squares.add(part.cell);
      }
    }
    isKnownEmpty = parts.isEmpty && !anyGround;
  }

  /// Those parts of it that nothing is known of yet.
  final List<FineGroundPart> parts = [];

  /// The squares below it that are not on the phone. Finer ground is drawn on
  /// theirs, so they come along, also when it is on the phone already.
  final Set<GroundTileId> squares = {};

  /// Whether the source was asked for all of it before and had nothing.
  late final bool isKnownEmpty;

  /// Whether the view draws ground of an installation in a square it touches.
  /// Finer ground is of the open service, and does not fit on that.
  late final bool isOnOtherGround;
  bool get isEmpty => parts.isEmpty && squares.isEmpty;

  TerrainSize get size => TerrainAreaSizes.sum([
    for (final _ in squares) TerrainAreaSizes.cell,
    ...parts.map(TerrainAreaSizes.ofPart),
  ]);
}

/// Below the map while the caver draws a rectangle for finer ground: what to
/// do, and what the one drawn would take.
class TerrainRectangleBar extends StatelessWidget {
  const TerrainRectangleBar({
    super.key,
    required this.rectangle,
    required this.drawing,
    required this.needs,
    this.serverComesFirst = false,
    required this.onCancel,
    required this.onDrawAgain,
    required this.onDownload,
  });

  final TerrainRectangle? rectangle;
  final bool drawing;

  /// Of [rectangle]; null without one, and for one that is too large.
  final TerrainRectangleNeeds? needs;

  /// Whether a square downloaded now would be the installation's ground again,
  /// as the caver's setting has it.
  final bool serverComesFirst;
  final VoidCallback onCancel;
  final VoidCallback onDrawAgain;
  final VoidCallback onDownload;

  List<String> _lines() {
    final loc = LocServ.inst;
    final rectangle = this.rectangle, needs = this.needs;
    // The same words until the finger is lifted: a bar that grew would move
    // the map under it.
    if (rectangle == null || drawing) return [loc.t('terrain_fine_draw')];
    final km = TerrainRectangle.kilometres(rectangle.bounds);
    return [
      loc.t('terrain_fine_size', {
        'width': km.width.toStringAsFixed(1),
        'height': km.height.toStringAsFixed(1),
      }),
      if (needs == null)
        loc.t('terrain_fine_too_large')
      else if (needs.isOnOtherGround)
        serverComesFirst
            ? loc.t('terrain_fine_other_ground_setting', {
                'page': loc.t('settings_terrain_areas'),
                'setting': loc.t('terrain_wish_title'),
              })
            : loc.t('terrain_fine_other_ground')
      else if (needs.isEmpty)
        loc.t(
          needs.isKnownEmpty ? 'terrain_fine_known_none' : 'terrain_fine_held',
        )
      else ...[
        if (needs.parts.isEmpty) loc.t('terrain_fine_lacks_square'),
        loc.t('terrain_fine_takes', {
          'download': TerrainAreaTexts.download(needs.size),
          'kept': TerrainAreaTexts.kept(needs.size),
        }),
        if (needs.parts.isNotEmpty && needs.squares.isNotEmpty)
          loc.t('terrain_fine_squares_too'),
      ],
      loc.t('terrain_fine_corners'),
    ];
  }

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
            spacing: 4,
            children: [
              for (final line in _lines()) Text(line),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(onPressed: onCancel, child: Text(loc.t('cancel'))),
                  if (rectangle != null && !drawing) ...[
                    TextButton(
                      onPressed: onDrawAgain,
                      child: Text(loc.t('terrain_fine_draw_again')),
                    ),
                    if (needs case final needs?
                        when !needs.isOnOtherGround && !needs.isEmpty)
                      FilledButton.icon(
                        onPressed: onDownload,
                        icon: const Icon(Icons.download),
                        label: Text(loc.t('terrain_download')),
                      ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
