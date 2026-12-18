import 'dart:async';
import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/beacon_tag_edit_page.dart';
import 'package:speleoloc/services/beacon/beacon_photo_store.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/utils/name_order.dart';

/// Tag management: every registered tag across all caves with its
/// user-given title, photo thumbnail and assigned place. Tapping a tag
/// opens [BeaconTagEditPage] (title, description, photo, place shortcut).
/// Entry point: Settings → Beacon detection.
class BeaconTagsPage extends ConsumerStatefulWidget {
  const BeaconTagsPage({super.key});

  @override
  ConsumerState<BeaconTagsPage> createState() => _BeaconTagsPageState();
}

class _BeaconTagsPageState extends ConsumerState<BeaconTagsPage> {
  List<BeaconWithPlace> _tags = [];
  bool _loading = true;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<BeaconWithPlace> tags;
    try {
      tags = await ref.read(beaconRepositoryProvider).getAllBeacons();
    } catch (e, st) {
      AppLogger.of('BeaconTagsPage').warning('loading the tags failed', e, st);
      if (mounted) {
        setState(() {
          _loadFailed = true;
          _loading = false;
        });
      }
      return;
    }
    if (!mounted) return;
    tags.sort((a, b) {
      final byCave = compareNames(a.caveTitle, b.caveTitle);
      if (byCave != 0) return byCave;
      return compareNames(a.cavePlace.title, b.cavePlace.title);
    });
    setState(() {
      _tags = tags;
      _loadFailed = false;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(LocServ.inst.t('tag_management_title'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? LoadErrorView(onRetry: _retry)
          : _tags.isEmpty
          ? Center(child: Text(LocServ.inst.t('tag_management_empty')))
          : ListView.separated(
              itemCount: _tags.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) => _tile(_tags[i]),
            ),
    );
  }

  Widget _tile(BeaconWithPlace item) {
    final b = item.beacon;
    final isRuuvi = b.beaconType == BeaconTypes.ruuvi;
    final identity = isRuuvi
        ? b.macAddress ?? ''
        : 'major ${b.major} / minor ${b.minor}';
    final lastSeen = b.lastSeenAt != null
        ? DateFormat(
            'yyyy-MM-dd HH:mm',
          ).format(DateTime.fromMillisecondsSinceEpoch(b.lastSeenAt!))
        : LocServ.inst.t('beacon_never_seen');
    final title = b.title?.trim().isNotEmpty == true
        ? b.title!
        : (b.model ?? identity);
    return ListTile(
      leading: _TagThumbnail(item: item),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        '${item.caveTitle} · ${item.cavePlace.title}\n'
        '$identity · ${LocServ.inst.t('beacon_last_seen')}: $lastSeen',
        style: const TextStyle(fontSize: 12),
      ),
      isThreeLine: true,
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => BeaconTagEditPage(item: item),
          ),
        );
        // Title/photo may have changed in the editor.
        await _load();
      },
    );
  }
}

/// Photo thumbnail with the tag-kind icon as fallback.
class _TagThumbnail extends StatefulWidget {
  const _TagThumbnail({required this.item});

  final BeaconWithPlace item;

  @override
  State<_TagThumbnail> createState() => _TagThumbnailState();
}

class _TagThumbnailState extends State<_TagThumbnail> {
  // Looked up once per tag, not on every rebuild of the list.
  late Future<File?> _photo = BeaconPhotoStore.find(widget.item.beacon.uuid);

  @override
  void didUpdateWidget(_TagThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.beacon.uuid != widget.item.beacon.uuid) {
      _photo = BeaconPhotoStore.find(widget.item.beacon.uuid);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isRuuvi = widget.item.beacon.beaconType == BeaconTypes.ruuvi;
    return FutureBuilder<File?>(
      future: _photo,
      builder: (context, snapshot) {
        final photo = snapshot.data;
        if (photo == null) {
          return CircleAvatar(
            child: Icon(isRuuvi ? Icons.sensors : Icons.wifi_tethering),
          );
        }
        return ClipOval(
          child: Image.file(photo, width: 40, height: 40, fit: BoxFit.cover),
        );
      },
    );
  }
}
