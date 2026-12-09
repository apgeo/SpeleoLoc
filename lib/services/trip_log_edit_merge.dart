/// What saving a trip log edited by hand stores, when the stored log may
/// have changed since the editor read it: points logged meanwhile append
/// their lines to the stored log, and writing the editor's text as it stands
/// would drop them for good — later appends only add the newest line.
class TripLogEditMerge {
  const TripLogEditMerge._(this.text, {required this.fellBehind});

  /// Works out the save from the log as the editor [loaded] it, the text the
  /// caver [edited], and the log [stored] now.
  ///
  /// A stored log that still starts with what was loaded only had lines
  /// appended, and those go after the caver's text. One rewritten otherwise
  /// (a narrative re-render, a regeneration, a sync) cannot be merged line by
  /// line: the caver's text wins and the log is marked behind its points, so
  /// the existing out-of-date prompt offers to regenerate it.
  factory TripLogEditMerge.of({
    required String loaded,
    required String edited,
    required String stored,
  }) {
    if (stored == loaded) {
      return TripLogEditMerge._(edited, fellBehind: false);
    }
    // Nothing typed: the newer log stands as it is.
    if (edited == loaded) {
      return const TripLogEditMerge._(null, fellBehind: false);
    }
    if (stored.startsWith(loaded)) {
      final tail = stored.substring(loaded.length);
      final needsBreak =
          edited.isNotEmpty && !edited.endsWith('\n') && !tail.startsWith('\n');
      return TripLogEditMerge._(
        '$edited${needsBreak ? '\n' : ''}$tail',
        fellBehind: false,
      );
    }
    return TripLogEditMerge._(edited, fellBehind: true);
  }

  /// The log to write, or null when the stored one should stay.
  final String? text;

  /// The stored log was rewritten underneath the editor, so what is written
  /// no longer follows the trip's points.
  final bool fellBehind;
}
