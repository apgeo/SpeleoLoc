import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/ground_offer.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';

/// What the caver agreed to: the ground of an installation, or with a null
/// [offer] that of the open service.
class TerrainSourceChoice {
  const TerrainSourceChoice(this.offer);

  final GroundOffer? offer;
}

/// Finds out which installations have ground of [cells], lets the caver choose
/// where [wish] leaves it open, and then says what the download takes.
///
/// Ground that lies on another host than its installation is looked at only
/// once the caver has read that host's name and agreed. When it turns out not
/// to have the squares, that is said, and the open service offered.
class TerrainSourceDialog extends ConsumerStatefulWidget {
  const TerrainSourceDialog({
    super.key,
    required this.cells,
    required this.wish,
    required this.mayCost,
    this.server,
  });

  final Set<GroundTileId> cells;
  final GroundWish wish;

  /// The installation to look at first.
  final String? server;
  final bool mayCost;

  @override
  ConsumerState<TerrainSourceDialog> createState() =>
      _TerrainSourceDialogState();
}

class _TerrainSourceDialogState extends ConsumerState<TerrainSourceDialog> {
  static final _log = AppLogger.of('TerrainSourceDialog');

  /// Of what is asked now.
  var _cancel = DownloadCancel();

  /// Kept alive until the dialog is gone; a screen behind it may use the same.
  late final ProviderSubscription<AsyncValue<OfferedGrounds>> _grounds;

  /// Null while the installations are asked.
  List<GroundOffer>? _offers;

  /// Whether any installation offers ground, be it elsewhere.
  bool _anyOffered = false;
  List<TerrainArea> _held = const [];

  /// Null stands for the open service.
  GroundOffer? _chosen;

  /// The offer the caver has agreed to and that is looked at now.
  GroundOffer? _checking;

  /// The caver did not wait for the installations.
  bool _skipped = false;

  /// Why ground the caver had agreed to is of no use after all.
  String? _outcome;

  @override
  void initState() {
    super.initState();
    _grounds = ref.listenManual(offeredGroundsProvider, (_, _) {});
    unawaited(_find());
  }

  @override
  void dispose() {
    _cancel.cancel();
    _grounds.close();
    super.dispose();
  }

  Future<void> _find() async {
    var offers = const <GroundOffer>[];
    try {
      final downloader = ref.read(serverGroundDownloaderProvider);
      final answers = ref.read(offeredGroundsProvider.future);
      _held = await ref.read(terrainAreasProvider.future);
      final grounds = await answers;
      _anyOffered = grounds.offered.isNotEmpty;
      if (!mounted || _skipped) return;
      offers = await GroundOffer.find(
        grounds,
        widget.cells,
        downloader: downloader,
        held: _held,
        cancel: _cancel,
        mayCost: widget.mayCost,
        server: widget.server,
      );
    } catch (e, st) {
      // The open service is still there.
      _log.warning('The ground of the installations was not found', e, st);
    }
    if (!mounted || _skipped) return;
    setState(() {
      _offers = offers;
      _chosen = offers.firstOrNull;
    });
  }

  /// Ends the asking: the caver would rather have the open service's ground.
  void _askNoMore() {
    _cancel.cancel();
    _cancel = DownloadCancel();
    setState(() {
      _skipped = true;
      _offers ??= const [];
      _checking = null;
      _chosen = null;
    });
  }

  Future<void> _agree() async {
    final chosen = _chosen;
    if (chosen == null || chosen.isChecked) {
      Navigator.pop(context, TerrainSourceChoice(chosen));
      return;
    }
    setState(() {
      _checking = chosen;
      _outcome = null;
    });
    GroundOffer? found;
    var answered = true;
    try {
      found = await GroundOffer.check(
        chosen.ground,
        widget.cells,
        downloader: ref.read(serverGroundDownloaderProvider),
        held: _held,
        cancel: _cancel,
      );
    } on TerrainDownloadException catch (e) {
      _log.info('ground on another host could not be looked at: $e');
      answered = false;
    }
    if (!mounted || !identical(_checking, chosen)) return;
    if (found != null && found.cells.length == widget.cells.length) {
      Navigator.pop(context, TerrainSourceChoice(found));
      return;
    }
    // Less than was agreed to, so it is asked again.
    setState(() {
      _checking = null;
      _offers = [
        for (final offer in _offers!)
          if (!identical(offer, chosen)) offer else ?found,
      ];
      _chosen = found;
      _outcome = found != null
          ? null
          : LocServ.inst.t(
              answered ? 'terrain_source_not_there' : 'terrain_source_silent',
              {'site': chosen.ground.siteName, 'other': TerrainSource.siteName},
            );
    });
  }

