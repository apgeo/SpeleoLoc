import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison_service.dart';

/// The caver is told why there is nothing to compare, rather than shown an
/// empty list that reads as "nothing differs".
void main() {
  SilexgisHeldItem held(
    SyncUploadSection section, {
    Map<String, Object?>? current,
  }) => SilexgisHeldItem(
    section: section,
    entityUuid: Uuid.v7(),
    entityTable: 'caves',
    reviewId: '',
    isConflict: true,
    current: current,
  );

  final service = SilexgisVersionComparisonService(<SilexgisVersionComparer>[
    _Comparer(),
  ]);

  test('without the server\'s row, it says none was sent', () async {
    expect(
      await service.compare(held(SyncUploadSection.rows)),
      isA<SilexgisNoServerCopy>(),
    );
  });

  test(
    'a section nobody compares says the differences are not shown',
    () async {
      expect(
        await service.compare(
          held(SyncUploadSection.placeStations, current: <String, Object?>{}),
        ),
        isA<SilexgisNotCompared>(),
      );
    },
  );

  test('a local row gone says the same', () async {
    expect(
      await service.compare(
        held(SyncUploadSection.rows, current: <String, Object?>{'gone': true}),
      ),
      isA<SilexgisNotCompared>(),
    );
  });

  test('otherwise, the section\'s differences', () async {
    final compared = await service.compare(
      held(SyncUploadSection.rows, current: <String, Object?>{}),
    );
    expect(compared, isA<SilexgisVersionsCompared>());
    expect((compared as SilexgisVersionsCompared).differences, hasLength(1));
  });
}

class _Comparer implements SilexgisVersionComparer {
  @override
  Set<SyncUploadSection> get sections => const <SyncUploadSection>{
    SyncUploadSection.rows,
  };

  @override
  Future<List<SilexgisFieldDifference>?> differences(
    SilexgisHeldItem held,
    Map<String, Object?> current,
  ) async => current['gone'] == true
      ? null
      : const <SilexgisFieldDifference>[
          SilexgisFieldDifference(
            field: SilexgisComparedField.name,
            phone: SilexgisTextValue('Mine'),
            server: SilexgisTextValue('Theirs'),
          ),
        ];
}
