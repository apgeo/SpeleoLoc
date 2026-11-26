import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/place_code/cave_local_index_writer.dart';
import 'package:speleoloc/services/place_code/place_code_strategy.dart';
import 'package:speleoloc/utils/qr_label_payload.dart';
import 'package:speleoloc/utils/uuid.dart';

/// Strategy 1 — Global hierarchical PCI (the default).
///
/// PCI shape (segments concatenated, separator optional):
///
///   <country><sep><organization><sep><general_area_identifier>
///     <sep><cave_local_index><sep><cave_place_local_index>
///
/// Segment widths and the country / organization codes come from
/// [defaultConfig] / the saved strategy config. The area segment width
/// is taken from [kAreaIdentifierWidth] when a fallback is needed
/// (cave missing surface area or surface area missing identifier).
///
/// Allocation rules (see docs/features/place-code-identifiers.md §4.2):
///
/// * `cave_local_index` is the smallest unused
///   `cave_local_index_width`-digit string within
///   `<country><org><area>`. Persisted to `caves.cave_local_index` as a
///   side effect of [generate].
/// * `cave_place_local_index` is the smallest unused
///   `cave_place_local_index_width`-digit string within
///   `<country><org><area><cave_local_index>`. Not persisted as a
///   separate column — only as part of the PCI.
/// * If `is_main_entrance` is true and the reserved
///   `main_entrance_suffix` is free, it is used for the place suffix.
/// * If `country_code` or `organization_code` is empty, the entire
///   batch aborts with [PlaceCodeAbortReason.missingDatasetConfig].
/// * If a cave has no surface area, the area segment is filled with
///   zeros (0) of [kAreaIdentifierWidth] length; the result is returned
///   as [PlaceCodeGenerationFallback] with [FallbackReason.noSurfaceArea].
/// * If the surface area has no `general_area_identifier`, the area
///   segment is filled with nines (9) of [kAreaIdentifierWidth] length;
///   the result is [PlaceCodeGenerationFallback] with
///   [FallbackReason.noIdentifier].
class GlobalHierarchicalStrategy extends PlaceCodeStrategy {
  static const String strategyId = 'global_hierarchical';

  // Config keys (mirror docs §4.2).
  static const String kCountryCode = 'country_code';
  static const String kCountryCodeWidth = 'country_code_width';
  static const String kOrganizationCode = 'organization_code';
  static const String kOrganizationCodeWidth = 'organization_code_width';
  static const String kAreaIdentifierWidth = 'area_identifier_width';
  static const String kCaveLocalIndexWidth = 'cave_local_index_width';
  static const String kCavePlaceLocalIndexWidth =
      'cave_place_local_index_width';
  static const String kAllowNonDigit = 'allow_non_digit';
  static const String kMainEntranceSuffix = 'main_entrance_suffix';
  static const String kSegmentSeparator = 'segment_separator';

  /// Where the settings page of builds before this key was aligned stored the
  /// area width. Phones in the field and archives they exported still carry
  /// it, and older builds keep writing it, so it is read whenever
  /// [kAreaIdentifierWidth] is absent rather than migrated once.
  static const String kLegacyAreaIdentifierWidth =
      'general_area_identifier_width';

  /// What each key falls back to when the saved config lacks it. The settings
  /// page shows these, so what it shows is what codes are generated with.
  static const Map<String, dynamic> defaults = {
    kCountryCode: '',
    kCountryCodeWidth: 3,
    kOrganizationCode: '',
    kOrganizationCodeWidth: 3,
    kAreaIdentifierWidth: 3,
    kCaveLocalIndexWidth: 3,
    kCavePlaceLocalIndexWidth: 4,
    kAllowNonDigit: false,
    kMainEntranceSuffix: '0001',
    kSegmentSeparator: '',
  };

  /// The value [key] takes when codes are generated from [config].
  static Object? effectiveValue(Map<String, dynamic> config, String key) {
    final stored =
        config[key] ??
        (key == kAreaIdentifierWidth
            ? config[kLegacyAreaIdentifierWidth]
            : null);
    return stored ?? defaults[key];
  }

  final AppDatabase _db;
  final Map<String, dynamic> _config;
  final CaveLocalIndexWriter _caveIndexWriter;

  GlobalHierarchicalStrategy(this._db, this._config, this._caveIndexWriter);

  @override
  String get id => strategyId;

  @override
  String get displayNameKey => 'place_code_strategy_global_hierarchical';

  @override
  String get shortDescriptionKey =>
      'place_code_strategy_global_hierarchical_short';

  @override
  String get longDescriptionKey =>
      'place_code_strategy_global_hierarchical_long';

  @override
  Map<String, dynamic> get defaultConfig => defaults;