  /// Whether the chosen squares have ground from elsewhere that stays.
  bool _keepsOther() {
    final chosen = _chosen;
    final sourceId = chosen?.ground.sourceId ?? TerrainSource.id;
    final cells = chosen?.cells ?? widget.cells;
    return _held.any(
      (area) =>
          area.isUsableCell &&
          cells.contains(area.key.cell) &&
          area.key.sourceId != sourceId &&
          !(chosen?.replaced.contains(area.key) ?? false),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final offers = _offers;
    final checking = _checking;
    if (offers == null || checking != null) {
      return AlertDialog(
        content: Row(
          spacing: 16,
          children: [
            const CircularProgressIndicator(),
            Expanded(
              child: Text(
                checking == null
                    ? loc.t('terrain_source_asking')
                    : loc.t('terrain_source_asking_site', {
                        'site': checking.ground.siteName,
                      }),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.t('cancel')),
          ),
          TextButton(
            onPressed: _askNoMore,
            child: Text(
              loc.t('terrain_source_skip', {'source': TerrainSource.name}),
            ),
          ),
        ],
      );
    }
    final chosen = _chosen;
    final cells = chosen?.cells ?? widget.cells;
    return TerrainDownloadDialog(
      areas: cells.length,
      mayCost: widget.mayCost,
      ground: chosen?.ground,
      source: [
        if (_outcome case final outcome?)
          Text(outcome)
        else if (offers.isEmpty &&
            !_skipped &&
            (_anyOffered || widget.wish != GroundWish.ask))
          Text(
            loc.t('terrain_source_fallback', {'site': TerrainSource.siteName}),
          ),
        if (offers.isNotEmpty &&
            (widget.wish == GroundWish.ask || chosen == null))
          _Choice(
            offers: offers,
            chosen: chosen,
            onChosen: (offer) => setState(() => _chosen = offer),
          )
        else if (chosen != null)
          Text(
            loc.t('terrain_areas_from', {
              'source': chosen.ground.origin.serverName,
            }),
          ),
        if (chosen != null && !chosen.isChecked)
          Text(
            loc.t('terrain_source_unchecked', {'site': chosen.ground.siteName}),
          ),
        if (cells.length < widget.cells.length)
          Text(
            loc.t('terrain_source_partly', {
              'server': chosen!.ground.origin.serverName,
              'count': '${cells.length}',
              'total': '${widget.cells.length}',
              'site': TerrainSource.siteName,
            }),
          ),
        if (chosen != null && chosen.replaced.isNotEmpty)
          Text(loc.t('terrain_source_replaces')),
        if (_keepsOther()) Text(loc.t('terrain_source_both_kept')),
      ],
      onAgreed: () => unawaited(_agree()),
    );
  }
}

/// The sources to choose from: each installation's ground with what it says of
/// its makers, then the open service.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.offers,
    required this.chosen,
    required this.onChosen,
  });

  final List<GroundOffer> offers;
  final GroundOffer? chosen;
  final ValueChanged<GroundOffer?> onChosen;

  /// Null stands for the open service, so the place in [offers] is the value.
  static const int _openService = -1;

  String _about(GroundOffer offer) {
    final ground = offer.ground;
    final sameServer = offers.where(
      (other) => other.ground.origin.server == ground.origin.server,
    );
    return [
      ?ground.attribution,
      if (ground.licence case final licence?)
        LocServ.inst.t('terrain_areas_licence', {'licence': licence}),
      // What else tells two grounds of one installation apart.
      if (sameServer.length > 1)
        LocServ.inst.t('terrain_source_version', {
          'version': ground.origin.version,
        }),
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    return RadioGroup<int>(
      groupValue: chosen == null ? _openService : offers.indexOf(chosen!),
      onChanged: (at) => onChosen(at == _openService ? null : offers[at!]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(loc.t('terrain_source_choose')),
          for (final (at, offer) in offers.indexed)
            RadioListTile<int>(
              contentPadding: EdgeInsets.zero,
              value: at,
              title: Text(offer.ground.origin.serverName),
              subtitle: switch (_about(offer)) {
                '' => null,
                final about => Text(about),
              },
            ),
          RadioListTile<int>(
            contentPadding: EdgeInsets.zero,
            value: _openService,
            title: const Text(TerrainSource.name),
            subtitle: Text(loc.t('terrain_source_open_service')),
          ),
        ],
      ),
    );
  }
}
