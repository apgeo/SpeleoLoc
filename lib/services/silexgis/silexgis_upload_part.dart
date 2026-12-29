import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_result.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_runner.dart';

/// What a part made of its section's answers.
class SilexgisPartAnswers {
  const SilexgisPartAnswers({
    this.refusals = const <SilexgisRefusal>[],
    this.resend = const <SyncUploadItem>[],
    this.held = 0,
  });

  /// Items the caver should be told about.
  final List<SilexgisRefusal> refusals;

  /// Items to send once more in this run, already changed as their answer
  /// asked.
  final List<SyncUploadItem> resend;

  /// Items left waiting for a reviewer.
  final int held;
}

/// What this run sends, for a part whose items depend on it — a recording
/// goes up when its cave is on the server or goes now, a document when it
/// hangs on something that is or does, and a pin when its map does.
///
/// Parts are built in the order the runner was given them, and a part adds
/// what it sends here as it is built, so a part built later can depend on it.
class SilexgisUploadContext {
  SilexgisUploadContext({
    this.rowsSent = const <Uuid>{},
    this.keptBack = const <Uuid>{},
  });

  /// The rows this run creates or edits — not the removals.
  final Set<Uuid> rowsSent;

  /// What the caver keeps from this installation: rows, trips and scans that
  /// nothing new may be sent about, also when it hangs on something else that
  /// goes.
  final Set<Uuid> keptBack;

  /// The recordings and scans this run creates or edits.
  final Set<Uuid> tripsSent = <Uuid>{};

  /// The raster maps this run creates or edits.
  final Set<Uuid> rasterMapsSent = <Uuid>{};

  /// The phone users named as the author of something this run sends.
  final Set<Uuid> authors = <Uuid>{};
}

/// One section of an upload beside the feature rows: what goes in it, and what
/// to do with each item's answer.
///
/// A new section is added by writing a part and passing it to the upload
/// runner, which chunks every section together and sends them in one upload.
abstract interface class SilexgisUploadPart {
  SyncUploadSection get section;

  /// The items this run sends in [section]. Parts are built in the order the
  /// runner was given them, after the feature rows.
  Future<List<SyncUploadItem>> build(SilexgisUploadContext context);

  /// Stores the answers to [sent]. [resent] is true for items sent a second
  /// time in this run, which are not sent a third.
  Future<SilexgisPartAnswers> apply(
    List<SyncUploadItem> sent,
    List<SyncRowResult> answers, {
    required bool resent,
  });

  /// What [apply] will need, in a later run, to store the answers to [sent]
  /// should this run never hear them: plain JSON, kept beside the items
  /// themselves until the answer is stored.
  Object? keep(List<SyncUploadItem> sent);

  /// Readies this part to [apply] the answers to [items], which an earlier run
  /// sent with [kept] beside them, and returns them as [apply] takes them.
  /// Throws a [FormatException] for a record this build cannot read.
  List<SyncUploadItem> restore(List<Map<String, Object?>> items, Object? kept);
}
