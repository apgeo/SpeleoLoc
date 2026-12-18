import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/trip_point_time_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  Future<void> openDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => TripPointTimeDialog.show(
              context,
              initial: DateTime(2026, 5, 1, 10, 0),
              tripStart: DateTime(2026, 5, 1, 9, 0),
              tripEnd: DateTime(2026, 5, 1, 12, 0),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a picker answered after the dialog is gone changes nothing', (
    tester,
  ) async {
    await openDialog(tester);

    await tester.tap(find.byIcon(Icons.calendar_today));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);

    // The dialog's route disappears (for example the page under it is
    // replaced) while the picker is still up.
    final dialogContext = tester.element(find.byType(TripPointTimeDialog));
    Navigator.of(dialogContext).removeRoute(ModalRoute.of(dialogContext)!);
    await tester.pumpAndSettle();

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
