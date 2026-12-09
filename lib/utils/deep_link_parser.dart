import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/untrusted_text.dart';

/// Why an incoming link was not turned into a code to look up.
enum DeepLinkRejection {
  /// The platform handed over something other than a string.
  notText,

  /// Nothing is left once surrounding spaces and the prefix are removed.
  empty,

  /// Longer than [DeepLinkParser.maxLength]; no code the app prints is.
  tooLong,

  /// Holds a control character, which no printable code can contain.
  controlCharacter,
}

/// Outcome of [DeepLinkParser.parse]: either [code] or [rejection] is set.
class DeepLinkParseResult {
  final String? code;
  final DeepLinkRejection? rejection;

  const DeepLinkParseResult.accepted(String this.code) : rejection = null;
  const DeepLinkParseResult.rejected(DeepLinkRejection this.rejection)
    : code = null;

  bool get isAccepted => code != null;
}

/// Turns what another app or the OS handed over as a deep link into the code
/// to look up.
///
/// Any app on the device and any printed QR code can fire this, so nothing
/// about the input is assumed: the type is checked, and oversized input or
/// control characters are refused before anything else looks at it.
///
/// Everything after the prefix is kept exactly as written apart from the
/// surrounding spaces — no percent-decoding and no path or query splitting —
/// because labels are printed with the code verbatim and a code typed by a
/// caver may itself contain `%`, `?` or `#`.
class DeepLinkParser {
  const DeepLinkParser._();

  /// Generous against any place code or QR payload the app composes, and far
  /// below what would make a lookup or a warning line costly.
  static const int maxLength = 512;

  static DeepLinkParseResult parse(Object? raw) {
    if (raw is! String) {
      return const DeepLinkParseResult.rejected(DeepLinkRejection.notText);
    }
    final trimmed = raw.trim();
    if (trimmed.length > maxLength) {
      return const DeepLinkParseResult.rejected(DeepLinkRejection.tooLong);
    }
    if (trimmed.runes.any(UntrustedText.isControlRune)) {
      return const DeepLinkParseResult.rejected(
        DeepLinkRejection.controlCharacter,
      );
    }
    final code = _stripPrefix(trimmed).trim();
    if (code.isEmpty) {
      return const DeepLinkParseResult.rejected(DeepLinkRejection.empty);
    }
    return DeepLinkParseResult.accepted(code);
  }

  // A URI scheme is case-insensitive (RFC 3986 §3.1), and a QR code written
  // in its densest mode carries upper-case letters only.
  static String _stripPrefix(String s) {
    if (s.length >= deepLinkPrefix.length &&
        s.substring(0, deepLinkPrefix.length).toLowerCase() == deepLinkPrefix) {
      return s.substring(deepLinkPrefix.length);
    }
    return s;
  }
}
