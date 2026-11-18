/// Brings back the sync stamps of incoming rows that run past this device's
/// clock by more than [margin].
///
/// A phone with a wrong date stamps its edits with that date, and
/// last-writer-wins would let them beat every edit made anywhere until the
/// date has passed; a deletion so stamped would keep its record deleted
/// against every later edit. Ordinary drift between phones stays well within
/// the margin and is left alone.
///
/// The stamps are rewritten in place, and one warning per table names how
/// many rows were capped, the furthest date among them and the first record,
/// so the sync log shows which device's clock to look at.
class SyncFutureStampCap {
  SyncFutureStampCap({required int nowMs, this.margin = defaultMargin})
    : _limit = nowMs + margin.inMilliseconds;

  /// How far ahead of this device's clock an incoming stamp may run.
  static const Duration defaultMargin = Duration(days: 1);

  /// The stamps that decide which version of a row, or which deletion, wins.
  static const Set<String> rowStampColumns = <String>{
    'created_at',
    'updated_at',
    'deleted_at',
  };

  /// The stamp that decides when a change-log entry, a deletion among them,
  /// happened.
  static const Set<String> changeLogStampColumns = <String>{'changed_at'};

  final Duration margin;
  final int _limit;

  /// Caps [columns] of every row in [rows], adding a warning to [warnings]
  /// when any was capped. [label] names the rows in that warning; [idColumn]
  /// is the column that names a row's record.
  void apply(
    String label,
    List<Map<String, dynamic>> rows,
    Set<String> columns,
    List<String> warnings, {
    String idColumn = 'uuid',
  }) {
    var capped = 0;
    var furthest = 0;
    Object? first;
    for (final row in rows) {
      var touched = false;
      for (final column in columns) {
        final value = row[column];
        if (value is! int || value <= _limit) continue;
        if (value > furthest) furthest = value;
        row[column] = _limit;
        touched = true;
      }
      if (!touched) continue;
      first ??= row[idColumn];
      capped++;
    }
    if (capped == 0) return;
    warnings.add(
      '$label: $capped ${capped == 1 ? 'row' : 'rows'} dated up to '
      '${_iso(furthest)}, ahead of this device\'s clock, taken as '
      '${_iso(_limit)}${first == null ? '' : ' (first: $first)'}',
    );
  }

  static String _iso(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
}
