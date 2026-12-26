import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/utils/localization.dart';

/// The plural name of [kind], as a heading.
String searchKindLabel(SearchKind kind) => LocServ.inst.t(switch (kind) {
  SearchKind.place => 'search_kind_places',
  SearchKind.cave => 'caves',
  SearchKind.area => 'search_kind_areas',
  SearchKind.trip => 'search_kind_trips',
  SearchKind.document => 'documentation',
});

/// One search result: its name, what it belongs to, and the text that
/// matched, with the matching words standing out.
class SearchResultTile extends StatelessWidget {
  const SearchResultTile({super.key, required this.hit, required this.onTap});

  final SearchHit hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // A surface area's name stands for its caves in the index, so it can be
    // both what matched and what the line above says.
    final snippet = hit.snippet?.plain == hit.context ? null : hit.snippet;
    final page = _page();
    final details = [
      if (hit.context.isNotEmpty)
        Text(hit.context, maxLines: 1, overflow: TextOverflow.ellipsis),
      if (snippet != null)
        Text.rich(
          _marked(context, snippet),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      if (page != null)
        Text(page, style: Theme.of(context).textTheme.labelMedium),
    ];
    return ListTile(
      leading: Icon(switch (hit.kind) {
        SearchKind.place => Icons.place,
        SearchKind.cave => Icons.terrain,
        SearchKind.area => Icons.layers,
        SearchKind.trip => Icons.hiking,
        SearchKind.document => Icons.description,
      }),
      title: Text.rich(_marked(context, hit.title)),
      subtitle: details.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: details,
            ),
      onTap: onTap,
    );
  }

  String? _page() {
    final page = hit.page;
    if (page == null) return null;
    final others = hit.pageCount - 1;
    return others > 0
        ? LocServ.inst.plural('search_page_and_others', others, {
            'page': '$page',
            'count': '$others',
          })
        : LocServ.inst.t('search_page', {'page': '$page'});
  }

  TextSpan _marked(BuildContext context, MarkedText text) {
    // Weight as well as colour, so the match does not rest on colour alone.
    final match = TextStyle(
      fontWeight: FontWeight.bold,
      color: Theme.of(context).colorScheme.primary,
    );
    return TextSpan(
      children: [
        for (final piece in text.pieces)
          TextSpan(text: piece.text, style: piece.match ? match : null),
      ],
    );
  }
}
