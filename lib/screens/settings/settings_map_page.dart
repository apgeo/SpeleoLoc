import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/map/map_mbtiles_config.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:speleoloc/services/storage/picked_file_cache.dart';
import 'package:speleoloc/state/coordinate_format_notifier.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/coordinate_formats.dart';
import 'package:speleoloc/utils/format_bytes.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/map/mbtiles_delete_dialog.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/utils/app_colors.dart';

/// Surface-map settings: MBTiles auto-load toggle, the app-managed folder
/// the files are read from, and the per-file base/overlay role and delete.
class SettingsMapPage extends ConsumerStatefulWidget {
  const SettingsMapPage({super.key});

  @override
  ConsumerState<SettingsMapPage> createState() => _SettingsMapPageState();
}

class _SettingsMapPageState extends ConsumerState<SettingsMapPage> {
  MapMbTilesConfig _config = const MapMbTilesConfig();
  List<MbTilesDescriptor> _files = [];
  String _folderPath = '';
  bool _loading = true;
  bool _loadFailed = false;
  bool _importing = false;
  bool _deleting = false;
  bool _tileCacheEnabled = true;
  int? _tileCacheBytes;

  bool get _busy => _loading || _importing || _deleting;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final registry = ref.read(mbTilesRegistryProvider);
    final Map<String, dynamic> configJson;
    final Directory dir;
    final List<MbTilesDescriptor> files;
    final String? cacheEnabledRaw;
    try {
      (configJson, dir, files, cacheEnabledRaw) = await (
        ref
            .read(configurationRepositoryProvider)
            .readJson(mapMbtilesConfigKey, defaults: () => <String, dynamic>{}),
        registry.ensureDirectory(),
        registry.scan(),
        ref
            .read(configurationRepositoryProvider)
            .readString(tileCacheEnabledKey),
      ).wait;
    } catch (e, st) {
      _showLoadFailed('loading the map settings failed', e, st);
      return;
    }
    _config = MapMbTilesConfig.fromJson(configJson);
    _folderPath = dir.path;
    _files = files;
    _tileCacheEnabled = cacheEnabledRaw != 'false';
    if (!mounted) return;
    setState(() {
      _loadFailed = false;
      _loading = false;
    });
    unawaited(_refreshTileCacheSize());
  }

  void _showLoadFailed(String what, Object e, StackTrace st) {
    log.warning(what, e, st);
    if (!mounted) return;
    setState(() {
      _loadFailed = true;
      _loading = false;
    });
  }

  void _retry() {
    setState(() {
      _loadFailed = false;
      _loading = true;
    });
    unawaited(_load());
  }

  Future<void> _refreshTileCacheSize() async {
    try {
      final cache = await ref.read(tileDiskCacheProvider.future);
      final bytes = await cache.totalSizeBytes();
      if (mounted) setState(() => _tileCacheBytes = bytes);
    } catch (_) {
      // Size stays unknown; the tile just shows no number.
    }
  }

  Future<void> _setTileCacheEnabled(bool enabled) async {
    setState(() => _tileCacheEnabled = enabled);
    await ref
        .read(configurationRepositoryProvider)
        .writeString(tileCacheEnabledKey, enabled ? 'true' : 'false');
  }

  Future<void> _clearTileCache() async {
    try {
      final cache = await ref.read(tileDiskCacheProvider.future);
      await cache.clear();
      SnackBarService.showSuccess(LocServ.inst.t('map_tile_cache_cleared'));
    } catch (e, st) {
      log.warning('clearing the tile cache failed', e, st);
      SnackBarService.showError(LocServ.inst.t('map_tile_cache_clear_failed'));
    }
    await _refreshTileCacheSize();
  }

  Future<void> _saveConfig(MapMbTilesConfig config) async {
    setState(() => _config = config);
    await ref
        .read(configurationRepositoryProvider)
        .writeJson(mapMbtilesConfigKey, config.toJson());
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final List<MbTilesDescriptor> files;
    try {
      files = await ref.read(mbTilesRegistryProvider).scan();
    } catch (e, st) {
      // A half-read folder would show files that are not there, or hide
      // ones that are; the error view's retry reloads everything.
      _showLoadFailed('rescanning the MBTiles folder failed', e, st);
      return;
    }
    if (!mounted) return;
    setState(() {
      _files = files;
      _loading = false;
    });
  }

  /// Browses for a `.mbtiles` file via the system document picker and copies
  /// it into the scan folder. `FileType.any` (rather than an extension
  /// filter) keeps `.mbtiles` selectable on Android, whose picker may not
  /// know that MIME type; the extension is validated on import instead. The
  /// picker grants per-file access, so no storage permission is requested.
  Future<void> _importMbTiles() async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(allowMultiple: false);
    } catch (e, st) {
      log.warning('picking the MBTiles file failed', e, st);
      SnackBarService.showError(LocServ.inst.t('map_mbtiles_import_failed'));
      return;
    }
    final sourcePath = picked?.files.single.path;
    if (sourcePath == null) return; // cancelled, or no accessible path
    try {
      await _copyIntoFolder(sourcePath, overwrite: false);
    } finally {
      // The picker's own copy of a file of a gigabyte or more would
      // otherwise stay beside the imported one. Only once the overwrite
      // question is answered: the copy is what an overwrite imports.
      await clearPickedFileCopies();
    }
  }

  Future<void> _copyIntoFolder(
    String sourcePath, {
    required bool overwrite,
  }) async {
    final loc = LocServ.inst;
    setState(() => _importing = true);
    try {
      final descriptor = await ref
          .read(mbTilesRegistryProvider)
          .importFromPath(sourcePath, overwrite: overwrite);
      if (!mounted) return;
      // A valid but vector (pbf) file imports fine; warn since the map can
      // only render raster tiles (it is still listed, flagged unsupported).
      if (descriptor.metadata.isRaster) {
        SnackBarService.showSuccess(
          loc
              .t('map_mbtiles_import_success')
              .replaceAll('{name}', descriptor.fileName),
        );
      } else {
        SnackBarService.showWarning(
          loc
              .t('map_mbtiles_import_vector_warning')
              .replaceAll('{name}', descriptor.fileName),
        );
      }
      await _refresh();
    } on MbTilesImportException catch (e) {
      if (!mounted) return;
      switch (e.error) {
        case MbTilesImportError.wrongExtension:
          SnackBarService.showError(loc.t('map_mbtiles_import_wrong_type'));
        case MbTilesImportError.notReadable:
          SnackBarService.showError(loc.t('map_mbtiles_import_unreadable'));
        case MbTilesImportError.alreadyExists:
          await _confirmAndOverwrite(sourcePath, e.fileName ?? '');
      }
    } catch (e, st) {
      log.warning('importing the MBTiles file failed', e, st);
      if (mounted) {
        SnackBarService.showError(loc.t('map_mbtiles_import_failed'));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _deleteFile(MbTilesDescriptor file) async {
    final loc = LocServ.inst;
    final confirmed = await showMbTilesDeleteDialog(
      context,
      name: file.displayName,
    );
    if (!confirmed || !mounted) return;
    setState(() => _deleting = true);
    try {
      await ref.read(mbTilesDeletionServiceProvider).delete(file.fileName);
      SnackBarService.showSuccess(
        loc.t('map_mbtiles_deleted').replaceAll('{name}', file.fileName),
      );
    } catch (e, st) {
      log.warning('deleting the MBTiles file failed', e, st);
      SnackBarService.showError(
        loc.t('map_mbtiles_delete_failed').replaceAll('{name}', file.fileName),
      );
    }
    if (!mounted) return;
    // The deletion also changed the stored roles; reload both so a later
    // role change does not write the deleted file's role back.
    setState(() {
      _deleting = false;
      _loading = true;
    });
    await _load();
  }

  Future<void> _confirmAndOverwrite(String sourcePath, String fileName) async {
    final loc = LocServ.inst;
    final overwrite = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.t('map_mbtiles_import_exists_title')),
        content: Text(
          loc
              .t('map_mbtiles_import_exists_message')
              .replaceAll('{name}', fileName),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(loc.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(loc.t('map_mbtiles_import_overwrite')),
          ),
        ],
      ),
    );
    if (overwrite == true) {
      await _copyIntoFolder(sourcePath, overwrite: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    return Scaffold(
      appBar: AppBar(
        title: Text(loc.t('settings_map')),
        actions: [
          IconButton(
            icon: const Icon(Icons.file_upload),
            tooltip: loc.t('map_mbtiles_import'),
            onPressed: _busy || _loadFailed ? null : _importMbTiles,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: loc.t('map_mbtiles_refresh'),
            onPressed: _busy || _loadFailed ? null : _refresh,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? LoadErrorView(onRetry: _retry)
          : ListView(
              children: [
                _buildCoordinateFormatTile(loc),
                SwitchListTile(
                  title: Text(loc.t('map_tile_cache')),
                  subtitle: Text(loc.t('map_tile_cache_desc')),
                  value: _tileCacheEnabled,
                  onChanged: (v) => unawaited(_setTileCacheEnabled(v)),
                ),
                ListTile(
                  leading: const Icon(Icons.storage),
                  title: Text(loc.t('map_tile_cache_size')),
                  subtitle: _tileCacheBytes == null
                      ? null
                      : Text(formatByteSize(_tileCacheBytes!)),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: loc.t('map_tile_cache_clear'),
                    onPressed: () => unawaited(_clearTileCache()),
                  ),
                ),
                const Divider(),
                SwitchListTile(
                  title: Text(loc.t('map_mbtiles_auto_load')),
                  subtitle: Text(loc.t('map_mbtiles_auto_load_desc')),
                  value: _config.autoLoad,
                  onChanged: (v) =>
                      unawaited(_saveConfig(_config.copyWith(autoLoad: v))),
                ),
                ListTile(
                  title: Text(loc.t('map_mbtiles_folder')),
                  subtitle: Text(_folderPath),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy, size: 20),
                    tooltip: loc.t('map_mbtiles_folder_copy'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _folderPath));
                      SnackBarService.showInfo(
                        loc.t('map_mbtiles_folder_copied'),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Text(
                    loc.t('map_mbtiles_folder_desc'),
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.of(context).mutedText,
                    ),
                  ),
                ),
                ListTile(
                  leading: _importing
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.file_upload),
                  title: Text(loc.t('map_mbtiles_import')),
                  subtitle: Text(loc.t('map_mbtiles_import_desc')),
                  onTap: _busy ? null : _importMbTiles,
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    loc.t('map_mbtiles_files'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (_files.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      loc.t('map_mbtiles_none_found'),
                      style: TextStyle(color: AppColors.of(context).mutedText),
                    ),
                  ),
                for (final file in _files) _buildFileTile(file),
              ],
            ),
    );
  }

  Widget _buildCoordinateFormatTile(LocServ loc) {
    final format = watchCoordinateFormat(ref);
    // The choice sits under the title rather than beside it: the format
    // names are long in English, and at a large system font a trailing
    // dropdown is wider than a tile allows, which breaks the tile's layout.
    return ListTile(
      leading: const Icon(Icons.explore),
      title: Text(loc.t('settings_coordinate_format')),
      subtitle: DropdownButton<CoordinateDisplayFormat>(
        value: format,
        isExpanded: true,
        underline: const SizedBox.shrink(),
        items: [
          for (final f in CoordinateDisplayFormat.values)
            DropdownMenuItem(
              value: f,
              child: Text(loc.t('coordinate_format_${f.id}')),
            ),
        ],
        onChanged: (f) {
          if (f != null) {
            unawaited(ref.read(coordinateFormatProvider.notifier).set(f));
          }
        },
      ),
    );
  }

  Widget _buildFileTile(MbTilesDescriptor file) {
    final loc = LocServ.inst;
    final meta = file.metadata;
    final zoomInfo = (meta.minZoom != null || meta.maxZoom != null)
        ? ' · z${meta.minZoom ?? '?'}–${meta.maxZoom ?? '?'}'
        : '';
    return ListTile(
      leading: Icon(
        meta.isRaster ? Icons.layers : Icons.block,
        color: meta.isRaster ? null : Colors.red[300],
      ),
      title: Text(file.displayName, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        meta.isRaster
            ? '${file.fileName} · ${meta.format}$zoomInfo'
            : '${file.fileName} · ${loc.t('map_mbtiles_unsupported_format')}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (meta.isRaster)
            DropdownButton<MbTilesRole>(
              value: _config.roleOf(file.fileName),
              underline: const SizedBox.shrink(),
              items: [
                DropdownMenuItem(
                  value: MbTilesRole.base,
                  child: Text(loc.t('map_mbtiles_role_base')),
                ),
                DropdownMenuItem(
                  value: MbTilesRole.overlay,
                  child: Text(loc.t('map_mbtiles_role_overlay')),
                ),
              ],
              onChanged: (role) {
                if (role != null) {
                  unawaited(_saveConfig(_config.withRole(file.fileName, role)));
                }
              },
            ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: loc.t('map_mbtiles_delete'),
            onPressed: _busy ? null : () => unawaited(_deleteFile(file)),
          ),
        ],
      ),
    );
  }
}
