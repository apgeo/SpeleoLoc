import 'dart:convert';

/// One whole number per FTP profile, kept on this device: the time of the
/// last upload to each profile, how many wrongly dated changes went up with
/// it, or the newest synced-setting stamp it carried.
///
/// Stored as a JSON object `{ profileUuid: number }`. Values written by
/// older builds, one `profileUuid=number` per line, are still read, and
/// replaced by JSON on the next write. An older build reading the JSON
/// finds no entry, which costs it one upload.
abstract final class FtpProfileNumbers {
  static Map<String, int> decode(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return <String, int>{};
    if (text.startsWith('{')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is! Map) return <String, int>{};
        return {
          for (final e in decoded.entries)
            if (e.key is String && e.value is int)
              e.key as String: e.value as int,
        };
      } on FormatException {
        return <String, int>{};
      }
    }
    final out = <String, int>{};
    for (final line in text.split('\n')) {
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final n = int.tryParse(line.substring(eq + 1).trim());
      if (n != null) out[line.substring(0, eq)] = n;
    }
    return out;
  }

  static String encode(Map<String, int> numbers) => jsonEncode(numbers);
}
