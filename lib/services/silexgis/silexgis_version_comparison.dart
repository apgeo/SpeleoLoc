/// A field the caver can compare between the phone's version of an item and
/// the server's, in the order the comparison lists them.
enum SilexgisComparedField {
  name,
  description,
  position,
  altitude,
  depth,
  placeCode,
  qrCode,
  caveIndex,
  areaIdentifier,
  startedAt,
  endedAt,
  log,
  scannedAt,
  place,
  notes,
  mapType,
  mapOrder,
  pinPosition,
}

/// One side's value of a [SilexgisComparedField].
///
/// Each kind says what counts as the same, so that what only the storage
/// differs in — a timestamp's milliseconds, a coordinate's last digits, a
/// title a phone keeps shorter — is not shown to the caver as a change.
sealed class SilexgisFieldValue {
  const SilexgisFieldValue();

  bool sameAs(SilexgisFieldValue other);
}

class SilexgisTextValue extends SilexgisFieldValue {
  const SilexgisTextValue(this.text, {String? matchAs}) : _matchAs = matchAs;

  /// Text that is blank is no value: an emptied description and one never
  /// written read the same to the caver.
  static SilexgisTextValue? of(String? text, {String? matchAs}) =>
      text == null || text.trim().isEmpty
      ? null
      : SilexgisTextValue(text, matchAs: matchAs);

  final String text;

  /// What the text is compared as, when that is not the text itself.
  final String? _matchAs;

  String get _key => _matchAs ?? text;

  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisTextValue && other._key == _key;
}

/// A length in metres.
class SilexgisMetresValue extends SilexgisFieldValue {
  const SilexgisMetresValue(this.metres);

  static SilexgisMetresValue? of(double? metres) =>
      metres == null ? null : SilexgisMetresValue(metres);

  final double metres;

  /// The phone keeps altitudes and depths to the centimetre.
  static const double _tolerance = 0.005;

  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisMetresValue &&
      (other.metres - metres).abs() < _tolerance;
}

/// A latitude and longitude, in degrees.
class SilexgisPositionValue extends SilexgisFieldValue {
  const SilexgisPositionValue(this.latitude, this.longitude);

  static SilexgisPositionValue? of(double? latitude, double? longitude) =>
      latitude == null || longitude == null
      ? null
      : SilexgisPositionValue(latitude, longitude);

  final double latitude;
  final double longitude;

  /// About a centimetre: less than any position a caver records differs by.
  static const double _tolerance = 1e-7;

  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisPositionValue &&
      (other.latitude - latitude).abs() < _tolerance &&
      (other.longitude - longitude).abs() < _tolerance;
}

/// A moment, as epoch milliseconds.
class SilexgisMomentValue extends SilexgisFieldValue {
  const SilexgisMomentValue(this.epochMs);

  static SilexgisMomentValue? ofEpochMs(int? epochMs) =>
      epochMs == null ? null : SilexgisMomentValue(epochMs);

  static SilexgisMomentValue? ofWire(String? iso) {
    final parsed = iso == null ? null : DateTime.tryParse(iso);
    return parsed == null
        ? null
        : SilexgisMomentValue(parsed.millisecondsSinceEpoch);
  }

  final int epochMs;

  /// Some installations keep whole seconds only.
  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisMomentValue && other.epochMs ~/ 1000 == epochMs ~/ 1000;
}

/// Another item, by its identifier, with its name on this phone when the
/// phone has it.
class SilexgisReferenceValue extends SilexgisFieldValue {
  const SilexgisReferenceValue(this.id, {this.label});

  final String id;

  /// Null when this phone does not hold the item.
  final String? label;

  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisReferenceValue &&
      other.id.toLowerCase() == id.toLowerCase();
}

/// A raster map's kind, by the phone's own name for it.
class SilexgisMapTypeValue extends SilexgisFieldValue {
  const SilexgisMapTypeValue(this.localName);

  final String localName;

  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisMapTypeValue && other.localName == localName;
}

/// A whole number, such as a map's place in its cave's list.
class SilexgisCountValue extends SilexgisFieldValue {
  const SilexgisCountValue(this.value);

  final int value;

  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisCountValue && other.value == value;
}

/// A point on a map picture, in its pixels.
class SilexgisPixelValue extends SilexgisFieldValue {
  const SilexgisPixelValue(this.x, this.y);

  static SilexgisPixelValue? of(int? x, int? y) =>
      x == null || y == null ? null : SilexgisPixelValue(x, y);

  final int x;
  final int y;

  @override
  bool sameAs(SilexgisFieldValue other) =>
      other is SilexgisPixelValue && other.x == x && other.y == y;
}

/// One side's comparable fields. A field present with a null value has none
/// on that side.
typedef SilexgisVersionFields = Map<SilexgisComparedField, SilexgisFieldValue?>;

/// A field the two versions disagree on.
class SilexgisFieldDifference {
  const SilexgisFieldDifference({
    required this.field,
    required this.phone,
    required this.server,
  });

  final SilexgisComparedField field;

  /// Null when that side has no value.
  final SilexgisFieldValue? phone;
  final SilexgisFieldValue? server;
}

/// The fields [phone] and [server] disagree on, in [SilexgisComparedField]
/// order. A field only one side states counts as having no value on the
/// other.
List<SilexgisFieldDifference> silexgisDifferences(
  SilexgisVersionFields phone,
  SilexgisVersionFields server,
) => <SilexgisFieldDifference>[
  for (final field in SilexgisComparedField.values)
    if ((phone.containsKey(field) || server.containsKey(field)) &&
        !_same(phone[field], server[field]))
      SilexgisFieldDifference(
        field: field,
        phone: phone[field],
        server: server[field],
      ),
];

bool _same(SilexgisFieldValue? a, SilexgisFieldValue? b) {
  if (a == null || b == null) return a == null && b == null;
  return a.sameAs(b);
}

/// What the caver can be shown of the two versions of an item before giving
/// theirs up.
sealed class SilexgisVersionComparison {
  const SilexgisVersionComparison();
}

/// The server's version came with the decision, and these fields differ. Empty
/// when nothing this application shows differs.
class SilexgisVersionsCompared extends SilexgisVersionComparison {
  const SilexgisVersionsCompared(this.differences);

  final List<SilexgisFieldDifference> differences;
}

/// The installation did not hand its version over with the decision, so there
/// is nothing on this phone to compare with.
class SilexgisNoServerCopy extends SilexgisVersionComparison {
  const SilexgisNoServerCopy();
}

/// The server's version is here, but this application does not compare items
/// of this kind, or no longer holds its own version.
class SilexgisNotCompared extends SilexgisVersionComparison {
  const SilexgisNotCompared();
}
