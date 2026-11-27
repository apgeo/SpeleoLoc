import 'dart:convert';

import 'package:speleoloc/services/place_code/qcri_hasher.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// QCRI generation mode.
enum QcriMode {
  /// `QCRI = PCI` on every write. Default in fresh datasets.
  mirror,

  /// `QCRI = base36(sha256(salt || pci))[:length]`. See [QcriHasher].
  hash,
}

/// How QCRIs are derived from PCIs, as stored under `qcri_mode` and
/// `qcri_hash_config`.
class QcriRules {
  static const int defaultLength = 8;

  final QcriMode mode;

  /// Hash length tried first; longer ones follow when it collides.
  final int length;

  /// In [QcriMode.mirror], entrances still get a hashed QCRI.
  final bool hashEntrancesInMirrorMode;

  /// User salt, trimmed; empty when none is set.
  final String salt;

  const QcriRules({
    required this.mode,
    this.length = defaultLength,
    this.hashEntrancesInMirrorMode = false,
    this.salt = '',
  });

  static final _log = AppLogger.of('QcriRules');

  static QcriMode parseMode(String? raw) =>
      raw?.toLowerCase() == 'hash' ? QcriMode.hash : QcriMode.mirror;

  /// Anything missing, out of range or unreadable takes its default, so a
  /// damaged setting degrades to the shipped behaviour instead of failing
  /// every code write.
  factory QcriRules.parse({String? mode, String? hashConfig}) {
    var length = defaultLength;
    var entranceHash = false;
    var salt = '';
    if (hashConfig != null && hashConfig.isNotEmpty) {
      try {
        final decoded = jsonDecode(hashConfig);
        if (decoded is Map) {
          final n = decoded['length'];
          if (n is num &&
              n.toInt() >= QcriHasher.minLength &&
              n.toInt() <= QcriHasher.maxLength) {
            length = n.toInt();
          }
          if (decoded['entrance_hash'] is bool) {
            entranceHash = decoded['entrance_hash'] as bool;
          }
          if (decoded['salt'] is String) {
            salt = (decoded['salt'] as String).trim();
          }
        }
      } catch (e, st) {
        _log.warning('QCRI hash config unreadable; using defaults', e, st);
      }
    }
    return QcriRules(
      mode: parseMode(mode),
      length: length,
      hashEntrancesInMirrorMode: entranceHash,
      salt: salt,
    );
  }

  /// Whether a place's QCRI is a hash of its PCI rather than the PCI itself.
  bool hashes({required bool isEntrance}) =>
      mode == QcriMode.hash || (hashEntrancesInMirrorMode && isEntrance);

  /// Hashes in the order they are tried: the configured length first, then
  /// one character longer each time another place already holds it.
  Iterable<String> hashCandidates(String pci, QcriHasher hasher) sync* {
    for (var l = length; l <= QcriHasher.maxLength; l++) {
      yield _hash(pci, l, hasher);
    }
  }

  /// What is used when every candidate is taken. It may collide; the caller
  /// sees the duplicate and decides.
  String longestHash(String pci, QcriHasher hasher) =>
      _hash(pci, QcriHasher.maxLength, hasher);

  String _hash(String pci, int length, QcriHasher hasher) =>
      hasher.hash(pci, length: length, userSalt: salt.isEmpty ? null : salt);
}
