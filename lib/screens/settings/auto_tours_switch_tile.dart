import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// The "Automatic help tours" switch, so tours can be turned off before a
/// first trip instead of from inside a running tour.
class AutoToursSwitchTile extends StatefulWidget {
  const AutoToursSwitchTile({super.key});

  @override
  State<AutoToursSwitchTile> createState() => _AutoToursSwitchTileState();
}

class _AutoToursSwitchTileState extends State<AutoToursSwitchTile> {
  // Null until the stored choice is read, so the switch never shows a
  // value it then has to flip.
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final bool disabled;
    try {
      disabled = await areAutoToursDisabled();
    } catch (e, st) {
      // The switch stays off-limits: it must not show a choice that was
      // never read.
      log.warning('the auto tours choice was not read', e, st);
      return;
    }
    if (mounted) setState(() => _enabled = !disabled);
  }

  Future<void> _set(bool enabled) async {
    setState(() => _enabled = enabled);
    await setAutoToursDisabled(!enabled);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    return SwitchListTile(
      secondary: const Icon(Icons.tour_outlined),
      title: Text(LocServ.inst.t('auto_tours_switch')),
      subtitle: Text(LocServ.inst.t('auto_tours_switch_desc')),
      value: enabled ?? false,
      onChanged: enabled == null ? null : _set,
    );
  }
}
