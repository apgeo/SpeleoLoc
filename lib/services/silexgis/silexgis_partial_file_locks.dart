/// The partial files fetches are writing into now.
///
/// One instance serves the whole app: documents fetched on the caver's say-so
/// and survey models fetched by a sync run share one partial folder, and may
/// run at the same time. A second fetch of the same file does not write into
/// it while the first does, and a sweep leaves a held file alone.
class SilexgisPartialFileLocks {
  final Set<String> _held = <String>{};

  /// Holds [path] for one fetch. False when another fetch holds it.
  bool tryHold(String path) => _held.add(path);

  void release(String path) => _held.remove(path);
}
