import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import 'pump_app.dart';

/// Drives a CSV import screen the way a person does: opens it from a host
/// page, picks a file, maps columns by header name and starts the import.
///
/// The picked file is read with real I/O, so each step alternates real waits
/// with frames; see [settleWithRealTime].
class CsvImportDriver {
  CsvImportDriver(this.tester, this.container, this.dir);

  final WidgetTester tester;
  final ProviderContainer container;

  /// A scratch folder the driver writes the invented CSV files into.
  final Directory dir;

  /// What the opened screen popped with; null while it is open or when it
  /// closed without a result.
  Object? popped;

  /// Opens the screen built by [screen] over a host page, with the toast
  /// host in place so messages can be read.
  Future<void> open(Widget Function() screen) async {
    await tester.runAsync(() => setAutoToursDisabled(true));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    popped = await Navigator.push<Object?>(
                      context,
                      MaterialPageRoute(builder: (_) => screen()),
                    );
                  },
                  child: const Text('Open importer'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open importer'));
    await settleWithRealTime(tester, rounds: 3);
  }

  /// Writes [content] to an invented CSV file and returns its path, for the
  /// test to hand to its fake file picker.
  String writeCsv(String content) {
    final file = File('${dir.path}/invented.csv')..writeAsStringSync(content);
    return file.path;
  }

  /// Taps the select-file button and lets the page read what was picked.
  Future<void> tapSelectFile() async {
    await tester.tap(find.text(LocServ.inst.t('csv_select_file')));
    await settleWithRealTime(tester);
  }

  /// Chooses [header] in the dropdown at [index] of the mapping rows.
  Future<void> map(int index, String header) async {
    final dropdown = find.byType(DropdownButtonFormField<int?>).at(index);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(header).last);
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> startImport() async {
    final button = find.text(LocServ.inst.t('csv_start_import'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settleWithRealTime(tester);
  }

  /// Taps the dialog button labelled with the i18n [key].
  Future<void> tapButton(String key) async {
    await tester.tap(find.text(LocServ.inst.t(key)));
    await settleWithRealTime(tester, rounds: 3);
    // A dialog still sliding away would answer a finder for its twin.
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// Lets a route slide away and the toasts that came with it appear.
  Future<void> leave() async {
    await settleWithRealTime(tester, rounds: 3);
    await tester.pump(const Duration(milliseconds: 500));
  }
}
