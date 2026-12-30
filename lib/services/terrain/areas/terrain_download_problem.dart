/// Why an area did not arrive.
enum TerrainDownloadProblem {
  /// No network, or the service did not answer.
  offline,

  /// Only a network that may cost money is left, and nobody agreed to it.
  needsWifi,

  /// The service asked to be left alone for a while.
  busy,

  /// The service answered with something that is not what it promises.
  service,

  /// A tile arrived damaged. What was fetched is thrown away.
  damaged,

  /// What the service has cannot be read, or is far larger than it should be.
  /// Asking again brings the same.
  faulty,

  /// The copy on the phone has clearly more of the square than the server
  /// gives now, and stays.
  lessThanKept,

  /// The server no longer has the ground that was chosen, or has none for
  /// this square.
  groundGone,

  diskFull,

  /// The area could not be written or read back.
  storage,

  cancelled,
}

class TerrainDownloadException implements Exception {
  const TerrainDownloadException(this.problem, [this.cause]);

  final TerrainDownloadProblem problem;

  /// For the log only.
  final Object? cause;

  @override
  String toString() =>
      'TerrainDownloadException(${problem.name}${cause == null ? '' : ', $cause'})';
}
