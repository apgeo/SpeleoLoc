import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/localization.dart';

/// Says on a cave's page that its exact location is protected, exactly when
/// an export of the cave would ask, so that the question is no surprise.
/// A tap tells what it means. [beside] shares its line, and has it alone when
/// the cave is not protected.
class ProtectedCaveMark extends ConsumerWidget {
  const ProtectedCaveMark({super.key, required this.caveUuid, this.beside});

  final Uuid caveUuid;
  final Widget? beside;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(caveProtectedProvider(caveUuid)).value ?? false)) {
      return beside ?? const SizedBox.shrink();
    }
    final mark = Tooltip(
      message: LocServ.inst.t('protected_location_hint'),
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.shield_outlined, size: 14, color: Colors.orange),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              LocServ.inst.t('protected_location'),
              style: const TextStyle(fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
    return Row(
      children: [
        Flexible(child: mark),
        if (beside case final beside?) Flexible(child: beside),
      ],
    );
  }
}
