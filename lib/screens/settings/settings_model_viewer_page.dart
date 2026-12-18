import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/services/cave_model/model_viewer_engine.dart';
import 'package:speleoloc/services/cave_model/model_viewer_settings.dart';
import 'package:speleoloc/state/model_viewer_settings_notifier.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_engine_text.dart';

/// This device's settings for 3D survey models.
class SettingsModelViewerPage extends ConsumerWidget {
  const SettingsModelViewerPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stored = ref.watch(modelViewerSettingsProvider);
    final settings = stored.valueOrNull;
    final notifier = ref.read(modelViewerSettingsProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: Text(LocServ.inst.t('settings_model_viewer'))),
      // A switch changed before the stored values arrive, or after reading
      // them failed, would store the defaults with that one change over them.
      body: settings == null
          ? stored.hasError
                ? LoadErrorView(
                    onRetry: () => ref.invalidate(modelViewerSettingsProvider),
                  )
                : const Center(child: CircularProgressIndicator())
          : _switches(settings, notifier),
    );
  }

  Widget _switches(
    ModelViewerSettings settings,
    ModelViewerSettingsNotifier notifier,
  ) {
    return ListView(
      children: [
        SwitchListTile(
          title: Text(LocServ.inst.t('model_setting_mapping')),
          subtitle: Text(LocServ.inst.t('model_setting_mapping_desc')),
          value: settings.stationMapping,
          onChanged: (v) =>
              unawaited(notifier.set(settings.copyWith(stationMapping: v))),
        ),
        SwitchListTile(
          title: Text(LocServ.inst.t('model_setting_colour_by_area')),
          subtitle: Text(LocServ.inst.t('model_setting_colour_by_area_desc')),
          value: settings.markColourByArea,
          onChanged: settings.stationMapping
              ? (v) => unawaited(
                  notifier.set(settings.copyWith(markColourByArea: v)),
                )
              : null,
        ),
        if (BuildConfig.silexgisEnabled)
          SwitchListTile(
            title: Text(LocServ.inst.t('model_setting_auto_download')),
            subtitle: Text(LocServ.inst.t('model_setting_auto_download_desc')),
            value: settings.autoDownloadModels,
            onChanged: (v) => unawaited(
              notifier.set(settings.copyWith(autoDownloadModels: v)),
            ),
          ),
        ListTile(
          title: Text(LocServ.inst.t('model_setting_default_viewer')),
          subtitle: Text(LocServ.inst.t('model_setting_default_viewer_desc')),
        ),
        RadioGroup<ModelViewerEngine>(
          groupValue: settings.defaultEngine,
          onChanged: (engine) {
            if (engine == null) return;
            unawaited(notifier.set(settings.copyWith(defaultEngine: engine)));
          },
          child: Column(
            children: [
              for (final engine in ModelViewerEngine.values)
                RadioListTile<ModelViewerEngine>(
                  title: Text(engine.title),
                  subtitle: Text(engine.description),
                  value: engine,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
