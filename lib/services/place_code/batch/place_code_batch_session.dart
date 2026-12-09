import 'package:speleoloc/services/place_code/batch/place_code_snapshot.dart';
import 'package:speleoloc/services/place_code/cave_local_index_writer.dart';
import 'package:speleoloc/services/place_code/place_code_strategy.dart';
import 'package:speleoloc/services/place_code/qcri_hasher.dart';
import 'package:speleoloc/services/place_code/qcri_rules.dart';
import 'package:speleoloc/utils/uuid.dart';

/// Code generation for one batch: the strategy and QCRI rules resolved once,
/// working against a [PlaceCodeSnapshot] instead of the database.
///
/// Generates nothing on its own; the batch runner tells it which codes it
/// writes ([recordWrite]) and persists the cave indices it allocates
/// ([takeCaveIndexWrites]), both in the order they are decided.
class PlaceCodeBatchSession {
  final PlaceCodeStrategy _strategy;
  final QcriRules _qcriRules;
  final QcriHasher _hasher;
  final PlaceCodeSnapshot _snapshot;
  final CaveLocalIndexWriter _caveIndexWriter;

  /// [strategy] must have been built with [snapshot] as its cave index
  /// writer, so the indices it allocates land in the snapshot.
  PlaceCodeBatchSession({
    required PlaceCodeStrategy strategy,
    required QcriRules qcriRules,
    required QcriHasher hasher,
    required PlaceCodeSnapshot snapshot,
    required CaveLocalIndexWriter caveIndexWriter,
  }) : _strategy = strategy,
       _qcriRules = qcriRules,
       _hasher = hasher,
       _snapshot = snapshot,
       _caveIndexWriter = caveIndexWriter;

  Future<PlaceCodeGenerationResult> generatePci({
    required Uuid caveUuid,
    required Uuid cavePlaceUuid,
    required bool isMainEntrance,
  }) => _strategy.generateFrom(
    _snapshot,
    caveUuid: caveUuid,
    cavePlaceUuid: cavePlaceUuid,
    isMainEntrance: isMainEntrance,
  );

  /// The QCRI that `PlaceCodeService.computeQcri` gives [pci], against the
  /// snapshot.
  String computeQcri(
    String pci, {
    required Uuid cavePlaceUuid,
    required bool isEntrance,
  }) {
    if (!_qcriRules.hashes(isEntrance: isEntrance)) return pci;
    for (final candidate in _qcriRules.hashCandidates(pci, _hasher)) {
      if (!_snapshot.qcriTaken(candidate, except: cavePlaceUuid)) {
        return candidate;
      }
    }
    return _qcriRules.longestHash(pci, _hasher);
  }

  /// Records codes the batch is writing to [placeUuid], so the places after
  /// it are allocated around them. A null argument is a code left as it is.
  void recordWrite(Uuid placeUuid, {String? pci, String? qcri}) =>
      _snapshot.recordPlaceCodes(placeUuid, pci: pci, qcri: qcri);

  /// Writes persisting the cave indices allocated since the last call.
  List<Future<void> Function()> takeCaveIndexWrites() => [
    for (final (cave, index) in _snapshot.takeCaveLocalIndexWrites())
      () => _caveIndexWriter.setCaveLocalIndex(cave, index),
  ];

  String? caveTitle(Uuid caveUuid) => _snapshot.caveTitle(caveUuid);
}
