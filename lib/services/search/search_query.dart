/// What the caver typed, as full-text expressions for the search index.
///
/// Every word must be found, as the beginning of a word in the text. The
/// index itself ignores letter case and diacritics.
class SearchQuery {
  SearchQuery._(this.records, this.pages);

  /// Null when [text] holds nothing to look for.
  static SearchQuery? parse(String text) {
    final words = [
      for (final word in text.trim().split(RegExp(r'\s+')))
        if (_letterOrDigit.hasMatch(word)) _expression(word),
    ];
    if (words.isEmpty) return null;
    final all = words.join(' AND ');
    return SearchQuery._(
      // The names a record belongs to only narrow a search: a cave's name
      // alone must not list every place in it.
      '($all) AND {title codes body} : (${words.join(' OR ')})',
      all,
    );
  }

  /// The expression for records.
  final String records;

  /// The expression for the pages of documents.
  final String pages;

  static final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);
  static final _finalVowel = RegExp(
    r'^[\p{L}\p{M}]{4,}[aeiouăâî]$',
    unicode: true,
    caseSensitive: false,
  );

  /// Quoted, so nothing typed is read as query syntax. A longer word loses
  /// its final vowel, which is where most Romanian endings differ: galerie,
  /// galeria and galerii are then one search.
  static String _expression(String word) {
    final stem = _finalVowel.hasMatch(word)
        ? word.substring(0, word.length - 1)
        : word;
    return '"${stem.replaceAll('"', '""')}"*';
  }
}
