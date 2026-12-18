import 'dart:async';
import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/beacon_tags_page.dart';
import 'package:speleoloc/screens/settings/beacon_lab_page.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/beacon/beacon_match_engine.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Settings → Beacon detection: master switch (runs the permission flow on
/// enable), RSSI trigger threshold, re-trigger cooldown, auto-open toggle,
/// and a shortcut to the Beacon Lab diagnostics.
class SettingsBeaconsPage extends ConsumerStatefulWidget {
  const SettingsBeaconsPage({super.key});

  @override
  ConsumerState<SettingsBeaconsPage> createState() =>
      _SettingsBeaconsPageState();
}

class _SettingsBeaconsPageState extends ConsumerState<SettingsBeaconsPage> {
  BeaconDetectionConfig? _config;
  bool _loadFailed = false;

  /// Read once: the toggles reach it after permission dialogs, when the
  /// page may already be gone.
  late final BeaconDetectionService _detection;

  @override
  void initState() {
    super.initState();
    _detection = ref.read(beaconDetectionServiceProvider);
    unawaited(_load());
  }

  Future<void> _load() async {
    final BeaconDetectionConfig cfg;
    try {
      cfg = await BeaconDetectionConfig.load();
    } catch (e, st) {
      log.warning('beacon detection settings not loaded', e, st);
      // A page already showing the settings keeps them.
      if (mounted && _config == null) setState(() => _loadFailed = true);
      return;
    }
    if (mounted) {
      setState(() {
        _loadFailed = false;
        _config = cfg;
      });
    }
  }

  Future<void> _update(BeaconDetectionConfig cfg) async {
    // Toggle handlers reach here after permission-dialog awaits, when the
    // page may already be disposed — persist regardless, skip the rebuild.
    _config = cfg;
    if (mounted) setState(() {});
    await cfg.save();
    await _detection.restart();
  }

  Future<void> _toggleEnabled(bool enable) async {
    if (_config == null) return;
    // Shared flow (permissions, persistence, restart, user feedback) —
    // identical to the drawer quick-toggle.
    await _detection.setEnabled(enable);
    await _load();
  }

  Future<void> _toggleBackground(bool enable) async {
    final cfg = _config;
    if (cfg == null) return;
    if (enable) {
      // Loud alerts need notification permission (Android 13+/iOS)…
      final alerts = ref.read(beaconAlertNotifierProvider);
      await alerts.ensureInitialized();
      final notifOk = await alerts.requestPermission();
      if (!notifOk) {
        SnackBarService.showWarning(
          LocServ.inst.t('beacon_background_notif_denied'),
        );
        return;
      }
      // …and multi-hour scanning needs a battery-optimisation exemption.
      if (Platform.isAndroid &&
          !await Permission.ignoreBatteryOptimizations.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    }
    await _update(cfg.copyWith(backgroundEnabled: enable));
  }

  @override
  Widget build(BuildContext context) {
    final cfg = _config;
    return Scaffold(
      appBar: AppBar(title: Text(LocServ.inst.t('settings_beacons'))),
      body: cfg == null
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
                  title: Text(LocServ.inst.t('beacon_detection_enable')),
                  subtitle: Text(
                    LocServ.inst.t('beacon_detection_enable_desc'),
                  ),
                  value: cfg.enabled,
                  onChanged: _toggleEnabled,
                ),
                const Divider(),
                ListTile(
                  title: Text(LocServ.inst.t('beacon_detection_threshold')),
                  subtitle: Text(
                    LocServ.inst.t('beacon_detection_threshold_desc', {
                      'v': '${cfg.rssiThresholdDbm}',
                    }),
                  ),
                ),
                Slider(
                  min: -100,
                  max: -40,
                  divisions: 60,
                  value: cfg.rssiThresholdDbm.toDouble().clamp(-100, -40),
                  label: '${cfg.rssiThresholdDbm} dBm',
                  onChanged: cfg.enabled
                      ? (v) => setState(
                          () => _config = cfg.copyWith(
                            rssiThresholdDbm: v.round(),
                          ),
                        )
                      : null,
                  onChangeEnd: (v) =>
                      _update(cfg.copyWith(rssiThresholdDbm: v.round())),
                ),
                ListTile(
                  title: Text(LocServ.inst.t('beacon_detection_cooldown')),
                  subtitle: Text(
                    LocServ.inst.t('beacon_detection_cooldown_desc', {
                      'v': (cfg.cooldownSec / 60).toStringAsFixed(0),
                    }),
                  ),
                ),
                Slider(
                  min: 60,
                  max: 1800,
                  divisions: 29,
                  value: cfg.cooldownSec.toDouble().clamp(60, 1800),
                  label: '${(cfg.cooldownSec / 60).toStringAsFixed(0)} min',
                  onChanged: cfg.enabled
                      ? (v) => setState(
                          () => _config = cfg.copyWith(cooldownSec: v.round()),
                        )
                      : null,
                  onChangeEnd: (v) =>
                      _update(cfg.copyWith(cooldownSec: v.round())),
                ),
                SwitchListTile(
                  title: Text(LocServ.inst.t('beacon_detection_auto_open')),
                  subtitle: Text(
                    LocServ.inst.t('beacon_detection_auto_open_desc'),
                  ),
                  value: cfg.autoOpenPlace,
                  onChanged: cfg.enabled
                      ? (v) => _update(cfg.copyWith(autoOpenPlace: v))
                      : null,
                ),
                SwitchListTile(
                  title: Text(LocServ.inst.t('beacon_detection_sound')),
                  subtitle: Text(LocServ.inst.t('beacon_detection_sound_desc')),
                  value: cfg.soundEnabled,
                  onChanged: cfg.enabled
                      ? (v) => _update(cfg.copyWith(soundEnabled: v))
                      : null,
                ),
                const Divider(),
                SwitchListTile(
                  title: Text(LocServ.inst.t('beacon_background_enable')),
                  subtitle: Text(
                    LocServ.inst.t('beacon_background_enable_desc'),
                  ),
                  value: cfg.backgroundEnabled,
                  onChanged: cfg.enabled ? _toggleBackground : null,
                ),
                ListTile(
                  title: Text(LocServ.inst.t('beacon_background_interval')),
                  subtitle: Text(
                    LocServ.inst.t('beacon_background_interval_desc', {
                      'v': '${cfg.backgroundScanIntervalSec}',
                    }),
                  ),
                ),
                Slider(
                  min: 5,
                  max: 60,
                  divisions: 11,
                  value: cfg.backgroundScanIntervalSec.toDouble().clamp(5, 60),
                  label: '${cfg.backgroundScanIntervalSec} s',
                  onChanged: cfg.enabled && cfg.backgroundEnabled
                      ? (v) => setState(
                          () => _config = cfg.copyWith(
                            backgroundScanIntervalSec: v.round(),
                          ),
                        )
                      : null,
                  onChangeEnd: (v) => _update(
                    cfg.copyWith(backgroundScanIntervalSec: v.round()),
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.sell_outlined),
                  title: Text(LocServ.inst.t('tag_management_title')),
                  subtitle: Text(LocServ.inst.t('tag_management_desc')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const BeaconTagsPage()),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.bluetooth_searching),
                  title: Text(LocServ.inst.t('beacon_lab')),
                  subtitle: Text(LocServ.inst.t('beacon_lab_desc')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const BeaconLabPage()),
                  ),
                ),
              ],
            ),
    );
  }
}