  Object? _value(String key) => effectiveValue(_config, key);

  int _int(String key) => (_value(key) as num).toInt();

  String get _country => _value(kCountryCode) as String;
  String get _org => _value(kOrganizationCode) as String;
  int get _areaIdentifierWidth => _int(kAreaIdentifierWidth);
  int get _caveLocalIndexWidth => _int(kCaveLocalIndexWidth);
  int get _cavePlaceLocalIndexWidth => _int(kCavePlaceLocalIndexWidth);
  bool get _allowNonDigit => _value(kAllowNonDigit) as bool;
  String get _mainEntranceSuffix => _value(kMainEntranceSuffix) as String;

  /// A separator the scanner would cut a code at is treated as none: the
  /// value can arrive through sync without passing the settings field that
  /// rejects it, and one such character would break every code allocated.
  String get _sep {
    final sep = _value(kSegmentSeparator) as String;
    return QrLabelPayload.isSeparatorScannable(sep) ? sep : '';
  }

  // ----- Pure composition (no DB, no allocation) -----
  //
  // These compose a PCI for a *hypothetical* cave/place from explicit
  // inputs, sharing the exact concatenation rules of [generate] so codes
  // pre-generated for an index range match what the app would later assign.
  // Used by range QR pre-generation.

  /// Whether the dataset codes ([kCountryCode] + [kOrganizationCode]) are
  /// set. [generate] aborts without them, so composition is meaningless.
  bool get isDatasetConfigured => _country.isNotEmpty && _org.isNotEmpty;

  /// The reserved main-entrance place index (integer form of
  /// [kMainEntranceSuffix]), or null when the suffix is not numeric. A
  /// regular place must never reuse it.
  int? get reservedPlaceIndex => int.tryParse(_mainEntranceSuffix);

  /// The area segment a [SurfaceArea] contributes to a PCI baseline, with
  /// the same zeros/nines fallbacks as [generate]: zeros when there is no
  /// area, nines when the area has no `general_area_identifier`.
  String areaSegmentForArea(SurfaceArea? area) {
    if (area == null) return '0' * _areaIdentifierWidth;
    final id = area.generalAreaIdentifier;
    if (id == null || id.isEmpty) return '9' * _areaIdentifierWidth;
    return id;
  }

  /// Compose the main-entrance PCI for a hypothetical cave whose local
  /// index is [caveLocalIndex] (zero-padded to the configured width).
  ///
  /// Mirrors [generate]: the reserved [kMainEntranceSuffix] is used only
  /// when non-empty; otherwise the main entrance is the first allocated
  /// place index (a hypothetical cave has no places yet, so that is `1`
  /// padded to the place width).
  String composeMainEntrancePci({
    required String areaSegment,
    required int caveLocalIndex,
  }) {
    final caveLocal = caveLocalIndex.toString().padLeft(
      _caveLocalIndexWidth,
      '0',
    );
    final baseline =
        _country + _sep + _org + _sep + areaSegment + _sep + caveLocal;
    final placeSegment = _mainEntranceSuffix.isNotEmpty
        ? _mainEntranceSuffix
        : (1).toString().padLeft(_cavePlaceLocalIndexWidth, '0');
    return baseline + _sep + placeSegment;
  }

  /// Compose the PCI for a hypothetical place [placeLocalIndex] (zero-padded
  /// to the configured width) under a cave that already carries
  /// [caveLocalIndex] (its stored, verbatim value).
  String composePlacePci({
    required String areaSegment,
    required String caveLocalIndex,
    required int placeLocalIndex,
  }) {
    final placeLocal = placeLocalIndex.toString().padLeft(
      _cavePlaceLocalIndexWidth,
      '0',
    );
    final baseline =
        _country + _sep + _org + _sep + areaSegment + _sep + caveLocalIndex;
    return baseline + _sep + placeLocal;
  }

  // ----- Generation -----

