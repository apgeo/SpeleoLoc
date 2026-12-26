import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/search/pdf_text_reader.dart';
import 'package:speleoloc/services/search/search_models.dart';
import 'package:speleoloc/services/search/search_query.dart';

void main() {
  test('nothing to look for gives no query', () {
    for (final text in ['', '   ', '-', '" * ( )']) {
      expect(SearchQuery.parse(text), isNull, reason: text);
    }
  });

  test('every word is wanted, as the beginning of a word', () {
    expect(SearchQuery.parse('big hall')!.pages, '"big"* AND "hall"*');
  });

  test('a longer word loses its final vowel', () {
    expect(SearchQuery.parse('galerie')!.pages, '"galeri"*');
    expect(SearchQuery.parse('peșteră')!.pages, '"peșter"*');
    expect(SearchQuery.parse('sala')!.pages, '"sala"*');
    expect(SearchQuery.parse('K-1204')!.pages, '"K-1204"*');
  });

  test('query syntax in the text stays text', () {
    expect(SearchQuery.parse('a"b OR')!.pages, '"a""b"* AND "OR"*');
  });

  test('marked text is cut into its pieces', () {
    final marked = MarkedText.parse(
      'the ${MarkedText.start}sump${MarkedText.end} below',
    );
    expect(marked.plain, 'the sump below');
    expect(marked.pieces.map((p) => p.match), [false, true, false]);
    expect(MarkedText.parse('plain').hasMatch, isFalse);
  });

  test('words broken over a line end are joined, compounds are not', () {
    expect(joinBrokenWords('gale-\r\nria activă'), 'galeria activă');
    expect(joinBrokenWords('gale\u0002\r\nria'), 'galeria');
    expect(
      joinBrokenWords('nord-vest\nAlpha-\nBeta'),
      'nord-vest\nAlpha-\nBeta',
    );
  });
}
