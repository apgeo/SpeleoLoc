/// Makes text that came from outside the app safe to show back to the user.
///
/// A scanned label or a link fired by another app can be arbitrarily long and
/// can carry control characters or bidirectional overrides that reorder the
/// surrounding message. Echoing it as-is lets a stranger's QR code fill the
/// screen or make a warning read as something else.
class UntrustedText {
  const UntrustedText._();

  /// Long enough for any place code or QR payload the app prints, short enough
  /// that a snackbar or dialog line stays readable.
  static const int defaultMaxRunes = 64;

  static const String _ellipsis = '…';
  static const String _replacement = '\uFFFD';

  /// Returns [input] with control and bidi-formatting characters replaced by
  /// U+FFFD and, when longer than [maxRunes] code points, cut and ended with
  /// an ellipsis. Counting runes keeps a cut from splitting a surrogate pair.
  static String forDisplay(String input, {int maxRunes = defaultMaxRunes}) {
    final buf = StringBuffer();
    var count = 0;
    for (final rune in input.runes) {
      if (count == maxRunes) {
        buf.write(_ellipsis);
        break;
      }
      buf.write(isUnsafeRune(rune) ? _replacement : String.fromCharCode(rune));
      count++;
    }
    return buf.toString();
  }

  /// C0 and C1 controls, DEL, and the Unicode bidi embedding, override and
  /// isolate characters, plus the line and paragraph separators.
  static bool isUnsafeRune(int rune) =>
      isControlRune(rune) ||
      (rune >= 0x202A && rune <= 0x202E) ||
      (rune >= 0x2066 && rune <= 0x2069) ||
      rune == 0x200E ||
      rune == 0x200F ||
      rune == 0x061C ||
      rune == 0x2028 ||
      rune == 0x2029;

  /// Unicode general category Cc: C0, DEL and C1.
  static bool isControlRune(int rune) =>
      rune < 0x20 || (rune >= 0x7F && rune <= 0x9F);
}
