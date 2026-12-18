import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/ruuvi_history_page.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_history_repository.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_history_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/app_exceptions.dart';

import '../support/fake_file_picker.dart';
import '../support/invented_ruuvi.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The stored on-tag history of one tag, with the storage and the Bluetooth
/// download standing behind fakes the test drives.
class _FakeHistory implements RuuviHistoryRepository {
  _FakeHistory(this.rows);

  List<RuuviSensorHistoryData> rows;
  Object? loadError;
  Object? clearError;
  int clears = 0;
  final _changes = StreamController<List<RuuviSensorHistoryData>>.broadcast();

  @override
  Stream<List<RuuviSensorHistoryData>> watchReadings(
    String macAddress, {
    DateTime? from,
    DateTime? to,
  }) async* {
    final error = loadError;
    if (error != null) throw error;
    yield rows;
    yield* _changes.stream;
  }

  @override
  Future<void> clearHistory(String macAddress) async {
    clears++;
    final error = clearError;
    if (error != null) throw error;
    rows = [];
    _changes.add(rows);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('unused');
}

class _FakeDownload implements RuuviHistoryService {
  /// Made on first use, inside the test's own zone.
  late final gate = Completer<RuuviDownloadResult>();
  List<RuuviDownloadProgress> progress = const [];
  final macs = <String>[];

  @override
  Future<RuuviDownloadResult> download(
    String macAddress, {
    void Function(RuuviDownloadProgress progress)? onProgress,
  }) {
    macs.add(macAddress);
    for (final p in progress) {
      onProgress?.call(p);
    }
    return gate.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('unused');
}

void main() {
  useLayoutHarness();

  late _FakeHistory history;
  late _FakeDownload download;
  late FakeFilePicker picker;
  late ProviderContainer container;
  late Directory scratch;
  late AppDatabase db;

  final nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  RuuviSensorHistoryData reading(
    int agoSeconds, {
    double? t = 7.5,
    double? h = 91,
    double? p = 905,
  }) => RuuviSensorHistoryData(
    macAddress: inventedRuuviMac,
    measuredAt: nowS - agoSeconds,
    temperatureC: t,
    humidityPct: h,
    pressureHpa: p,
  );

  setUp(() {
    history = _FakeHistory([]);
    download = _FakeDownload();
    picker = FakeFilePicker();
    FilePicker.platform = picker;
    scratch = Directory.systemTemp.createTempSync('ruuvi_history_test');
    // Start-up work outside the page, such as the tour switch, reads the
    // database; the history itself never does.
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        ruuviHistoryRepositoryProvider.overrideWithValue(history),
        ruuviHistoryServiceProvider.overrideWithValue(download),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreenWithToasts(
      tester,
      container,
      const RuuviHistoryPage(macAddress: inventedRuuviMac),
    );
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settleWithRealTime(tester, rounds: 3);
  }

  Future<void> tapTip(WidgetTester tester, String tip) async {
    await tester.tap(find.byTooltip(tip));
    await settleWithRealTime(tester, rounds: 3);
  }

  testWidgets('says so while nothing was downloaded yet', (tester) async {
    await open(tester);
    expect(find.textContaining('No stored history yet'), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);
    await drainToasts(tester);
  });

  testWidgets('draws the chart of recent readings and lists them newest '
      'first', (tester) async {
    history.rows = [
      reading(7200, t: 6.0),
      reading(3600, t: 7.0),
      reading(60, t: 8.0),
    ];
    await open(tester);
    expect(find.byType(LineChart), findsOneWidget);

    await tapTip(tester, 'List');
    expect(find.byType(LineChart), findsNothing);
    final subtitles = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.textContaining('°C'),
          ),
        )
        .map((t) => t.data)
        .toList();
    expect(subtitles, [
      '8.00 °C · 91.00 % · 905.00 hPa',
      '7.00 °C · 91.00 % · 905.00 hPa',
      '6.00 °C · 91.00 % · 905.00 hPa',
    ]);
    await drainToasts(tester);
  });

  testWidgets('a metric the tag never recorded says so instead of drawing', (
    tester,
  ) async {
    history.rows = [reading(60, p: null), reading(120, p: null)];
    await open(tester);
    await tapText(tester, 'hPa');
    expect(find.text('No values for this metric'), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);
    await drainToasts(tester);
  });

  testWidgets('a single reading still draws', (tester) async {
    history.rows = [reading(60)];
    await open(tester);
    expect(find.byType(LineChart), findsOneWidget);
    expect(tester.takeException(), isNull);
    await drainToasts(tester);
  });

  testWidgets('readings outside the range are counted, and All shows them', (
    tester,
  ) async {
    history.rows = [reading(30 * 86400), reading(31 * 86400)];
    await open(tester);
    expect(find.textContaining('No readings in this range'), findsOneWidget);
    expect(find.textContaining('2 stored in total'), findsOneWidget);

    await tapText(tester, '7 d');
    expect(find.textContaining('No readings in this range'), findsOneWidget);

    await tapText(tester, 'All');
    expect(find.textContaining('No readings in this range'), findsNothing);
    expect(find.byType(LineChart), findsOneWidget);
    await drainToasts(tester);
  });

