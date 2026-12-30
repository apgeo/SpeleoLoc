import 'package:speleoloc/services/silexgis/silexgis_contract.dart';

/// What a server can do, asked at the start of every run.
///
/// [features] is worked out per request rather than fixed for a build — a part
/// an installation can switch off is named only while it is on — so an answer
/// kept from an earlier run can offer a part that is gone. It is also the
/// cheapest place to discover that a stored credential has lapsed: it answers
/// `401` like every other route.
class SilexgisCapabilities {
  const SilexgisCapabilities({
    required this.contractVersion,
    required this.pageSizeMax,
    required this.uploadRowsMax,
    required this.features,
  });

  /// The protocol generation this build of the server speaks. A statement
  /// about its code, not a setting an installation may lower.
  final int contractVersion;

  /// Ceilings this installation is configured to allow. Asking for more is not
  /// an error — the server clamps — but a device that asks blind cannot tell
  /// how much it actually got without counting, so size to these rather than
  /// compiling numbers in.
  final int pageSizeMax;
  final int uploadRowsMax;

  /// The optional halves of the contract this build actually serves. It is how
  /// a device meets a server that has shipped some of the protocol and not the
  /// rest, and takes what is there. A name this build does not know is
  /// ignored.
  final List<String> features;

  bool get servesDownload =>
      features.contains(SilexgisContract.featureDownload);
  bool get servesUpload => features.contains(SilexgisContract.featureUpload);
  bool get servesDocuments =>
      features.contains(SilexgisContract.featureDocuments);
  bool get servesDocumentUpload =>
      features.contains(SilexgisContract.featureDocumentUpload);
  bool get servesTrips => features.contains(SilexgisContract.featureTrips);
  bool get servesReviews => features.contains(SilexgisContract.featureReviews);
  bool get servesRasters => features.contains(SilexgisContract.featureRasters);
  bool get servesPeople => features.contains(SilexgisContract.featurePeople);
  bool get servesSurveyModels =>
      features.contains(SilexgisContract.featureSurveyModels);
  bool get servesSurveyModelPlacement =>
      features.contains(SilexgisContract.featureSurveyModelPlacement);
  bool get servesTerrainGround =>
      features.contains(SilexgisContract.featureTerrainGround);

  /// True when this build's pinned version and the server's agree. A mismatch
  /// is refused rather than interpreted generously, so it is worth answering
  /// before an upload is composed rather than after it is refused whole.
  bool get speaksOurContract => contractVersion == SilexgisContract.version;

  static SilexgisCapabilities fromJson(Map<String, Object?> json) =>
      SilexgisCapabilities(
        contractVersion: (json['contractVersion'] as num?)?.toInt() ?? 0,
        pageSizeMax: (json['pageSizeMax'] as num?)?.toInt() ?? 0,
        uploadRowsMax: (json['uploadRowsMax'] as num?)?.toInt() ?? 0,
        features: (json['features'] as List? ?? const <Object?>[])
            .whereType<String>()
            .toList(growable: false),
      );
}
