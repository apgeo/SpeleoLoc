/// The server's row of an item, as a decision handed it over, is not in the
/// shape its stream delivers.
///
/// Raised by a `SilexgisServerRowHandler` before it writes anything, so the
/// row can be treated as not handed over at all. Kept apart from a failure of
/// the write itself, which must still fail the read it is part of.
class SilexgisUnreadableServerRow implements Exception {
  const SilexgisUnreadableServerRow(this.cause);

  final Object cause;

  /// Runs [parse], turning whatever it throws into this exception.
  static T read<T>(T Function() parse) {
    try {
      return parse();
    } on Object catch (e) {
      throw SilexgisUnreadableServerRow(e);
    }
  }

  @override
  String toString() => 'SilexgisUnreadableServerRow: $cause';
}