  group('export', () {
    testWidgets('without readings warns and opens no dialog', (tester) async {
      await open(tester);
      await tapTip(tester, 'Export CSV');
      expect(picker.saved, isEmpty);
      // The same sentence is on screen as the empty state and as the toast.
      expect(find.textContaining('No stored history yet'), findsNWidgets(2));
      await drainToasts(tester);
    });

    testWidgets('writes every stored reading, not only the visible range', (
      tester,
    ) async {
      history.rows = [
        reading(30 * 86400, t: 1.5, h: null, p: null),
        reading(60, t: 2.5),
      ];
      picker.savePath = '${scratch.path}/out.csv';
      await open(tester);

      await tapTip(tester, 'Export CSV');
      // The desktop branch writes the file on the real event loop.
      final file = File(picker.savePath!);
      for (var i = 0; i < 30 && !file.existsSync(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pump();

      expect(picker.saved, hasLength(1));
      expect(picker.saved.single.fileName, matches(r'^ruuvi_AABBCC001122_'));
      final lines = const LineSplitter()
          .convert(utf8.decode(picker.saved.single.bytes!))
          .toList();
      expect(
        lines.first,
        'timestamp_utc,temperature_c,humidity_pct,'
        'pressure_hpa',
      );
      expect(lines, hasLength(3));
      expect(lines[1], endsWith(',1.5,,'));
      expect(lines[2], endsWith(',2.5,91.0,905.0'));
      expect(find.textContaining('History exported (2 rows)'), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('a cancelled save dialog says nothing', (tester) async {
      history.rows = [reading(60)];
      picker.savePath = null;
      await open(tester);
      await tapTip(tester, 'Export CSV');
      expect(picker.saved, hasLength(1));
      expect(find.textContaining('History exported'), findsNothing);
      await drainToasts(tester);
    });
  });

  group('clear', () {
    testWidgets('asks first, and No keeps the readings', (tester) async {
      history.rows = [reading(60)];
      await open(tester);
      await tapTip(tester, 'Clear stored history');
      expect(
        find.textContaining('Delete all locally stored history'),
        findsOneWidget,
      );
      await tapText(tester, 'Cancel');
      expect(history.clears, 0);
      expect(find.byType(LineChart), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('Yes empties the screen', (tester) async {
      history.rows = [reading(60)];
      await open(tester);
      await tapTip(tester, 'Clear stored history');
      await tapText(tester, 'Yes');
      expect(history.clears, 1);
      expect(find.textContaining('No stored history yet'), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('a failure is reported without its cause', (tester) async {
      history.rows = [reading(60)];
      history.clearError = const DbException('disk exploded 42');
      await open(tester);
      await tapTip(tester, 'Clear stored history');
      await tapText(tester, 'Yes');
      expect(find.textContaining('disk exploded'), findsNothing);
      expect(find.byType(LineChart), findsOneWidget);
      await drainToasts(tester);
    });
  });

  testWidgets('a history that cannot be read says so without the cause', (
    tester,
  ) async {
    history.loadError = StateError('table gone 42');
    await open(tester);
    expect(find.textContaining('table gone'), findsNothing);
    expect(find.textContaining('Could not load the history'), findsOneWidget);
    await drainToasts(tester);
  });

  group('download', () {
    testWidgets('shows progress, blocks a second start and reports the count', (
      tester,
    ) async {
      download.progress = const [
        RuuviDownloadProgress(RuuviDownloadPhase.downloading, 42),
      ];
      await open(tester);
      await tapTip(tester, 'Download from tag');
      expect(download.macs, [inventedRuuviMac]);
      expect(find.text('Downloading… 42 samples'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final button = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.download),
      );
      expect(button.onPressed, isNull);

      download.gate.complete(const RuuviDownloadResult(timestampsStored: 17));
      await settleWithRealTime(tester, rounds: 3);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('History downloaded: 17 new'), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('a failure is reported without its cause and ends the busy '
        'state', (tester) async {
      await open(tester);
      await tapTip(tester, 'Download from tag');
      expect(download.macs, hasLength(1));
      download.gate.completeError(const IoException('tag secret 42 not seen'));
      await settleWithRealTime(tester, rounds: 3);
      expect(find.textContaining('secret 42'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final button = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.download),
      );
      expect(button.onPressed, isNotNull);
      await drainToasts(tester);
    });

    testWidgets('leaving while the permission and location checks are still '
        'answering throws nothing', (tester) async {
      // The page is taken down after a different number of microtask turns on
      // each round, so one of them lands between the location check and the
      // state change that follows it, whatever the checks' own depth.
      for (var turns = 0; turns < 25; turns++) {
        final show = ValueNotifier<bool>(true);
        await pumpScreenWithToasts(
          tester,
          container,
          ValueListenableBuilder<bool>(
            valueListenable: show,
            builder: (_, visible, __) => visible
                ? const RuuviHistoryPage(macAddress: inventedRuuviMac)
                : const SizedBox(),
          ),
        );
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.download))
            .onPressed!();
        void leaveAfter(int remaining) {
          if (remaining > 0) {
            scheduleMicrotask(() => leaveAfter(remaining - 1));
            return;
          }
          show.value = false;
          tester.binding.drawFrame();
        }

        leaveAfter(turns);
        await settleWithRealTime(tester, rounds: 2);
        expect(tester.takeException(), isNull, reason: 'after $turns turns');
        show.dispose();
      }
    });

    testWidgets('leaving mid-download and finishing later throws nothing', (
      tester,
    ) async {
      download.progress = const [
        RuuviDownloadProgress(RuuviDownloadPhase.connecting, 0),
      ];
      await open(tester);
      await tapTip(tester, 'Download from tag');
      await tester.pumpWidget(const SizedBox());
      download.gate.complete(const RuuviDownloadResult(timestampsStored: 1));
      await settleWithRealTime(tester, rounds: 2);
      expect(tester.takeException(), isNull);
    });
  });
}
