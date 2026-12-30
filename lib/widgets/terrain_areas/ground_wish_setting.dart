import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/state/ground_wish_notifier.dart';
import 'package:speleoloc/utils/localization.dart';

/// Where new ground is to come from. Of use only while an installation offers
/// some.
class GroundWishSetting extends ConsumerWidget {
  const GroundWishSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = LocServ.inst;
    return RadioGroup<GroundWish>(
      groupValue: ref.watch(groundWishProvider).valueOrNull,
      onChanged: (wish) =>
          unawaited(ref.read(groundWishProvider.notifier).set(wish!)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            loc.t('terrain_wish_title'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final wish in GroundWish.values)
            RadioListTile<GroundWish>(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: wish,
              title: Text(
                loc.t(switch (wish) {
                  GroundWish.silexgis => 'terrain_wish_silexgis',
                  GroundWish.mapterhorn => 'terrain_wish_mapterhorn',
                  GroundWish.ask => 'terrain_wish_ask',
                }),
              ),
            ),
        ],
      ),
    );
  }
}
