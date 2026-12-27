/// Where the caver wants ground to be downloaded from, while a SilexGIS
/// installation offers some of its own.
enum GroundWish {
  /// An installation, where it has ground; else the open service.
  silexgis,

  /// The open service, always.
  mapterhorn,

  /// To be asked each time.
  ask;

  /// Asks when nothing, or nothing this version knows, was saved.
  static GroundWish of(String? saved) => values.firstWhere(
    (wish) => wish.name == saved,
    orElse: () => GroundWish.ask,
  );
}
