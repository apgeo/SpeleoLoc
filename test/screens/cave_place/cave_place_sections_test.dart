import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_place/cave_place_coordinates_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_entrance_toggles.dart';
import 'package:speleoloc/screens/cave_place/cave_place_form_controller.dart';
import 'package:speleoloc/screens/cave_place/cave_place_pci_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_qcri_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_raster_maps_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_title_section.dart';
import 'package:speleoloc/utils/coordinate_formats.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/layout_harness.dart';

/// The building blocks of the cave place form, on invented values: what a
/// field shows, what a button reports, and that a typo in the typed
/// coordinate entry never reaches the position fields.
void main() {
  useLayoutHarness();

  final storedPlace = CavePlace(
    uuid: Uuid.v7(),
    caveUuid: Uuid.v7(),
    title: 'Invented chamber',
    description: 'Invented description',
    latitude: 45.5,
    longitude: 22.25,
    altitude: 310.5,
    placeCodeIdentifier: 'PCI-1',
    qrCodeResourceIdentifier: 'QCRI-1',
    isEntrance: 0,
    isMainEntrance: 0,
  );

  late CavePlaceFormController form;
  late ValueNotifier<int> changes;

  setUp(() {
    changes = ValueNotifier(0);
    form = CavePlaceFormController()
      ..loadFrom(storedPlace)
      ..attachTextListeners(() => changes.value++);
  });

  tearDown(() {
    form.dispose();
    changes.dispose();
  });

  String t(String key) => LocServ.inst.t(key);

  /// Hosts [build] and rebuilds it whenever a form field changes, as the
  /// page does.
  Future<void> pump(
    WidgetTester tester,
    Widget Function(BuildContext) build,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ValueListenableBuilder<int>(
              valueListenable: changes,
              builder: (context, _, _) => build(context),
            ),
          ),
        ),
      ),
    );
  }

  group('CavePlaceTitleSection', () {
    Widget section({VoidCallback? onExpand, int lines = 1}) =>
        CavePlaceTitleSection(
          form: form,
          descriptionLines: lines,
          onExpandDescription: onExpand ?? () {},
          titleFieldKey: const ValueKey('title'),
          descFieldKey: const ValueKey('description'),
        );

    Color? fill(WidgetTester tester, String key) => tester
        .widget<InputDecorator>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(InputDecorator),
          ),
        )
        .decoration
        .fillColor;

    testWidgets('shows the stored text, untinted', (tester) async {
      await pump(tester, (_) => section());
      expect(find.text('Invented chamber'), findsOneWidget);
      expect(find.text('Invented description'), findsOneWidget);
      expect(fill(tester, 'title'), isNull);
      expect(fill(tester, 'description'), isNull);
    });

    testWidgets('an edit tints only that field, and undoing it clears the '
        'tint', (tester) async {
      await pump(tester, (_) => section());
      await tester.enterText(find.byKey(const ValueKey('title')), 'Renamed');
      await tester.pump();
      expect(fill(tester, 'title'), isNotNull);
      expect(fill(tester, 'description'), isNull);

      await tester.enterText(
        find.byKey(const ValueKey('title')),
        'Invented chamber',
      );
      await tester.pump();
      expect(fill(tester, 'title'), isNull);
      expect(form.hasUnsavedChanges, isFalse);
    });

    testWidgets('the expand button reports once', (tester) async {
      var taps = 0;
      await pump(tester, (_) => section(onExpand: () => taps++));
      await tester.tap(find.byTooltip(t('expand_description')));
      expect(taps, 1);
    });
  });

  group('CavePlaceCoordinatesSection', () {
    var gps = 0;
    var map = 0;

    setUp(() {
      gps = 0;
      map = 0;
    });

    Widget section({
      bool visible = true,
      CoordinateDisplayFormat format = CoordinateDisplayFormat.decimal,
    }) => CavePlaceCoordinatesSection(
      visible: visible,
      form: form,
      onOpenGpsRecorder: () => gps++,
      onOpenMapPicker: () => map++,
      coordinateFormat: format,
    );

    testWidgets('hidden: nothing to type into', (tester) async {
      await pump(tester, (_) => section(visible: false));
      expect(find.byType(TextFormField), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });

    testWidgets('shows the stored position and routes the two '
        'buttons', (tester) async {
      await pump(tester, (_) => section());
      expect(find.text('45.5'), findsOneWidget);
      expect(find.text('22.25'), findsOneWidget);
      expect(find.text('310.5'), findsOneWidget);

      await tester.tap(find.byTooltip(t('record_gps_point')));
      await tester.tap(find.byTooltip(t('map_pick_coordinates')));
      expect((gps, map), (1, 1));
    });

    testWidgets('an edited field is tinted until it matches the stored '
        'value again', (tester) async {
      await pump(tester, (_) => section());
      await tester.enterText(find.byType(TextFormField).first, '45,6');
      await tester.pump();
      expect(form.latModified, isTrue);
      expect(form.longModified, isFalse);

      await tester.enterText(find.byType(TextFormField).first, '45.5');
      await tester.pump();
      expect(form.latModified, isFalse);
    });

    testWidgets('a non-decimal display format adds a live line that '
        'disappears while the text is not a number', (tester) async {
      await pump(tester, (_) => section(format: CoordinateDisplayFormat.dms));
      final line = formatCoordinates(45.5, 22.25, CoordinateDisplayFormat.dms);
      expect(find.text(line), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).first, '45,7x');
      await tester.pump();
      expect(find.text(line), findsNothing);
      expect(tester.takeException(), isNull);

      // A decimal comma is a number, and the line follows it.
      await tester.enterText(find.byType(TextFormField).first, '45,75');
      await tester.pump();
      expect(
        find.text(formatCoordinates(45.75, 22.25, CoordinateDisplayFormat.dms)),
        findsOneWidget,
      );
    });

    testWidgets('the decimal format adds no line', (tester) async {
      await pump(tester, (_) => section());
      expect(
        find.text(formatCoordinates(45.5, 22.25, CoordinateDisplayFormat.dms)),
        findsNothing,
      );
    });

    group('typed entry', () {
      Future<void> openDialog(WidgetTester tester) async {
        await pump(tester, (_) => section());
        await tester.tap(find.byTooltip(t('coord_enter_title')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
      }

      Future<void> typeAndConfirm(WidgetTester tester, String text) async {
        await tester.enterText(find.byType(TextField).last, text);
        await tester.tap(find.text(t('ok')));
        await tester.pumpAndSettle();
      }

      testWidgets('degrees-minutes-seconds fill both fields with seven '
          'decimals', (tester) async {
        await openDialog(tester);
        await typeAndConfirm(tester, '45°21\'33.0"N 22°42\'53.0"E');
        expect(find.byType(AlertDialog), findsNothing);
        expect(form.lat.text, '45.3591667');
        expect(form.long.text, '22.7147222');
        expect(form.alt.text, '310.5', reason: 'altitude is not entered here');
      });

      testWidgets('a decimal comma is read as a decimal point', (tester) async {
        await openDialog(tester);
        await typeAndConfirm(tester, '45,359167 22,714722');
        expect(form.lat.text, '45.3591670');
        expect(form.long.text, '22.7147220');
      });

      testWidgets('a typo keeps the dialog open with an error and leaves '
          'the stored position alone', (tester) async {
        await openDialog(tester);
        await typeAndConfirm(tester, '45.3591 north-ish');
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text(t('coord_enter_invalid')), findsOneWidget);
        expect(form.lat.text, '45.5');
        expect(form.long.text, '22.25');

        // Editing clears the error; a latitude out of range is a typo too.
        await tester.enterText(find.byType(TextField).last, '95 22');
        await tester.pumpAndSettle();
        expect(find.text(t('coord_enter_invalid')), findsNothing);
        await tester.tap(find.text(t('ok')));
        await tester.pumpAndSettle();
        expect(find.text(t('coord_enter_invalid')), findsOneWidget);
        expect(form.lat.text, '45.5');
        expect(form.long.text, '22.25');
      });

      testWidgets('an empty entry is a typo, not a request to clear the '
          'position', (tester) async {
        await openDialog(tester);
        await typeAndConfirm(tester, '   ');
        expect(find.text(t('coord_enter_invalid')), findsOneWidget);
        expect(form.lat.text, '45.5');
        expect(form.long.text, '22.25');
      });

      testWidgets('cancel leaves the position alone', (tester) async {
        await openDialog(tester);
        await tester.enterText(find.byType(TextField).last, '10 20');
        await tester.tap(find.text(t('cancel')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(form.lat.text, '45.5');
        expect(form.long.text, '22.25');
      });

      testWidgets('a page gone while the dialog was up is not written '
          'to', (tester) async {
        var showSection = true;
        late StateSetter rebuild;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  rebuild = setState;
                  return showSection ? section() : const SizedBox();
                },
              ),
            ),
          ),
        );
        await tester.tap(find.byTooltip(t('coord_enter_title')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, '10 20');

        // The section is torn down and its controllers disposed while the
        // dialog is still on screen, as when the page is popped from
        // underneath it.
        rebuild(() => showSection = false);
        await tester.pump();
        form.dispose();
        form = CavePlaceFormController();

        await tester.tap(find.text(t('ok')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    });
  });

  group('CavePlaceEntranceToggles', () {
    late List<bool> entrance;
    late List<bool> main;

    setUp(() {
      entrance = [];
      main = [];
    });

    Widget section() => CavePlaceEntranceToggles(
      form: form,
      onEntranceChanged: entrance.add,
      onMainEntranceChanged: main.add,
    );

    CheckboxListTile tile(WidgetTester tester, String key) =>
        tester.widget<CheckboxListTile>(
          find.ancestor(
            of: find.text(t(key)),
            matching: find.byType(CheckboxListTile),
          ),
        );

    testWidgets('main entrance is disabled while the place is not an '
        'entrance', (tester) async {
      await pump(tester, (_) => section());
      expect(tile(tester, 'is_main_cave_entrance').onChanged, isNull);

      await tester.tap(find.text(t('is_main_cave_entrance')));
      expect(main, isEmpty);

      await tester.tap(find.text(t('is_cave_entrance')));
      expect(entrance, [true]);
      expect(main, isEmpty);
    });

    testWidgets('the checkboxes reflect the form, and an entrance enables '
        'the main flag', (tester) async {
      form.setEntrance(true);
      await pump(tester, (_) => section());
      expect(tile(tester, 'is_cave_entrance').value, isTrue);
      expect(tile(tester, 'is_main_cave_entrance').value, isFalse);
      expect(tile(tester, 'is_main_cave_entrance').onChanged, isNotNull);

      await tester.tap(find.text(t('is_main_cave_entrance')));
      expect(main, [true]);

      // The toggles only report: the form changes when the page applies the
      // answer, after the confirmation dialogs.
      expect(form.isMainEntrance, isFalse);
    });

    testWidgets('unticking an entrance reports false', (tester) async {
      form
        ..setEntrance(true)
        ..setMainEntrance(true);
      await pump(tester, (_) => section());
      await tester.tap(find.text(t('is_cave_entrance')));
      expect(entrance, [false]);
    });
  });

  group('CavePlacePciSection', () {
    late int toggled;
    late int generated;

    setUp(() {
      toggled = 0;
      generated = 0;
    });

    Widget section({bool visible = true, bool editable = false}) =>
        CavePlacePciSection(
          visible: visible,
          form: form,
          editable: editable,
          onEditableToggled: () => toggled++,
          onAutoGenerate: () => generated++,
          rowKey: const ValueKey('pci-row'),
        );

    testWidgets('hidden when the QCRI mirrors it', (tester) async {
      await pump(tester, (_) => section(visible: false));
      expect(find.byKey(const ValueKey('pci-row')), findsNothing);
    });

    testWidgets('locked: the value shows but cannot be edited or '
        'generated', (tester) async {
      await pump(tester, (_) => section());
      expect(find.text('PCI-1'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);

      await tester.tap(find.byTooltip(t('auto_generate')), warnIfMissed: false);
      expect(generated, 0);

      await tester.tap(find.byTooltip(t('enable_qr_edit')));
      expect(toggled, 1);
    });

    testWidgets('unlocked: editing tints the field and generating '
        'reports', (tester) async {
      await pump(tester, (_) => section(editable: true));
      expect(find.byIcon(Icons.lock_open), findsOneWidget);
      expect(find.byTooltip(t('disable_qr_edit')), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'PCI-2');
      await tester.pump();
      expect(form.qrModified, isTrue);

      await tester.tap(find.byTooltip(t('auto_generate')));
      expect(generated, 1);
    });
  });

  group('CavePlaceQcriSection', () {
    late int toggled;
    late int generated;
    late int scans;

    setUp(() {
      toggled = 0;
      generated = 0;
      scans = 0;
    });

    Widget section({bool editable = false, CavePlace? place, Uuid? id}) =>
        CavePlaceQcriSection(
          form: form,
          editable: editable,
          onEditableToggled: () => toggled++,
          onAutoGenerate: () => generated++,
          onOpenScanner: () => scans++,
          onScanLongPressStart: () {},
          onScanLongPressEnd: () {},
          cavePlace: place,
          currentCavePlaceId: id,
        );

    testWidgets('a new place has no QR preview button', (tester) async {
      await pump(tester, (_) => section());
      expect(find.byTooltip(t('view_qr_code')), findsNothing);
      expect(find.text('QCRI-1'), findsOneWidget);
    });

    testWidgets('a stored place with a code offers the preview; clearing '
        'the code takes it away', (tester) async {
      await pump(
        tester,
        (_) =>
            section(editable: true, place: storedPlace, id: storedPlace.uuid),
      );
      expect(find.byTooltip(t('view_qr_code')), findsOneWidget);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();
      expect(find.byTooltip(t('view_qr_code')), findsNothing);
    });

    testWidgets('the buttons report; generating needs the unlock', (
      tester,
    ) async {
      await pump(tester, (_) => section());
      await tester.tap(find.byTooltip(t('auto_generate')), warnIfMissed: false);
      expect(generated, 0);
      await tester.tap(find.byTooltip(t('scan')));
      await tester.tap(find.byTooltip(t('enable_qr_edit')));
      expect((scans, toggled), (1, 1));

      await pump(tester, (_) => section(editable: true));
      await tester.tap(find.byTooltip(t('auto_generate')));
      expect(generated, 1);
      expect(find.byTooltip(t('disable_qr_edit')), findsOneWidget);
    });

    testWidgets('an edited code is tinted', (tester) async {
      await pump(tester, (_) => section(editable: true));
      await tester.enterText(find.byType(TextField), 'QCRI-9');
      await tester.pump();
      expect(form.qcriModified, isTrue);
    });
  });

  group('CavePlaceRasterMapsSection', () {
    RasterMap map(String title, String fileName) => RasterMap(
      uuid: Uuid.v7(),
      caveUuid: Uuid.v7(),
      title: title,
      mapType: 'plane view',
      fileName: fileName,
      orderIndex: 0,
    );

    Future<TabController> pumpSection(
      WidgetTester tester,
      List<RasterMap> maps, {
      int index = 0,
    }) async {
      late TabController controller;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _TabHost(
              length: maps.length,
              builder: (context, c) {
                controller = c;
                return CavePlaceRasterMapsSection(
                  rasterMaps: maps,
                  tabController: c,
                  currentTabIndex: c.index,
                  buildMapTab: (rm) => Center(child: Text('map ${rm.title}')),
                );
              },
            ),
          ),
        ),
      );
      if (index != 0) {
        controller.index = index;
        await tester.pump();
      }
      return controller;
    }

    testWidgets('no maps: nothing is drawn', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CavePlaceRasterMapsSection(
              rasterMaps: const [],
              tabController: null,
              currentTabIndex: 0,
              buildMapTab: (_) => const SizedBox(),
            ),
          ),
        ),
      );
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('${t('raster_maps')}:'), findsNothing);
    });

    testWidgets('a map without a title is named after its file, without '
        'the picture extension', (tester) async {
      await pumpSection(tester, [
        map('Invented survey', 'a.png'),
        map('', 'invented_sheet.jpeg'),
      ]);
      expect(find.text('Invented survey'), findsOneWidget);
      expect(find.text('invented_sheet'), findsOneWidget);
      expect(find.text('invented_sheet.jpeg'), findsNothing);
    });

    testWidgets('the arrows step through the tabs and are disabled at '
        'the ends', (tester) async {
      final controller = await pumpSection(tester, [
        map('One', '1.png'),
        map('Two', '2.png'),
      ]);
      IconButton arrow(IconData icon) =>
          tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));
      expect(arrow(Icons.arrow_left).onPressed, isNull);
      expect(find.text('map One'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_right));
      await tester.pumpAndSettle();
      expect(controller.index, 1);
      expect(find.text('map Two'), findsOneWidget);
      expect(arrow(Icons.arrow_right).onPressed, isNull);
      expect(arrow(Icons.arrow_left).onPressed, isNotNull);

      await tester.tap(find.byIcon(Icons.arrow_left));
      await tester.pumpAndSettle();
      expect(controller.index, 0);
    });
  });
}

/// Owns a [TabController] and rebuilds with it as the page does.
class _TabHost extends StatefulWidget {
  const _TabHost({required this.length, required this.builder});

  final int length;
  final Widget Function(BuildContext, TabController) builder;

  @override
  State<_TabHost> createState() => _TabHostState();
}

class _TabHostState extends State<_TabHost>
    with SingleTickerProviderStateMixin {
  late final TabController _controller = TabController(
    length: widget.length,
    vsync: this,
  )..addListener(() => setState(() {}));

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
