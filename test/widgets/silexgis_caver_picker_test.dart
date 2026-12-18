import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_service.dart';
import 'package:speleoloc/widgets/silexgis_caver_picker.dart';

class _FailingPeople extends Fake implements SilexgisPeopleService {
  @override
  Future<SilexgisCaverChoice?> choiceFor(Uuid userUuid) async =>
      // Every read must be a new object, as the real service's is: the picker
      // keys its field on the choice's identity, so a canonical const instance
      // would never rebuild it. List.of keeps the call from being const.
      SilexgisCaverChoice(
        installation: 'Invented Club',
        caverId: 'c-1',
        cavers: List.of(const [
          SilexgisCaver(caverId: 'c-1', fullName: 'Ana Invented'),
          SilexgisCaver(caverId: 'c-2', fullName: 'Ion Invented'),
        ]),
      );

  @override
  Future<void> choose(Uuid userUuid, String caverId) async =>
      throw Exception('server unreachable');
}

void main() {
  testWidgets('a choice that could not be saved does not stay on screen', (
    tester,
  ) async {
    final user = Uuid.v7();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          silexgisPeopleServiceProvider.overrideWithValue(_FailingPeople()),
        ],
        child: MaterialApp(
          home: Scaffold(body: SilexgisCaverPicker(userUuid: user)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ana Invented'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ion Invented').last);
    await tester.pumpAndSettle();

    // The save failed, so the field goes back to the stored link.
    expect(find.text('Ion Invented'), findsNothing);
    expect(find.text('Ana Invented'), findsOneWidget);
  });
}
