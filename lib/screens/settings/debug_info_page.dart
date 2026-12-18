import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/settings/debug_config_dialog.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

class DebugInfoPage extends ConsumerStatefulWidget {
  const DebugInfoPage({super.key});

  @override
  ConsumerState<DebugInfoPage> createState() => _DebugInfoPageState();
}

class _DebugInfoPageState extends ConsumerState<DebugInfoPage> {
  String? _dbPath;
  String? _dataDir;
  List<Configuration> _configs = [];
  bool _loading = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final Directory dir;
    final List<Configuration> configs;
    try {
      dir = await getApplicationDocumentsDirectory();
      configs = await ref.read(configurationRepositoryProvider).getAllRows();
    } catch (e, st) {
      AppLogger.of('DebugInfo').warning('debug info not loaded', e, st);
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _loadFailed = false;
      _dataDir = dir.path;
      _dbPath = p.join(dir.path, 'speleo_loc.sqlite');
      _configs = configs;
      _loading = false;
    });
  }

  // Runs after a save, by which time the page may have closed.
  Future<void> _reload() async {
    if (!mounted) return;
    setState(() => _loading = true);
    await _load();
  }

  void _copyToClipboard(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(LocServ.inst.t('debug_info_copied')),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  Future<void> _editConfig(Configuration config) async {
    final entry = await showDebugConfigDialog(
      context,
      fixedKey: config.title,
      initialValue: config.value ?? '',
    );
    if (entry == null || !mounted) return;
    await ref
        .read(configurationRepositoryProvider)
        .replaceRow(
          Configuration(
            id: config.id,
            title: config.title,
            value: entry.value.isEmpty ? null : entry.value,
            isSynced: config.isSynced,
            createdAt: config.createdAt,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
    await _reload();
  }

  Future<void> _addConfig() async {
    final entry = await showDebugConfigDialog(context);
    if (entry == null || entry.key.isEmpty || !mounted) return;
    try {
      await ref
          .read(configurationRepositoryProvider)
          .insertRow(
            ConfigurationsCompanion.insert(
              title: entry.key,
              value: drift.Value(entry.value.isEmpty ? null : entry.value),
            ),
          );
    } catch (e, st) {
      // The key is unique, so a repeated one lands here.
      AppLogger.of('DebugInfo').warning('config not added', e, st);
      SnackBarService.showError(LocServ.inst.t('debug_config_add_failed'));
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(LocServ.inst.t('debug_info_title')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: LocServ.inst.t('debug_info_refresh'),
            onPressed: _reload,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addConfig,
        tooltip: LocServ.inst.t('debug_info_add_config'),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? LoadErrorView(onRetry: () => unawaited(_reload()))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _InfoCard(
                  label: LocServ.inst.t('debug_info_data_dir'),
                  value: _dataDir ?? '',
                  onCopy: () => _copyToClipboard(_dataDir ?? ''),
                ),
                const SizedBox(height: 12),
                _InfoCard(
                  label: LocServ.inst.t('debug_info_db_path'),
                  value: _dbPath ?? '',
                  onCopy: () => _copyToClipboard(_dbPath ?? ''),
                  extra: _dbPath != null
                      ? Text(
                          File(_dbPath!).existsSync()
                              ? LocServ.inst.t('debug_info_file_exists')
                              : LocServ.inst.t('debug_info_file_missing'),
                          style: TextStyle(
                            fontSize: 12,
                            color: File(_dbPath!).existsSync()
                                ? Colors.green
                                : Colors.red,
                          ),
                        )
                      : null,
                ),
                const SizedBox(height: 24),
                Text(
                  LocServ.inst.t('debug_info_configurations'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (_configs.isEmpty)
                  const Center(child: Text('—'))
                else
                  ..._configs.map(
                    (cfg) => Card(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      child: ListTile(
                        title: Text(
                          cfg.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          cfg.value ?? '(null)',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Tooltip(
                              message: cfg.isSynced == 1
                                  ? LocServ.inst.t('synced')
                                  : LocServ.inst.t('not_synced'),
                              child: Icon(
                                cfg.isSynced == 1
                                    ? Icons.cloud_done_outlined
                                    : Icons.cloud_off_outlined,
                                size: 18,
                                color: cfg.isSynced == 1
                                    ? Colors.green
                                    : Colors.grey,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.copy, size: 18),
                              tooltip: LocServ.inst.t('debug_info_copy_value'),
                              onPressed: () =>
                                  _copyToClipboard(cfg.value ?? ''),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit, size: 18),
                              tooltip: LocServ.inst.t('debug_info_edit_value'),
                              onPressed: () => _editConfig(cfg),
                            ),
                          ],
                        ),
                        onTap: () => _editConfig(cfg),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onCopy;
  final Widget? extra;

  const _InfoCard({
    required this.label,
    required this.value,
    required this.onCopy,
    this.extra,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, size: 18),
                  tooltip: LocServ.inst.t('debug_info_copy_value'),
                  onPressed: onCopy,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            if (extra != null) ...[const SizedBox(height: 4), extra!],
          ],
        ),
      ),
    );
  }
}
