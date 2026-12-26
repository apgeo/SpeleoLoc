import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/utils/localization.dart';

/// The full credits of some ground, with licences and links. As text to
/// select: a link does not open in a cave.
class TerrainCreditsList extends StatelessWidget {
  const TerrainCreditsList({super.key, required this.credits});

  final List<GroundCredit> credits;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final credit in credits)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText(
            [
              credit.text,
              if (credit.licence case final licence?)
                LocServ.inst.t('terrain_areas_licence', {'licence': licence}),
              ?credit.link,
            ].join('\n'),
          ),
        ),
    ],
  );
}
