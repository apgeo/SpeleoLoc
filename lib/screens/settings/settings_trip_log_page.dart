import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// How a trip's written log follows changes to its recorded points.
///
/// Its own page rather than a line in the general settings so the trip
/// screens can link straight to it from the warnings that mention it.
class SettingsTripLogPage extends ConsumerStatefulWidget {
  const SettingsTripLogPage({super.key});

  @override
  ConsumerState<SettingsTripLogPage> createState() =>
      _SettingsTripLogPageState();
}

class _SettingsTripLogPageState extends ConsumerState<SettingsTripLogPage> {
  bool? _regenerateOnEdit;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final bool value;
    try {
      value = await ref
          .read(currentUserServiceProvider)
          .getTripLogRegenerateOnEdit();
    } catch (e, st) {
      log.warning('trip log settings not loaded', e, st);
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (mounted) {
      setState(() {
        _loadFailed = false;
        _regenerateOnEdit = value;
      });
    }
  }

  Future<void> _set(bool value) async {
    setState(() => _regenerateOnEdit = value);
    await ref
        .read(currentUserServiceProvider)
        .setTripLogRegenerateOnEdit(value);
  }

  @override
  Widget build(BuildContext context) {
    final on = _regenerateOnEdit;
    return Scaffold(
      appBar: AppBar(title: Text(LocServ.inst.t('trip_log_settings_title'))),
      body: on == null
          ? _loadFailed
                ? LoadErrorView(
                    onRetry: () {
                      setState(() => _loadFailed = false);
                      unawaited(_load());
                    },
                  )
                : const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                SwitchListTile(
                  value: on,
                  title: Text(LocServ.inst.t('trip_log_regenerate_on_edit')),
                  subtitle: Text(
                    LocServ.inst.t(
                      on
                          ? 'trip_log_regenerate_on_edit_on'
                          : 'trip_log_regenerate_on_edit_off',
                    ),
                  ),
                  onChanged: (v) => unawaited(_set(v)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Text(
                    LocServ.inst.t('trip_log_regenerate_explained'),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const Divider(),
                // Otherwise reachable only from a finished trip's export,
                // which is after the trip, often at a hut with no network to
                // fetch a template file.
                ListTile(
                  key: const ValueKey('trip_log_templates'),
                  leading: const Icon(Icons.description_outlined),
                  title: Text(LocServ.inst.t('manage_templates')),
                  subtitle: Text(LocServ.inst.t('trip_log_templates_desc')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => AppRoutes.pushTripReportTemplates(context),
                ),
              ],
            ),
    );
  }
}
