import 'dart:convert';
import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/services/cave_model/model_viewer_command.dart';
import 'package:speleoloc/services/cave_model/model_viewer_engine.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';
import 'package:speleoloc/services/cave_model/model_viewer_settings.dart';
import 'package:speleoloc/services/web_view_crash_guard.dart';
import 'package:speleoloc/state/model_viewer_settings_notifier.dart';
import 'package:speleoloc/widgets/model_viewer/caveview_web_view.dart';
import 'package:speleoloc/widgets/model_viewer/model_viewer_controller.dart';

import 'support/cave_model_fixtures.dart';

/// The 3D viewer on a device: WebView, loopback server and vendored CaveView
/// together, which no host test can run. Android or iOS only.
///
/// `--dart-define=CAVE_MODEL_PATH=<file on the device>` also opens a model
/// supplied by hand. Of that one only counts and timings are printed, so a
/// real survey can be checked without its contents leaving the device.
const _extraModel = String.fromEnvironment('CAVE_MODEL_PATH');

/// `--dart-define=CAVE_MODEL_HOLD_SECONDS=<n>` keeps the drawn fixture on
/// screen that long, for a look at the device.
const _holdSeconds = int.fromEnvironment('CAVE_MODEL_HOLD_SECONDS');

/// Where the second viewer's compact strip puts "open the full viewer" on a
/// phone, in logical pixels from the model's top right corner: the last
/// control but one, before the switch to the slim toolbar. Its middle is at
/// about 60 where the WebView reports a mouse (the emulator) and 79 where it
/// reports a finger; this lies within the control in both.
const _openFullFromRight = 67.0;
const _stripMiddle = 33.0;

/// The viewer settings as the test sets them, never read from or written to
/// the device's database.
class _FixedSettings extends ModelViewerSettingsNotifier {
  _FixedSettings(this._settings);

  final ModelViewerSettings _settings;

  @override
  Future<ModelViewerSettings> build() async => _settings;
}

class _Seen {
  ModelViewerController? controller;
  final events = <ModelViewerEvent>[];

  /// Each page built, by its file name: the full viewer is a second page on
  /// a screen of its own.
  final pages = <String, _Seen>{};

  T? first<T extends ModelViewerEvent>() => events.whereType<T>().firstOrNull;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<File> fixture(String name, String base64) async {
    final dir = await Directory.systemTemp.createTemp('cave_model');
    return File('${dir.path}/$name')..writeAsBytesSync(base64Decode(base64));
  }

