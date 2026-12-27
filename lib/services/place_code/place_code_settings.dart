import 'dart:convert';

import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/qcri_hasher.dart';
import 'package:speleoloc/services/place_code/strategies/global_hierarchical_strategy.dart';

/// The dataset-wide settings that decide which place code and QR payload a
/// place is given, read the way the code generator reads them.
///
/// They are the configuration rows named in [ConfigKey.synced], keyed by
/// their title. A value may be the row's stored text or, for the rows stored
/// as JSON, the decoded object: a copy held elsewhere — a club server keeps
/// whatever document it was sent, verbatim — can carry either.
class PlaceCodeSettings {
  const PlaceCodeSettings({
    this.strategyId = GlobalHierarchicalStrategy.strategyId,
    this.strategyConfigs = const <String, Object?>{},
    this.qcriHashes = false,
    this.qcriLength = defaultQcriLength,
    this.entranceHash = false,
    this.salt = '',
  });

  static const int defaultQcriLength = 8;

  /// Reads [rows], keyed by configuration title. A title that is absent, or a
  /// value that cannot be read, stands for what the generator uses when the
  /// row is missing.
  factory PlaceCodeSettings.fromTitled(Map<String, Object?> rows) {
    final strategy = rows[ConfigKey.placeCodeStrategy];
    final hashConfig = _object(rows[ConfigKey.qcriHashConfig]);
    final length = hashConfig['length'];
    final salt = hashConfig['salt'];
    final entranceHash = hashConfig['entrance_hash'];
    return PlaceCodeSettings(
      strategyId: strategy is String && strategy.trim().isNotEmpty
          ? strategy.trim()
          : GlobalHierarchicalStrategy.strategyId,
      strategyConfigs: _object(rows[ConfigKey.placeCodeStrategyConfig]),
      qcriHashes:
          (rows[ConfigKey.qcriMode] is String) &&
          (rows[ConfigKey.qcriMode]! as String).toLowerCase() == 'hash',
      qcriLength:
          length is num &&
              length >= QcriHasher.minLength &&
              length <= QcriHasher.maxLength
          ? length.toInt()
          : defaultQcriLength,
      entranceHash: entranceHash is bool && entranceHash,
      salt: salt is String ? salt.trim() : '',
    );
  }

  /// Whether [rows] holds any of these settings at all. A document that holds
  /// none says nothing about them, which is not the same as holding the
  /// defaults.
  static bool presentIn(Map<String, Object?> rows) =>
      ConfigKey.synced.any(rows.containsKey);

  final String strategyId;

  /// Each strategy's own rules, keyed by strategy id.
  final Map<String, Object?> strategyConfigs;

  /// True for hashed QR payloads, false for the place code itself.
  final bool qcriHashes;
  final int qcriLength;

  /// Hashed QR payloads for entrances while the others mirror the code.
  final bool entranceHash;
  final String salt;

  /// Whether any QR payload is hashed, which is when the length and the salt
  /// change what is printed.
  bool get hashesAny => qcriHashes || entranceHash;

  /// The rules stored for [strategyId], without defaults filled in.
  Map<String, Object?> get activeStrategyConfig =>
      _object(strategyConfigs[strategyId]);

  static Map<String, Object?> _object(Object? value) {
    var decoded = value;
    if (value is String && value.isNotEmpty) {
      try {
        decoded = jsonDecode(value);
      } on FormatException {
        return const <String, Object?>{};
      }
    }
    return decoded is Map
        ? Map<String, Object?>.from(decoded)
        : const <String, Object?>{};
  }
}
