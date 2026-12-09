import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/app_bootstrap.dart';
import 'package:speleoloc/screens/startup/startup_failure_app.dart';
import 'package:speleoloc/services/startup/startup_recovery.dart';
import 'package:speleoloc/services/startup/startup_sequence.dart';

/// Start-up runs the steps that wait on nothing together, keeps every
/// ordering the others need, and any step's failure still reaches the
/// start-up failure screen. Every step is a fake held open by the test.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Steps steps;

  setUp(() => steps = _Steps());

  test('the strings load while the files are prepared, and the start count '
      'runs while the database opens', () async {
    final done = steps.run();
    await pumpEventQueue();

    expect(steps.started, containsAll(['strings', 'files']));
    expect(steps.started, isNot(contains('start count')));
    expect(steps.started, isNot(contains('database open')));

    steps.finish('files');
    await pumpEventQueue();
    // Both are under way before either has finished.
    expect(steps.started, containsAll(['start count', 'database open']));
    expect(steps.finished, isNot(contains('start count')));
    expect(steps.finished, isNot(contains('database open')));
    expect(steps.finished, isNot(contains('strings')));

    steps.finish('start count');
    steps.finish('database open', 'ro');
    await pumpEventQueue();
    // The saved language waits for the strings.
    expect(steps.applied, isEmpty);
    expect(steps.started, isNot(contains('services')));

    steps.finish('strings');
    await pumpEventQueue();
    expect(steps.started, contains('language'));
    expect(steps.started, isNot(contains('services')));

    steps.finish('language');
    await pumpEventQueue();
    expect(steps.applied, ['ro']);
    expect(steps.started, contains('services'));

    steps.finish('services');
    await done;
    expect(steps.finished, contains('services'));
  });

  test('the services wait for the start count too', () async {
    final done = steps.run();
    steps
      ..finish('strings')
      ..finish('files');
    await pumpEventQueue();
    steps.finish('database open', null);
    await pumpEventQueue();
    expect(steps.started, isNot(contains('services')));

    steps.finish('start count');
    await pumpEventQueue();
    expect(steps.applied, isEmpty, reason: 'no saved language');
    expect(steps.started, contains('services'));
    steps.finish('services');
    await done;
  });

  test('with fake delays, start-up takes the longest path, not the sum', () {
    // Not a measurement of the device: it shows the overlap in time.
    const step = Duration(milliseconds: 100);
    Future<void> slow() => Future<void>.delayed(step);
    final watch = Stopwatch()..start();
    return runStartupSequence(
      loadStrings: slow,
      prepareFiles: slow,
      countStart: slow,
      readLanguage: () async {
        await slow();
        return null;
      },
      applyLanguage: (_) async {},
      startServices: slow,
    ).then((_) {
      // files, then count with database, then services: three steps of
      // five, where one after another would take all five.
      expect(watch.elapsed, lessThan(step * 5));
      expect(watch.elapsed, greaterThanOrEqualTo(step * 3));
    });
  });

  group('a failure in any step reaches the failure screen', () {
    for (final failing in _Steps.names) {
      test(failing, () async {
        final error = StateError('invented: $failing failed');
        final shown = <Widget>[];
        steps.failing = {failing: error};

        final booted = startApp(
          start: steps.run,
          prepareRetry: () async {},
          app: () => const Text('the real app'),
          recovery: const _NoRecovery(),
          run: shown.add,
        );
        await steps.finishAllAsTheyStart();
        await booted;

        expect(shown.single, isA<StartupFailureApp>());
        // Unwrapped, so the screen can tell what kind of failure it was.
        expect((shown.single as StartupFailureApp).error, same(error));
        // The steps already running were let finish first.
        expect(steps.started.difference(steps.finished), isEmpty);
        if (failing != 'services') {
          expect(steps.started, isNot(contains('services')));
        }
      });
    }
  });

  test('two steps failing together leave no error unhandled', () async {
    final strings = StateError('invented: strings failed');
    steps.failing = {
      'strings': strings,
      'files': StateError('invented: files failed'),
    };
    final run = steps.run();
    steps.finish('strings');
    await pumpEventQueue();
    steps.finish('files');

    // An error left unhandled would fail this test from its zone.
    await expectLater(run, throwsA(same(strings)));
  });
}

/// The six steps, each held open until the test finishes it, failing with
/// the error [failing] names for it.
class _Steps {
  static const names = [
    'strings',
    'files',
    'start count',
    'database open',
    'language',
    'services',
  ];

  final Set<String> started = {};
  final Set<String> finished = {};
  final List<String> applied = [];
  Map<String, Object> failing = const {};
  final Map<String, Completer<String?>> _open = {};

  Future<void> run() => runStartupSequence(
    loadStrings: () => _step('strings'),
    prepareFiles: () => _step('files'),
    countStart: () => _step('start count'),
    readLanguage: () => _step('database open'),
    applyLanguage: (language) async {
      await _step('language');
      applied.add(language);
    },
    startServices: () => _step('services'),
  );

  Future<String?> _step(String name) async {
    started.add(name);
    final value = await (_open[name] = Completer<String?>()).future;
    finished.add(name);
    final error = failing[name];
    if (error != null) throw error;
    return value;
  }

  void finish(String name, [String? value]) => _open[name]!.complete(value);

  /// Lets every step finish as soon as it starts, the saved language being
  /// one, until nothing more starts.
  Future<void> finishAllAsTheyStart() async {
    for (;;) {
      await pumpEventQueue();
      final waiting = [
        for (final MapEntry(key: name, value: open) in _open.entries)
          if (!open.isCompleted) name,
      ];
      if (waiting.isEmpty) return;
      for (final name in waiting) {
        finish(name, name == 'database open' ? 'en' : null);
      }
    }
  }
}

class _NoRecovery implements StartupRecovery {
  const _NoRecovery();

  @override
  Future<String?> exportDatabase() async => null;

  @override
  Future<void> resetAppData() async {}
}
