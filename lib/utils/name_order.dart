import 'name_match_key.dart';

/// Orders two user-visible names (places, caves, areas, maps) the way a
/// Romanian reader expects to find them in a list: case-insensitive, with
/// the Romanian letters in alphabet position (a ă â b … i î … s ș … t ț …)
/// instead of after `z` as their code points would put them. The cedilla
/// forms ş and ţ sort as ș and ț, and every other accented letter sorts as
/// its base letter. Digits and punctuation keep their code-point order
/// before the letters; no natural number ordering ("10" sorts before "2"),
/// as the plain comparison this replaces did.
///
/// Names that differ only in an accent compare by the accent's code point
/// so the order is deterministic; names that differ only in case, or only
/// in cedilla versus comma-below, compare equal.
int compareNames(String a, String b) {
  final ka = nameMatchKey(a);
  final kb = nameMatchKey(b);
  final ra = _ranks(ka);
  final rb = _ranks(kb);
  final shared = ra.length < rb.length ? ra.length : rb.length;
  for (var i = 0; i < shared; i++) {
    if (ra[i] != rb[i]) return ra[i].compareTo(rb[i]);
  }
  if (ra.length != rb.length) return ra.length.compareTo(rb.length);
  return ka.compareTo(kb);
}

/// The header a name is listed under when a list is grouped by its first
/// letter: upper case, ş and ţ as ș and ț, and every other accented letter
/// as its base letter, so a header holds exactly the names [compareNames]
/// places side by side. The Romanian ă â î ș ț keep their own headers. An
/// empty name has the empty key.
String nameGroupKey(String name) {
  final key = nameMatchKey(name.trim());
  if (key.isEmpty) return '';
  final first = key.runes.first;
  if (first == 0xDF) return 'S';
  final base = _folded[first] ?? first;
  return String.fromCharCode(base).toUpperCase();
}

const int _letterBase = 1000;
const int _letterStep = 10;
const int _otherBase = 100000;

// Romanian letters that have their own place right after a base letter.
const Map<int, int> _romanianRank = {
  0x103: _letterBase + 0 * _letterStep + 1, // ă after a
  0xE2: _letterBase + 0 * _letterStep + 2, // â after ă
  0xEE: _letterBase + 8 * _letterStep + 1, // î after i
  0x219: _letterBase + 18 * _letterStep + 1, // ș after s
  0x21B: _letterBase + 19 * _letterStep + 1, // ț after t
};

// Accented letters read as their base letter. The Romanian ă â î ș ț are
// deliberately absent; they are ranked above.
const Map<String, String> _foldGroups = {
  'a': 'àáãäåāą',
  'c': 'çćčĉċ',
  'd': 'ďđ',
  'e': 'èéêëēėęě',
  'g': 'ğ',
  'i': 'ìíïīįı',
  'l': 'łĺľ',
  'n': 'ñńň',
  'o': 'òóôõöøōő',
  'r': 'ŕř',
  's': 'śšŝ',
  't': 'ť',
  'u': 'ùúûüūůű',
  'y': 'ýÿ',
  'z': 'źżž',
};

final Map<int, int> _folded = {
  for (final entry in _foldGroups.entries)
    for (final rune in entry.value.runes) rune: entry.key.codeUnitAt(0),
};

List<int> _ranks(String key) {
  final out = <int>[];
  for (final rune in key.runes) {
    final special = _romanianRank[rune];
    if (special != null) {
      out.add(special);
      continue;
    }
    if (rune == 0xDF) {
      // ß reads as "ss".
      out
        ..add(_letterRank(0x73))
        ..add(_letterRank(0x73));
      continue;
    }
    final base = _folded[rune] ?? rune;
    if (base >= 0x61 && base <= 0x7A) {
      out.add(_letterRank(base));
    } else if (base < 0x80) {
      out.add(base);
    } else {
      out.add(_otherBase + base);
    }
  }
  return out;
}

int _letterRank(int lowerAscii) =>
    _letterBase + (lowerAscii - 0x61) * _letterStep;