  Future<_Seen> open(
    WidgetTester tester,
    File file, {
    ModelViewerEngine engine = ModelViewerEngine.caveview,
  }) async {
    final seen = _Seen();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          modelViewerSettingsProvider.overrideWith(
            () => _FixedSettings(ModelViewerSettings(defaultEngine: engine)),
          ),
          modelViewerBuilderProvider.overrideWithValue(({
            required pageUri,
            required controller,
            required onEvent,
          }) {
            seen.controller = controller;
            final page = seen.pages.putIfAbsent(
              pageUri.pathSegments.last,
              _Seen.new,
            )..controller = controller;
            return CaveViewWebView(
              pageUri: pageUri,
              controller: controller,
              crashGuard: const NoWebViewCrashGuard(),
              onEvent: (event) {
                seen.events.add(event);
                page.events.add(event);
                onEvent(event);
              },
            );
          }),
        ],
        child: MaterialApp(
          home: CaveModelViewerPage(file: file, title: 'model'),
        ),
      ),
    );
    return seen;
  }

  Future<bool> waitUntil(
    WidgetTester tester,
    bool Function() done, {
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final until = DateTime.now().add(timeout);
    while (!done()) {
      if (DateTime.now().isAfter(until)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await tester.pump();
    }
    return true;
  }

  bool settled(_Seen seen) =>
      seen.first<ModelViewerLoaded>() != null ||
      seen.events.any((e) => e is ModelViewerFailed && e.code == 'load');

  testWidgets('draws a .lox, and a tap on a station comes back as it', (
    tester,
  ) async {
    final file = await fixture('test_cave.lox', testCaveLoxBase64);
    final started = DateTime.now();
    final seen = await open(tester, file);
    expect(await waitUntil(tester, () => settled(seen)), isTrue);
    final loaded = seen.first<ModelViewerLoaded>();
    expect(loaded?.stations, 11);
    if (_holdSeconds > 0) {
      debugPrint('holding the drawn fixture for $_holdSeconds s');
      await Future<void>.delayed(const Duration(seconds: _holdSeconds));
    }
    debugPrint(
      'lox fixture: drawn in ${DateTime.now().difference(started).inMilliseconds} ms',
    );

    await seen.controller!.send(
      const FocusModelStation('test_cave.main.3', spanMetres: 20),
    );
    // The viewer moves the camera over a number of frames, not a time, and
    // says nothing when it arrives: an emulator that draws a few frames a
    // second is still on its way after several seconds, and a tap then meets
    // empty space. It does not stop the move, so tap until one lands.
    final giveUp = DateTime.now().add(const Duration(seconds: 60));
    var tapped = false;
    while (!tapped && DateTime.now().isBefore(giveUp)) {
      await Future<void>.delayed(const Duration(seconds: 3));
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(CaveViewWebView)));
      tapped = await waitUntil(
        tester,
        () => seen.first<ModelViewerStationTapped>() != null,
        timeout: const Duration(seconds: 3),
      );
    }
    expect(tapped, isTrue);
    expect(seen.first<ModelViewerStationTapped>()!.station, 'test_cave.main.3');
    await tester.pumpAndSettle();
    expect(find.text('test_cave.main.3'), findsOneWidget);
  });

  testWidgets('draws a .3d', (tester) async {
    final file = await fixture('test_cave.3d', testCave3dBase64);
    final seen = await open(tester, file);
    expect(await waitUntil(tester, () => settled(seen)), isTrue);
    expect(seen.first<ModelViewerLoaded>()?.stations, 10);
  });

  testWidgets(
    'the second viewer draws a .lox and answers under its page policy',
    (tester) async {
      final file = await fixture('test_cave.lox', testCaveLoxBase64);
      final started = DateTime.now();
      final seen = await open(
        tester,
        file,
        engine: ModelViewerEngine.lochviewer,
      );
      expect(await waitUntil(tester, () => settled(seen)), isTrue);
      final ready = seen.first<ModelViewerReady>();
      expect(ready?.engine, 'dankez');
      expect(ready?.capabilities, isNotNull);
      expect(seen.first<ModelViewerLoaded>()?.stations, 11);
      debugPrint(
        'second viewer ${ready?.engineVersion}: drawn in '
        '${DateTime.now().difference(started).inMilliseconds} ms; carries out '
        '${ready?.capabilities}',
      );
      if (_holdSeconds > 0) {
        await Future<void>.delayed(const Duration(seconds: _holdSeconds));
      }

      // A command reaches the page through the WebView's own channel, which
      // the page's script policy must not block: it is either carried out or
      // refused by name.
      await seen.controller!.send(const SetModelView(ModelView.plan));
      expect(
        await waitUntil(
          tester,
          () =>
              ready!.capabilities!.contains(SetModelView.kind) ||
              seen.events.any(
                (e) =>
                    e is ModelViewerFailed &&
                    e.code == 'unsupported' &&
                    e.message == SetModelView.kind,
              ),
          timeout: const Duration(seconds: 10),
        ),
        isTrue,
      );
      // A question the page answers comes back over the same channel.
      if (ready!.capabilities!.contains(ListModelStations.kind)) {
        await seen.controller!.send(const ListModelStations());
        expect(
          await waitUntil(
            tester,
            () => seen.events.any(
              (e) => e is ModelStationList && e.names.length == 11,
            ),
            timeout: const Duration(seconds: 10),
          ),
          isTrue,
        );
      }
      expect(
        seen.events.whereType<ModelViewerFailed>().where(
          (e) => e.code != 'unsupported',
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'the second viewer opens its whole interface where the caver was',
    (tester) async {
      final file = await fixture('test_cave.lox', testCaveLoxBase64);
      final seen = await open(
        tester,
        file,
        engine: ModelViewerEngine.lochviewer,
      );
      expect(await waitUntil(tester, () => settled(seen)), isTrue);
      final compact = seen.pages['index.html']!;
      await compact.controller!.send(
        const HighlightModelStation('test_cave.main.3'),
      );
      await compact.controller!.send(const SetModelView(ModelView.east));
      await Future<void>.delayed(const Duration(seconds: 2));
      await tester.pump();

      // The strip's "Open the full viewer", at the top right of the model.
      final model = tester.getRect(find.byType(CaveViewWebView));
      await tester.tapAt(
        Offset(model.right - _openFullFromRight, model.top + _stripMiddle),
      );
      expect(
        await waitUntil(
          tester,
          () => seen.first<ModelViewerOpenFull>() != null,
          timeout: const Duration(seconds: 10),
        ),
        isTrue,
      );
      expect(
        seen.first<ModelViewerOpenFull>()!.state['mark'],
        'test_cave.main.3',
      );

      // Its own screen, which continues from there and then reports the
      // model drawn.
      expect(
        await waitUntil(
          tester,
          () => seen.pages['full.html']?.first<ModelViewerLoaded>() != null,
        ),
        isTrue,
      );
      final full = seen.pages['full.html']!;
      expect(
        full.first<ModelViewerReady>()?.capabilities,
        contains(ResumeModelView.kind),
      );
      expect(full.first<ModelViewerLoaded>()?.stations, 11);
      if (_holdSeconds > 0) {
        await Future<void>.delayed(const Duration(seconds: _holdSeconds));
      }

      // A station pressed there opens the app's sheet, as on the compact
      // screen.
      await full.controller!.send(
        const FocusModelStation('test_cave.main.3', spanMetres: 20),
      );
      await Future<void>.delayed(const Duration(seconds: 3));
      await tester.pump();
      // The full interface's toolbar takes the top of the page, so the view
      // the station is centred in lies lower than the page's middle.
      final centre = tester.getCenter(find.byType(CaveViewWebView).last);
      for (var dy = 0.0; dy <= 64; dy += 8) {
        await tester.tapAt(centre + Offset(0, dy));
        if (await waitUntil(
          tester,
          () => full.first<ModelViewerStationTapped>() != null,
          timeout: const Duration(seconds: 2),
        )) {
          break;
        }
      }
      expect(full.first<ModelViewerStationTapped>(), isNotNull);
      await tester.pumpAndSettle();
      expect(find.text('test_cave.main.3'), findsOneWidget);
      expect(
        seen.events.whereType<ModelViewerFailed>().where(
          (e) => e.code != 'unsupported',
        ),
        isEmpty,
      );
    },
  );

  // A place is mapped to a station by its name, whichever viewer it was
  // mapped in, and SilexGIS stores the same names: both viewers must offer
  // exactly the same stations.
  for (final (name, base64) in [
    ('test_cave.lox', testCaveLoxBase64),
    ('test_cave.3d', testCave3dBase64),
  ]) {
    testWidgets('both viewers name the same stations in $name', (tester) async {
      final file = await fixture(name, base64);
      final names = <ModelViewerEngine, Set<String>>{};
      for (final engine in ModelViewerEngine.values) {
        final seen = await open(tester, file, engine: engine);
        expect(await waitUntil(tester, () => settled(seen)), isTrue);
        expect(seen.first<ModelViewerLoaded>(), isNotNull, reason: '$engine');
        await seen.controller!.send(const ListModelStations());
        expect(
          await waitUntil(
            tester,
            () => seen.first<ModelStationList>() != null,
            timeout: const Duration(seconds: 10),
          ),
          isTrue,
          reason: '$engine',
        );
        names[engine] = seen.first<ModelStationList>()!.names.toSet();
        await tester.pumpWidget(const SizedBox());
      }
      expect(names[ModelViewerEngine.lochviewer], isNotEmpty);
      expect(
        names[ModelViewerEngine.lochviewer],
        names[ModelViewerEngine.caveview],
      );
    });
  }

  testWidgets('draws a model supplied by hand', (tester) async {
    // `flutter test` installs the app only for the run, so the file can only
    // be copied into the app's storage once the run has started.
    final supplied = File(_extraModel);
    if (!supplied.existsSync()) {
      debugPrint('waiting for the supplied model');
      final until = DateTime.now().add(const Duration(minutes: 2));
      while (!supplied.existsSync() && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      // The copy may still be writing.
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    final started = DateTime.now();
    final seen = await open(tester, supplied);
    final done = await waitUntil(
      tester,
      () => settled(seen),
      timeout: const Duration(minutes: 3),
    );
    final ms = DateTime.now().difference(started).inMilliseconds;
    final loaded = seen.first<ModelViewerLoaded>();
    final failures = seen.events.whereType<ModelViewerFailed>().length;
    debugPrint(
      'supplied model: ${loaded != null
          ? 'drawn, ${loaded.stations} stations'
          : done
          ? 'not drawn'
          : 'no answer'}'
      ' after $ms ms; failures reported: $failures',
    );
    expect(loaded?.stations, greaterThan(0));
  }, skip: _extraModel.isEmpty);
}
