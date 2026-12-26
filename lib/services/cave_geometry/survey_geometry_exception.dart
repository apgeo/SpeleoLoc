/// Why a survey file gave no geometry.
enum SurveyGeometryFailure {
  /// The content contradicts itself or ends early.
  damaged,

  /// A kind of file this reader does not know, though a 3D viewer may.
  unsupported,

  /// A well-formed file without a single survey leg.
  empty,
}

/// Thrown instead of a geometry that would hold only part of the cave.
class SurveyGeometryException implements Exception {
  const SurveyGeometryException(this.failure, this.detail);

  const SurveyGeometryException.damaged(this.detail)
    : failure = SurveyGeometryFailure.damaged;

  final SurveyGeometryFailure failure;

  /// For the log. Holds numbers and positions in the file, never its text.
  final String detail;

  @override
  String toString() => 'SurveyGeometryException(${failure.name}): $detail';
}
