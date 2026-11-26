import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';

/// One upload section's part in comparing the phone's version of an item with
/// the server's.
///
/// A section is compared by writing a comparer and passing it to
/// [SilexgisVersionComparisonService]; a section without one says so instead.
abstract interface class SilexgisVersionComparer {
  Set<SyncUploadSection> get sections;

  /// The fields of [held]'s local row that differ from [current], the
  /// server's row as the section's stream shapes it. Null when the local row
  /// is gone.
  Future<List<SilexgisFieldDifference>?> differences(
    SilexgisHeldItem held,
    Map<String, Object?> current,
  );
}

/// What differs between the phone's version of a held item and the server's,
/// so that giving up the caver's version is not chosen blind.
class SilexgisVersionComparisonService {
  SilexgisVersionComparisonService(List<SilexgisVersionComparer> comparers)
    : _comparers = <SyncUploadSection, SilexgisVersionComparer>{
        for (final comparer in comparers)
          for (final section in comparer.sections) section: comparer,
      };

  final Map<SyncUploadSection, SilexgisVersionComparer> _comparers;

  Future<SilexgisVersionComparison> compare(SilexgisHeldItem held) async {
    final current = held.current;
    if (current == null) return const SilexgisNoServerCopy();
    final comparer = _comparers[held.section];
    if (comparer == null) return const SilexgisNotCompared();
    final differences = await comparer.differences(held, current);
    return differences == null
        ? const SilexgisNotCompared()
        : SilexgisVersionsCompared(differences);
  }
}
