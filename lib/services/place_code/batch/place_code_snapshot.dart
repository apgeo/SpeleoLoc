import 'dart:collection';

import 'package:drift/drift.dart' show Value;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/place_code/cave_local_index_writer.dart';
import 'package:speleoloc/services/place_code/place_code_reads.dart';

/// The rows place-code generation reads, loaded once for a batch and kept
/// current as the batch assigns codes.
///
/// Reading these per place made a batch over N places read N times the whole
/// place table. Answers equal what the database would return at the same
/// point of the batch, provided every code the batch writes is recorded with
/// [recordPlaceCodes] in the order it is decided.
///
/// A cave index a strategy allocates is held here instead of written, so the
/// batch can persist it in order with its place writes; see
/// [takeCaveLocalIndexWrites].
class PlaceCodeSnapshot implements PlaceCodeReads, CaveLocalIndexWriter {
  final Map<Uuid, Cave> _caves;
  final Map<Uuid, String?> _areaIdentifiers;
  final Map<Uuid, Set<Uuid>> _cavesByArea = {};
  final Map<Uuid, _PlaceCodes> _places = {};
  final Map<Uuid, Set<Uuid>> _placesByCave = {};

  /// Sorted, so the places under a PCI prefix are one contiguous run.
  final SplayTreeMap<String, Set<Uuid>> _placesByPci = SplayTreeMap();
  final Map<String, Set<Uuid>> _placesByQcri = {};
  final List<(Uuid, String)> _pendingCaveIndices = [];

  PlaceCodeSnapshot._(this._caves, this._areaIdentifiers);

  factory PlaceCodeSnapshot.of({
    required List<Cave> caves,
    required List<SurfaceArea> areas,
    required List<CavePlace> places,
  }) {
    final snapshot = PlaceCodeSnapshot._(
      {for (final c in caves) c.uuid: c},
      {for (final a in areas) a.uuid: a.generalAreaIdentifier},
    );
    for (final c in caves) {
      final area = c.surfaceAreaUuid;
      if (area != null)
        snapshot._cavesByArea.putIfAbsent(area, () => {}).add(c.uuid);
    }
    for (final p in places) {
      snapshot._places[p.uuid] = _PlaceCodes(p.caveUuid);
      snapshot._placesByCave.putIfAbsent(p.caveUuid, () => {}).add(p.uuid);
      snapshot.recordPlaceCodes(
        p.uuid,
        pci: p.placeCodeIdentifier,
        qcri: p.qrCodeResourceIdentifier,
      );
    }
    return snapshot;
  }

  static Future<PlaceCodeSnapshot> load(AppDatabase db) async =>
      PlaceCodeSnapshot.of(
        caves: await db.select(db.caves).get(),
        areas: await db.select(db.surfaceAreas).get(),
        places: await db.select(db.cavePlaces).get(),
      );

  String? caveTitle(Uuid caveUuid) => _caves[caveUuid]?.title;

  /// Sets the codes of [placeUuid]; a null argument leaves that code as it
  /// is.
  void recordPlaceCodes(Uuid placeUuid, {String? pci, String? qcri}) {
    final place = _places[placeUuid];
    if (place == null) return;
    if (pci != null) {
      _unindex(_placesByPci, place.pci, placeUuid);
      place.pci = pci;
      _placesByPci.putIfAbsent(pci, () => {}).add(placeUuid);
    }
    if (qcri != null) {
      _unindex(_placesByQcri, place.qcri, placeUuid);
      place.qcri = qcri;
      _placesByQcri.putIfAbsent(qcri, () => {}).add(placeUuid);
    }
  }

  static void _unindex(Map<String, Set<Uuid>> index, String? key, Uuid id) {
    if (key == null) return;
    final owners = index[key];
    if (owners == null) return;
    owners.remove(id);
    if (owners.isEmpty) index.remove(key);
  }

  /// Whether a place other than [except] holds [qcri].
  bool qcriTaken(String qcri, {required Uuid except}) =>
      _placesByQcri[qcri]?.any((id) => id != except) ?? false;

  /// The cave indices allocated since the last call, in allocation order.
  List<(Uuid, String)> takeCaveLocalIndexWrites() {
    final taken = List.of(_pendingCaveIndices);
    _pendingCaveIndices.clear();
    return taken;
  }

  @override
  Future<void> setCaveLocalIndex(Uuid caveUuid, String caveLocalIndex) async {
    final cave = _caves[caveUuid];
    if (cave != null) {
      _caves[caveUuid] = cave.copyWith(caveLocalIndex: Value(caveLocalIndex));
    }
    _pendingCaveIndices.add((caveUuid, caveLocalIndex));
  }

  @override
  Future<Cave?> cave(Uuid caveUuid) async => _caves[caveUuid];

  @override
  Future<List<Cave>> allCaves() async => _caves.values.toList();

  @override
  Future<Map<Uuid, String?>> areaIdentifiers() async => _areaIdentifiers;

  @override
  Future<String?> areaIdentifier(Uuid surfaceAreaUuid) async =>
      _areaIdentifiers[surfaceAreaUuid];

  @override
  Future<List<String>> pcisInCave(
    Uuid caveUuid, {
    required Uuid except,
  }) async => _pcisOf(_placesByCave[caveUuid], except);

  @override
  Future<List<String>> pcisInArea(
    Uuid surfaceAreaUuid, {
    required Uuid except,
  }) async => [
    for (final cave in _cavesByArea[surfaceAreaUuid] ?? const <Uuid>{})
      ..._pcisOf(_placesByCave[cave], except),
  ];

  List<String> _pcisOf(Set<Uuid>? placeUuids, Uuid except) => [
    for (final id in placeUuids ?? const <Uuid>{})
      if (id != except && _places[id]!.pci != null) _places[id]!.pci!,
  ];

  @override
  Future<List<String>> pcisStartingWith(
    String prefix, {
    required Uuid except,
  }) async {
    final found = <String>[];
    String? key = _placesByPci.containsKey(prefix)
        ? prefix
        : _placesByPci.firstKeyAfter(prefix);
    while (key != null && key.startsWith(prefix)) {
      if (key.isNotEmpty) {
        for (final id in _placesByPci[key]!) {
          if (id != except) found.add(key);
        }
      }
      key = _placesByPci.firstKeyAfter(key);
    }
    return found;
  }

  @override
  Future<bool> pciTaken(
    String pci, {
    required Uuid except,
    Uuid? caveUuid,
  }) async {
    final owners = _placesByPci[pci];
    if (owners == null) return false;
    return owners.any(
      (id) =>
          id != except && (caveUuid == null || _places[id]!.cave == caveUuid),
    );
  }
}

class _PlaceCodes {
  final Uuid cave;
  String? pci;
  String? qcri;
  _PlaceCodes(this.cave);
}