  @override
  Future<PlaceCodeGenerationResult> generate({
    required Uuid caveUuid,
    required Uuid cavePlaceUuid,
    required bool isMainEntrance,
  }) async {
    if (_country.isEmpty || _org.isEmpty) {
      return const PlaceCodeGenerationResult.aborted(
        PlaceCodeAbortReason.missingDatasetConfig,
      );
    }

    final cave =
        await (_db.select(_db.caves)
              ..where((c) => c.uuid.equalsValue(caveUuid))
              ..limit(1))
            .getSingleOrNull();
    if (cave == null) {
      return const PlaceCodeGenerationResult.skipped(
        PlaceCodeSkipReason.caveMissing,
      );
    }

    // Determine the area segment; fall back to zeros / nines when data
    // is missing rather than skipping the cave/place entirely.
    FallbackReason? fallback;
    final String areaSegment;
    if (cave.surfaceAreaUuid == null) {
      areaSegment = '0' * _areaIdentifierWidth;
      fallback = FallbackReason.noSurfaceArea;
    } else {
      final area =
          await (_db.select(_db.surfaceAreas)
                ..where((a) => a.uuid.equalsValue(cave.surfaceAreaUuid!))
                ..limit(1))
              .getSingleOrNull();
      final identifier = area?.generalAreaIdentifier;
      if (identifier == null || identifier.isEmpty) {
        areaSegment = '9' * _areaIdentifierWidth;
        fallback = FallbackReason.noIdentifier;
      } else {
        areaSegment = identifier;
      }
    }

    // Reuse the cave_local_index if already set; otherwise allocate one.
    var caveLocal = cave.caveLocalIndex;
    if (caveLocal == null || caveLocal.isEmpty) {
      caveLocal = await _allocateCaveLocalIndex(
        areaSegment: areaSegment,
        currentCaveUuid: caveUuid,
      );
      // Persisted so later codes for this cave share the prefix, here and
      // on every device the cave syncs to.
      await _caveIndexWriter.setCaveLocalIndex(caveUuid, caveLocal);
    }

    final baseline =
        _country + _sep + _org + _sep + areaSegment + _sep + caveLocal;

    // Main entrance suffix reservation.
    if (isMainEntrance && _mainEntranceSuffix.isNotEmpty) {
      final candidate = baseline + _sep + _mainEntranceSuffix;
      final taken = await _pciExistsExceptSelf(candidate, cavePlaceUuid);
      if (!taken) {
        return fallback != null
            ? PlaceCodeGenerationResult.fallback(candidate, fallback)
            : PlaceCodeGenerationResult.ok(candidate);
      }
    }

    final placeLocal = await _allocateCavePlaceLocalIndex(
      baseline: baseline,
      currentCavePlaceUuid: cavePlaceUuid,
    );
    final pci = baseline + _sep + placeLocal;
    return fallback != null
        ? PlaceCodeGenerationResult.fallback(pci, fallback)
        : PlaceCodeGenerationResult.ok(pci);
  }

  // ----- Validation -----

  @override
  Future<String?> validate(
    String pci, {
    required Uuid cavePlaceUuid,
    required Uuid caveUuid,
  }) async {
    if (pci.isEmpty) return 'place_code_error_empty';

    final parsed = _tryParse(pci);
    if (parsed == null) return 'place_code_error_layout_mismatch';

    if (!_allowNonDigit) {
      for (final seg in parsed.segments) {
        if (seg.contains(RegExp(r'[^0-9]'))) {
          return 'place_code_error_must_be_digits';
        }
      }
    }

    // Baseline match check (warning-level in §4.2; we return a soft
    // i18n key the caller can render as a non-blocking warning).
    final cave =
        await (_db.select(_db.caves)
              ..where((c) => c.uuid.equalsValue(caveUuid))
              ..limit(1))
            .getSingleOrNull();
    if (cave != null && cave.surfaceAreaUuid != null) {
      final area =
          await (_db.select(_db.surfaceAreas)
                ..where((a) => a.uuid.equalsValue(cave.surfaceAreaUuid!))
                ..limit(1))
              .getSingleOrNull();
      final areaSegment = area?.generalAreaIdentifier ?? '';
      final expectedBaseline =
          _country + _org + areaSegment + (cave.caveLocalIndex ?? '');
      final actualBaseline =
          parsed.country + parsed.organization + parsed.area + parsed.caveLocal;
      if (expectedBaseline.isNotEmpty && expectedBaseline != actualBaseline) {
        // Caller may treat as warning-with-override (§4.2 Q-S1a).
        return 'place_code_warning_baseline_mismatch';
      }
    }

    // Global uniqueness.
    final dup = await _pciExistsExceptSelf(pci, cavePlaceUuid);
    if (dup) return 'place_code_error_not_unique';
    return null;
  }

  // ----- Helpers -----

  /// The area segment a cave contributes to a PCI baseline, applying the
  /// same zeros/nines fallbacks as [generate]. [areaIdById] maps a
  /// surface-area uuid to its `general_area_identifier` (batch-loaded so we
  /// avoid a query per cave). Kept in sync with the inline logic in
  /// [generate] — both must classify a cave into the same area bucket.
  String _areaSegmentForCave(Cave cave, Map<Uuid, String?> areaIdById) {
    final areaUuid = cave.surfaceAreaUuid;
    if (areaUuid == null) return '0' * _areaIdentifierWidth;
    final id = areaIdById[areaUuid];
    if (id == null || id.isEmpty) return '9' * _areaIdentifierWidth;
    return id;
  }

