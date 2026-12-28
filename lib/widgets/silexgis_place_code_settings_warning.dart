import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/silexgis_place_code_settings_providers.dart';
import 'package:speleoloc/services/place_code/place_code_settings_comparison.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_code_settings_check.dart';
import 'package:speleoloc/utils/localization.dart';

/// Tells the caver which place-code settings differ from the ones a club
/// server keeps for the data set this phone carries, and nothing else: it
/// takes up no room when they agree, and it changes no setting.
///
/// [profileUuid] limits it to one server; without it every server is shown.
class SilexgisPlaceCodeSettingsWarning extends ConsumerWidget {
  const SilexgisPlaceCodeSettingsWarning({this.profileUuid, super.key});

  final String? profileUuid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mismatches =
        (ref.watch(silexgisPlaceCodeMismatchesProvider).valueOrNull ??
                const <SilexgisPlaceCodeMismatch>[])
            .where((m) => profileUuid == null || m.profileUuid == profileUuid)
            .toList(growable: false);
    if (mismatches.isEmpty) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Card(
        color: scheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.warning_amber_outlined,
                    color: scheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      LocServ.inst.t('silexgis_place_codes_differ_title'),
                      style: text.titleSmall,
                    ),
                  ),
                ],
              ),
              for (final mismatch in mismatches) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  LocServ.inst.t('silexgis_place_codes_differ_server', {
                    'server': mismatch.serverName,
                  }),
                ),
                for (final difference in mismatch.differences)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, top: 2),
                    child: Text('• ${_line(difference)}'),
                  ),
              ],
              const SizedBox(height: 8),
              Text(
                LocServ.inst.t('silexgis_place_codes_differ_hint'),
                style: text.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _line(PlaceCodeSettingDifference difference) {
    final setting = _name(difference);
    // The salt is what keeps a hashed payload from being worked out from the
    // place code, so its value is not put on screen.
    if (difference.kind == PlaceCodeSettingKind.salt) {
      return LocServ.inst.t('silexgis_place_codes_differ_hidden', {
        'setting': setting,
      });
    }
    return LocServ.inst.t('silexgis_place_codes_differ_line', {
      'setting': setting,
      'server': _value(difference, difference.theirs),
      'phone': _value(difference, difference.own),
    });
  }

  static String _name(PlaceCodeSettingDifference difference) => LocServ.inst.t(
    switch (difference.kind) {
      PlaceCodeSettingKind.strategy => 'place_code_strategy',
      PlaceCodeSettingKind.strategyRule => difference.ruleKey!,
      PlaceCodeSettingKind.qcriMode => 'qcri_mode',
      PlaceCodeSettingKind.entranceHash => 'qcri_entrance_hash_in_mirror_mode',
      PlaceCodeSettingKind.qcriLength => 'qcri_hash_length',
      PlaceCodeSettingKind.salt => 'qcri_hash_salt',
    },
  );

  static String _value(PlaceCodeSettingDifference difference, Object? value) {
    if (difference.kind == PlaceCodeSettingKind.strategy) {
      final key = 'place_code_strategy_$value';
      final name = LocServ.inst.t(key);
      // A strategy this build does not know is shown by its stored name.
      return name == key ? '$value' : name;
    }
    if (difference.kind == PlaceCodeSettingKind.qcriMode) {
      return LocServ.inst.t(
        value == true ? 'qcri_mode_hash' : 'qcri_mode_mirror',
      );
    }
    return switch (value) {
      null => LocServ.inst.t('silexgis_place_codes_value_unset'),
      true => LocServ.inst.t('yes'),
      false => LocServ.inst.t('no'),
      final String s when s.isEmpty => LocServ.inst.t(
        'silexgis_place_codes_value_empty',
      ),
      _ => '$value',
    };
  }
}
