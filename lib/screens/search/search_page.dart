import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/search_providers.dart';
import 'package:speleoloc/screens/search/open_search_hit.dart';
import 'package:speleoloc/screens/search/search_result_tile.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/services/search/search_service.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

/// Finds places, caves, areas, trips and documents by the words in them.
///
/// While the page is open it also reads the text of documents not read
/// before; results appear as they are read.
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage>
    with AppBarMenuMixin<SearchPage> {
  static const _typingPause = Duration(milliseconds: 250);

  /// How often results follow the documents being read.
  static const _readingRefresh = Duration(seconds: 2);

  final _log = AppLogger.of('SearchPage');
  final _text = TextEditingController();
  Timer? _typing;
  StreamSubscription<DocumentReadProgress>? _reading;
  DocumentReadProgress? _progress;
  DateTime _lastFollow = DateTime(0);

  /// Null until something has been searched for.
  List<SearchGroup>? _groups;
  SearchKind? _only;
  bool _failed = false;

  /// Counts the searches: only the latest may show its results.
  int _search = 0;

  SearchService get _service => ref.read(searchServiceProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _typing?.cancel();
    unawaited(_reading?.cancel());
    _text.dispose();
    super.dispose();
  }

  /// Takes in what changed since the index was last filled.
  Future<void> _refresh() async {
    try {
      await _service.refreshRecords();
    } catch (e, st) {
      _log.warning('filling the search index failed', e, st);
      if (mounted) setState(() => _failed = true);
      return;
    }
    if (!mounted) return;
    setState(() => _failed = false);
    await _run();
    if (mounted) _readDocuments();
  }

  void _readDocuments() {
    unawaited(_reading?.cancel());
    _reading = _service.readDocuments().listen(
      (progress) {
        setState(() => _progress = progress);
        final now = DateTime.now();
        if (progress.finished ||
            now.difference(_lastFollow) > _readingRefresh) {
          _lastFollow = now;
          if (progress.done > 0) unawaited(_run());
        }
      },
      onError: (Object e, StackTrace st) {
        // Names and descriptions can still be searched.
        _log.warning('reading the documents stopped', e, st);
        if (mounted) setState(() => _progress = null);
      },
      cancelOnError: true,
    );
  }

  void _onTyped(String _) {
    _typing?.cancel();
    _typing = Timer(_typingPause, () => unawaited(_run()));
    // The clear button follows the text at once.
    setState(() {});
  }

  void _clear() {
    _typing?.cancel();
    _text.clear();
    unawaited(_run());
  }

  Future<void> _run() async {
    final search = ++_search;
    final text = _text.text;
    if (text.trim().isEmpty) {
      setState(() {
        _groups = null;
        _only = null;
      });
      return;
    }
    try {
      final groups = await _service.search(text);
      if (!mounted || search != _search) return;
      setState(() {
        _groups = groups;
        if (groups.every((g) => g.kind != _only)) _only = null;
      });
    } catch (e, st) {
      _log.warning('searching failed', e, st);
      if (mounted && search == _search) setState(() => _failed = true);
    }
  }

  Future<void> _open(SearchHit hit) async {
    FocusScope.of(context).unfocus();
    await openSearchHit(context, ref, hit);
    // What was opened may have been renamed or deleted there.
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _text,
          autofocus: true,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: loc.t('search_hint'),
            border: InputBorder.none,
          ),
          onChanged: _onTyped,
        ),
        actions: [
          if (_text.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              tooltip: loc.t('search_clear'),
              onPressed: _clear,
            ),
          buildAppBarMenuButton(),
        ],
      ),
      body: _failed
          ? LoadErrorView(
              message: loc.t('search_failed'),
              onRetry: () => unawaited(_refresh()),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_progress case final progress?)
                  _DocumentReadingLine(progress: progress),
                Expanded(child: _buildResults()),
              ],
            ),
    );
  }

  Widget _buildResults() {
    final loc = LocServ.inst;
    final groups = _groups;
    if (groups == null) return _Message(loc.t('search_intro'));
    if (groups.isEmpty) return _Message(loc.t('search_no_results'));
    final shown = [
      for (final group in groups)
        if (_only == null || group.kind == _only) group,
    ];
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (groups.length > 1)
          SliverToBoxAdapter(child: _buildKindChoice(groups)),
        for (final group in shown) ...[
          SliverToBoxAdapter(child: _GroupHeader(group: group)),
          SliverList.builder(
            itemCount: group.hits.length,
            itemBuilder: (context, i) => SearchResultTile(
              hit: group.hits[i],
              onTap: () => unawaited(_open(group.hits[i])),
            ),
          ),
        ],
        SliverPadding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
          ),
        ),
      ],
    );
  }

  Widget _buildKindChoice(List<SearchGroup> groups) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Row(
      children: [
        for (final kind in [null, ...groups.map((g) => g.kind)])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(
                kind == null
                    ? LocServ.inst.t('search_all_kinds')
                    : searchKindLabel(kind),
              ),
              selected: _only == kind,
              onSelected: (_) => setState(() => _only = kind),
            ),
          ),
      ],
    ),
  );
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group});

  final SearchGroup group;

  @override
  Widget build(BuildContext context) {
    final count = '${group.hits.length}${group.truncated ? '+' : ''}';
    return Container(
      color: AppColors.of(context).subtleFill,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Text(
        '${searchKindLabel(group.kind)} ($count)',
        style: Theme.of(context).textTheme.titleSmall,
      ),
    );
  }
}

/// Says that documents are still being read, or which cannot be searched.
class _DocumentReadingLine extends StatelessWidget {
  const _DocumentReadingLine({required this.progress});

  final DocumentReadProgress progress;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    if (progress.finished && progress.withoutText == 0) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!progress.finished)
          LinearProgressIndicator(value: progress.done / progress.total),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: Text(
            progress.finished
                ? loc.plural(
                    'search_documents_without_text',
                    progress.withoutText,
                    {'count': '${progress.withoutText}'},
                  )
                : loc.t('search_reading_documents', {
                    'done': '${progress.done}',
                    'total': '${progress.total}',
                  }),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: AppColors.of(context).secondaryText),
    ),
  );
}