  Future<String> _allocateCaveLocalIndex({
    required String areaSegment,
    required Uuid currentCaveUuid,
  }) async {
    // cave_local_index is the smallest unused value *within* an area
    // (<country><org><area>), not globally — two caves in different areas
    // may both be index 001. Only caves sharing this [areaSegment] compete
    // for the space. We rely on caves.cave_local_index for the canonical
    // record; PCIs in cave_places are not consulted because they may not
    // exist yet.
    final caves = await _db.select(_db.caves).get();
    // Batch-load surface-area identifiers to classify each cave's area
    // without a query apiece.
    final areas = await _db.select(_db.surfaceAreas).get();
    final areaIdById = {for (final a in areas) a.uuid: a.generalAreaIdentifier};
    final used = <int>{};
    for (final c in caves) {
      if (c.uuid == currentCaveUuid) continue;
      final v = c.caveLocalIndex;
      if (v == null || v.isEmpty) continue;
      final n = int.tryParse(v);
      if (n == null) continue;
      if (_areaSegmentForCave(c, areaIdById) != areaSegment) continue;
      used.add(n);
    }
    var next = 1;
    while (used.contains(next)) {
      next++;
    }
    return next.toString().padLeft(_caveLocalIndexWidth, '0');
  }

  Future<String> _allocateCavePlaceLocalIndex({
    required String baseline,
    required Uuid currentCavePlaceUuid,
  }) async {
    // Find existing PCIs sharing this baseline; pull out the suffix
    // and collect the integer values.
    final width = _cavePlaceLocalIndexWidth;
    final allPlaces = await _db.select(_db.cavePlaces).get();
    final used = <int>{};
    for (final cp in allPlaces) {
      if (cp.uuid == currentCavePlaceUuid) continue;
      final v = cp.placeCodeIdentifier;
      if (v == null || v.isEmpty) continue;
      if (!v.startsWith(baseline)) continue;
      var suffix = v.substring(baseline.length);
      if (_sep.isNotEmpty && suffix.startsWith(_sep)) {
        suffix = suffix.substring(_sep.length);
      }
      // Only treat fixed-width numeric suffixes as "used".
      if (suffix.length != width) continue;
      final n = int.tryParse(suffix);
      if (n != null) used.add(n);
    }
    final reserved = int.tryParse(_mainEntranceSuffix);
    var next = 1;
    while (used.contains(next) || next == reserved) {
      next++;
    }
    return next.toString().padLeft(width, '0');
  }

  Future<bool> _pciExistsExceptSelf(String pci, Uuid cavePlaceUuid) async {
    final dup =
        await (_db.select(_db.cavePlaces)..where(
              (cp) =>
                  cp.uuid.equalsValue(cavePlaceUuid).not() &
                  cp.placeCodeIdentifier.equals(pci),
            ))
            .get();
    return dup.isNotEmpty;
  }

  _ParsedPci? _tryParse(String pci) {
    final countryW = _int(kCountryCodeWidth);
    final orgW = _int(kOrganizationCodeWidth);
    final caveW = _caveLocalIndexWidth;
    final placeW = _cavePlaceLocalIndexWidth;
    final sep = _sep;

    if (sep.isEmpty) {
      // The area width is variable. We can only recover it if the rest
      // of the segments add up.
      final fixedHead = countryW + orgW;
      final fixedTail = caveW + placeW;
      if (pci.length <= fixedHead + fixedTail) return null;
      final areaLen = pci.length - fixedHead - fixedTail;
      try {
        return _ParsedPci(
          country: pci.substring(0, countryW),
          organization: pci.substring(countryW, countryW + orgW),
          area: pci.substring(fixedHead, fixedHead + areaLen),
          caveLocal: pci.substring(
            fixedHead + areaLen,
            fixedHead + areaLen + caveW,
          ),
          placeLocal: pci.substring(fixedHead + areaLen + caveW),
        );
      } catch (_) {
        return null;
      }
    }
    final parts = pci.split(sep);
    if (parts.length != 5) return null;
    return _ParsedPci(
      country: parts[0],
      organization: parts[1],
      area: parts[2],
      caveLocal: parts[3],
      placeLocal: parts[4],
    );
  }
}

class _ParsedPci {
  final String country;
  final String organization;
  final String area;
  final String caveLocal;
  final String placeLocal;
  const _ParsedPci({
    required this.country,
    required this.organization,
    required this.area,
    required this.caveLocal,
    required this.placeLocal,
  });
  List<String> get segments => [
    country,
    organization,
    area,
    caveLocal,
    placeLocal,
  ];
}
