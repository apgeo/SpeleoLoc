import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/location/last_located_place.dart';
import 'package:speleoloc/services/qr_code_lookup_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/qr_code_lookup_handler.dart';
import 'package:speleoloc/widgets/text_prompt_dialog.dart';

class _Service extends Fake implements QrCodeLookupService {}

class _Trips extends Fake implements CaveTripService {}

class _Maps extends Fake implements IRasterMapRepository {}

class _Definitions extends Fake implements IDefinitionRepository {}

class _Caves extends Fake implements ICaveRepository {}

class _TripRepo extends Fake implements ICaveTripRepository {}

class _Last extends Fake implements LastLocatedPlace {}

/// The manual-entry dialog owns its text field: answering it must not leave
/// a disposed controller behind for the dialog's closing animation to touch.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  final handler = QrCodeLookupHandler(
    _Service(),
    _Trips(),
    _Maps(),
    _Definitions(),
    _Caves(),
    _TripRepo(),
    _Last(),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => handler.manualInputAndHandle(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('cancelling closes the dialog cleanly', (tester) async {
    await open(tester);
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.text(LocServ.inst.t('cancel')));
    // Frames while the dialog animates out, which still draw its text field.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('an empty entry does nothing', (tester) async {
    await open(tester);

    await tester.tap(
      find.text(LocServ.inst.t('search_place_by_qr_code_by_identifier')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('the prompt hands back what was typed, trimmed', (tester) async {
    String? answer = 'unset';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showTextPromptDialog(
              context,
              title: 'Title',
              label: 'Label',
              confirmLabel: 'Go',
              initialText: 'start',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('start'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '  AB-12 ');
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();

    expect(answer, 'AB-12');
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling the prompt answers null', (tester) async {
    String? answer = 'unset';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await showTextPromptDialog(
              context,
              title: 'Title',
              label: 'Label',
              confirmLabel: 'Go',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(LocServ.inst.t('cancel')));
    await tester.pumpAndSettle();

    expect(answer, isNull);
  });
}
