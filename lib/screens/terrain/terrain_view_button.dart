import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/screens/terrain/terrain_view_page.dart';
import 'package:speleoloc/utils/localization.dart';

/// Opens the 3D terrain. Takes no room where the view is not offered.
class TerrainViewButton extends ConsumerWidget {
  const TerrainViewButton({
    super.key,
    required this.page,
    this.leaveFor,
    this.iconSize,
    this.color,
    this.visualDensity,
  });

  /// Asked for when pressed: what it shows may have changed by then.
  final TerrainViewPage Function() page;

  /// Opens the page for a screen that has to put something away first.
  final Future<void> Function(Future<void> Function() open)? leaveFor;

  final double? iconSize;
  final Color? color;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offered = ref.watch(terrainViewOfferedProvider).valueOrNull ?? false;
    if (!offered) return const SizedBox.shrink();
    return IconButton(
      icon: const Icon(Icons.landscape_outlined),
      iconSize: iconSize,
      color: color,
      visualDensity: visualDensity,
      tooltip: LocServ.inst.t('terrain_view_title'),
      onPressed: () {
        final shown = page();
        // Taken now: a screen that puts its view away may take this button
        // down with it.
        final navigator = Navigator.of(context);
        Future<void> open() =>
            navigator.push(MaterialPageRoute<void>(builder: (_) => shown));
        unawaited(leaveFor?.call(open) ?? open());
      },
    );
  }
}
