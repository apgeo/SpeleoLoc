import 'package:speleoloc/services/place_code/place_code_settings.dart';

/// Which of the place-code settings a difference is about.
enum PlaceCodeSettingKind {
  strategy,

  /// One of the active strategy's rules, named by [PlaceCodeSettingDifference.ruleKey].
  strategyRule,
  qcriMode,
  entranceHash,
  qcriLength,
  salt,
}

/// One setting on which two copies of the place-code settings disagree.
class PlaceCodeSettingDifference {
  const PlaceCodeSettingDifference(
    this.kind, {
    required this.theirs,
    required this.own,
    this.ruleKey,
  });

  final PlaceCodeSettingKind kind;

  /// The strategy rule's config key, for [PlaceCodeSettingKind.strategyRule].
  final String? ruleKey;

  /// The value in the copy compared against, and in this device's own.
  final Object? theirs;
  final Object? own;

  @override
  bool operator ==(Object other) =>
      other is PlaceCodeSettingDifference &&
      other.kind == kind &&
      other.ruleKey == ruleKey &&
      other.theirs == theirs &&
      other.own == own;

  @override
  int get hashCode => Object.hash(kind, ruleKey, theirs, own);

  @override
  String toString() =>
      'PlaceCodeSettingDifference($kind${ruleKey == null ? '' : ' $ruleKey'}: '
      '$theirs vs $own)';
}

/// The settings on which [theirs] would give a place a different code or QR
/// payload than [own]: the strategy or its rules first, then the QR payload.
///
/// Only what changes a result counts. The rules of two different strategies
/// are not compared, since neither applies to the other; the hash length and
/// salt count only where both copies hash something; the entrance switch only
/// where both mirror. [strategyDefaults] are the rules the shared strategy
/// applies to a key neither copy stores, so a stored default and a missing
/// key are the same.
List<PlaceCodeSettingDifference> comparePlaceCodeSettings(
  PlaceCodeSettings theirs,
  PlaceCodeSettings own, {
  required Map<String, Object?> strategyDefaults,
}) {
  final differences = <PlaceCodeSettingDifference>[];
  if (theirs.strategyId != own.strategyId) {
    differences.add(
      PlaceCodeSettingDifference(
        PlaceCodeSettingKind.strategy,
        theirs: theirs.strategyId,
        own: own.strategyId,
      ),
    );
  } else {
    final theirRules = theirs.activeStrategyConfig;
    final ownRules = own.activeStrategyConfig;
    final keys = <String>{
      ...strategyDefaults.keys,
      ...(<String>{...theirRules.keys, ...ownRules.keys}.toList()..sort()),
    };
    for (final key in keys) {
      final a = theirRules[key] ?? strategyDefaults[key];
      final b = ownRules[key] ?? strategyDefaults[key];
      if (a != b) {
        differences.add(
          PlaceCodeSettingDifference(
            PlaceCodeSettingKind.strategyRule,
            ruleKey: key,
            theirs: a,
            own: b,
          ),
        );
      }
    }
  }

  if (theirs.qcriHashes != own.qcriHashes) {
    differences.add(
      PlaceCodeSettingDifference(
        PlaceCodeSettingKind.qcriMode,
        theirs: theirs.qcriHashes,
        own: own.qcriHashes,
      ),
    );
  } else if (!own.qcriHashes && theirs.entranceHash != own.entranceHash) {
    differences.add(
      PlaceCodeSettingDifference(
        PlaceCodeSettingKind.entranceHash,
        theirs: theirs.entranceHash,
        own: own.entranceHash,
      ),
    );
  }

  if (theirs.hashesAny && own.hashesAny) {
    if (theirs.qcriLength != own.qcriLength) {
      differences.add(
        PlaceCodeSettingDifference(
          PlaceCodeSettingKind.qcriLength,
          theirs: theirs.qcriLength,
          own: own.qcriLength,
        ),
      );
    }
    if (theirs.salt != own.salt) {
      differences.add(
        PlaceCodeSettingDifference(
          PlaceCodeSettingKind.salt,
          theirs: theirs.salt,
          own: own.salt,
        ),
      );
    }
  }
  return differences;
}
