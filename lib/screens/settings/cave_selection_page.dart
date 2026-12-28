import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/name_match_key.dart';
import 'package:speleoloc/utils/name_order.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

/// Lets the caver tick caves in a searchable list. Pops with the chosen
/// caves in name order, or with null when left without confirming.
class CaveSelectionPage extends ConsumerStatefulWidget {
  const CaveSelectionPage({super.key, this.initial = const <Uuid>{}});

  final Set<Uuid> initial;

  @override
  ConsumerState<CaveSelectionPage> createState() => _CaveSelectionPageState();
}

class _CaveSelectionPageState extends ConsumerState<CaveSelectionPage> {
  static final _log = AppLogger.of('CaveSelectionPage');

  List<Cave>? _caves;
  Map<Uuid, String> _areaTitles = const {};
  bool _loadFailed = false;
  String _query = '';
  final _chosen = <Uuid>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final repository = ref.read(caveRepositoryProvider);
    try {
      final caves = [
        for (final cave in await repository.getCaves())
          if (cave.deletedAt == null) cave,
      ]..sort((a, b) => compareNames(a.title, b.title));
      final areas = await repository.getSurfaceAreas();
      if (!mounted) return;
      setState(() {
        _caves = caves;
        _areaTitles = {for (final a in areas) a.uuid: a.title};
        // A cave deleted since it was chosen must not be counted.
        _chosen.addAll(caves.map((c) => c.uuid).where(widget.initial.contains));
      });
    } catch (e, st) {
      _log.warning('reading the caves to choose from failed', e, st);
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _retry() {
    setState(() => _loadFailed = false);
    unawaited(_load());
  }

  String? _areaOf(Cave cave) => _areaTitles[cave.surfaceAreaUuid];

  bool _matches(Cave cave) {
    final query = nameMatchKey(_query);
    return nameMatchKey(cave.title).contains(query) ||
        nameMatchKey(_areaOf(cave) ?? '').contains(query);
  }

  void _toggle(Cave cave, bool chosen) => setState(
    () => chosen ? _chosen.add(cave.uuid) : _chosen.remove(cave.uuid),
  );

  @override
  Widget build(BuildContext context) {
    final caves = _caves;
    return Scaffold(
      appBar: AppBar(title: Text(LocServ.inst.t('export_choose_caves'))),
      body: _loadFailed
          ? LoadErrorView(onRetry: _retry)
          : caves == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(child: _buildList(caves)),
    );
  }

  Widget _buildList(List<Cave> caves) {
    final shown = caves.where(_matches).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText: LocServ.inst.t('search'),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v.trim()),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Text(
                    LocServ.inst.t('export_no_caves_found'),
                    style: TextStyle(color: AppColors.of(context).mutedText),
                  ),
                )
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final cave = shown[i];
                    final area = _areaOf(cave);
                    return CheckboxListTile(
                      key: ValueKey(cave.uuid),
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(cave.title),
                      subtitle: area == null ? null : Text(area),
                      value: _chosen.contains(cave.uuid),
                      onChanged: (v) => _toggle(cave, v ?? false),
                    );
                  },
                ),
        ),
        // Counts every chosen cave, also those the search hides.
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(child: Text(chosenCavesText(_chosen.length))),
              FilledButton(
                onPressed: () => Navigator.pop(context, [
                  for (final cave in caves)
                    if (_chosen.contains(cave.uuid)) cave,
                ]),
                child: Text(LocServ.inst.t('done')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// How many caves are chosen, in words.
String chosenCavesText(int count) => count == 0
    ? LocServ.inst.t('export_caves_none_chosen')
    : LocServ.inst.plural('export_caves_chosen', count, {'count': '$count'});
