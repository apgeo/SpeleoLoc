import 'package:speleoloc/utils/uuid.dart';

/// What a search result is, in the order the kinds are listed.
enum SearchKind { place, cave, area, trip, document }

/// One searchable record, as it goes into the index.
class SearchRecord {
  const SearchRecord({
    required this.kind,
    required this.uuid,
    required this.title,
    this.caveUuid,
    this.codes = '',
    this.body = '',
    this.context = '',
  });

  final SearchKind kind;
  final Uuid uuid;

  /// The cave it belongs to; for a cave, itself.
  final Uuid? caveUuid;
  final String title;

  /// Short identifiers printed on labels.
  final String codes;
  final String body;

  /// The names of what it belongs to, shown under the title.
  final String context;
}

/// Text cut into plain and matching pieces.
class MarkedText {
  const MarkedText(this.pieces);

  /// Reads the text the index returns, where [start] and [end] stand around
  /// each match.
  factory MarkedText.parse(String text) {
    final pieces = <({String text, bool match})>[];
    var match = false;
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isEmpty) return;
      pieces.add((text: buffer.toString(), match: match));
      buffer.clear();
    }

    for (final unit in text.split('')) {
      if (unit == start || unit == end) {
        flush();
        match = unit == start;
      } else {
        buffer.write(unit);
      }
    }
    flush();
    return MarkedText(pieces);
  }

  /// Private-use characters, which no text the app stores has a reason to
  /// hold; what is indexed is stripped of them.
  static const start = '\uE000';
  static const end = '\uE001';

  static String strip(String text) =>
      text.replaceAll(start, '').replaceAll(end, '');

  final List<({String text, bool match})> pieces;

  bool get hasMatch => pieces.any((p) => p.match);

  String get plain => pieces.map((p) => p.text).join();
}

/// One search result.
class SearchHit {
  const SearchHit({
    required this.kind,
    required this.uuid,
    required this.title,
    required this.context,
    this.caveUuid,
    this.snippet,
    this.page,
    this.pageCount = 0,
  });

  final SearchKind kind;
  final Uuid uuid;
  final Uuid? caveUuid;
  final MarkedText title;
  final String context;

  /// The part of the description or document text that matched.
  final MarkedText? snippet;

  /// The best matching page of a document that has pages.
  final int? page;

  /// How many pages of the document match.
  final int pageCount;

  SearchHit withText(SearchHit text) => SearchHit(
    kind: kind,
    uuid: uuid,
    caveUuid: caveUuid,
    title: title,
    context: context,
    snippet: text.snippet,
    page: text.page,
    pageCount: text.pageCount,
  );
}

/// The results for one kind.
class SearchGroup {
  const SearchGroup({
    required this.kind,
    required this.hits,
    required this.truncated,
  });

  final SearchKind kind;
  final List<SearchHit> hits;

  /// Whether there were more results than [hits] holds.
  final bool truncated;
}
