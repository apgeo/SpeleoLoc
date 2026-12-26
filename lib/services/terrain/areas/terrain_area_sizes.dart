/// What an area takes, as measured from the plains to the high mountains.
/// How steep the ground is decides, and that is not known beforehand, so
/// only the range can be told.
abstract final class TerrainAreaSizes {
  static const int minDownloadMb = 7;
  static const int maxDownloadMb = 14;
  static const int minKeptMb = 2;
  static const int maxKeptMb = 17;

  /// What must be free before an area is begun: what is fetched is kept
  /// until the area is finished, and a phone needs some room left over.
  static const int neededBytes = 60 * 1024 * 1024;
}
