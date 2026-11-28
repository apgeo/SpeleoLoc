/// [text], such as a cave or trip title, made fit to stand in a generated
/// file name; [fallback] when nothing usable is left.
///
/// Accented letters are written as their plain ASCII letter ("Peștera
/// Mică" gives "Pestera_Mica"): a name that keeps them can still turn into
/// question marks or mangled letters on the way through a share sheet, a
/// mail attachment or an older unzip tool, and a name with each of them cut
/// out is unreadable. Other letters are kept. Only what a file system
/// refuses or a shell splits on is replaced, by "_": path separators, the
/// characters Windows reserves, control characters and white space.
/// Trailing dots go, as Windows drops them.
String fileNameText(String text, {String fallback = 'file'}) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    final folded = _ascii[rune];
    if (folded != null) {
      out.write(folded);
    } else if (rune < 0x20 || rune == 0x7F || _reserved.contains(rune)) {
      out.write('_');
    } else {
      final char = String.fromCharCode(rune);
      out.write(char.trim().isEmpty ? '_' : char);
    }
  }
  final name = out.toString().replaceFirst(RegExp(r'\.+$'), '');
  return name.replaceAll('_', '').isEmpty ? fallback : name;
}

final Set<int> _reserved = r'/\<>:"|?*'.runes.toSet();

// Lower-case letters by the ASCII letter they read as; upper-case ones are
// derived from them. Both Romanian s and t forms are here: the comma-below
// ș ț and the cedilla ş ţ older keyboards still type.
const Map<String, String> _foldGroups = {
  'a': 'ăâàáãäåāą',
  'c': 'çćčĉċ',
  'd': 'ďđ',
  'e': 'èéêëēėęě',
  'g': 'ğ',
  'i': 'îìíïīįı',
  'l': 'łĺľ',
  'n': 'ñńň',
  'o': 'òóôõöøōő',
  'r': 'ŕř',
  's': 'șşśšŝ',
  't': 'țţť',
  'u': 'ùúûüūůű',
  'y': 'ýÿ',
  'z': 'źżž',
};

final Map<int, String> _ascii = {
  for (final entry in _foldGroups.entries)
    for (final char in entry.value.split('')) ...{
      char.runes.single: entry.key,
      // Only where upper-casing gives a single letter of its own: "ı"
      // upper-cases to plain "I", which must stay as it is.
      if (char.toUpperCase().runes.length == 1 &&
          char.toUpperCase().runes.single > 0x7F)
        char.toUpperCase().runes.single: entry.key.toUpperCase(),
    },
  0xDF: 'ss', // ß
  0xE6: 'ae', // æ
  0xC6: 'AE', // Æ
  0x153: 'oe', // œ
  0x152: 'OE', // Œ
};

/// [time] as generated export names carry it, `2026-11-28_09-05-07`: sorts
/// in time order and holds no character a file system refuses.
String fileNameTimestamp(DateTime time) {
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${time.year}-${pad(time.month)}-${pad(time.day)}'
      '_${pad(time.hour)}-${pad(time.minute)}-${pad(time.second)}';
}
