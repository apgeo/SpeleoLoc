import 'package:speleoloc/utils/app_logger.dart';

/// Runs the start-up steps that must finish before the first screen, each as
/// soon as what it waits for is done.
///
/// - [loadStrings] reads only bundled assets, so it runs alongside all the
///   rest.
/// - [prepareFiles] puts the database files right and clears what an earlier
///   run left half-written. Nothing else touches files until it is done.
/// - Then [countStart] and [readLanguage] run together. The language read is
///   the first query, so it is the one that opens the database, which runs
///   on its own isolate.
/// - [applyLanguage] gets the saved language once the strings are loaded.
/// - [startServices] runs last: it may record changes and show strings.
///
/// When a step throws, the steps already running are left to finish before
/// [runStartupSequence] throws that same error, unwrapped. The start-up
/// failure screen then sees the original error, and no step is still
/// running behind it.
///
/// Each step's duration is logged at fine level, which only debug builds
/// print.
Future<void> runStartupSequence({
  required Future<void> Function() loadStrings,
  required Future<void> Function() prepareFiles,
  required Future<void> Function() countStart,
  required Future<String?> Function() readLanguage,
  required Future<void> Function(String language) applyLanguage,
  required Future<void> Function() startServices,
}) async {
  final total = Stopwatch()..start();
  String? language;
  await Future.wait<void>([
    _timed('strings', loadStrings),
    () async {
      await _timed('files', prepareFiles);
      await Future.wait<void>([
        _timed('start count', countStart),
        _timed('database open', () async => language = await readLanguage()),
      ]);
    }(),
  ]);
  final saved = language;
  if (saved != null && saved.isNotEmpty) {
    await _timed('language', () => applyLanguage(saved));
  }
  await _timed('services', startServices);
  _log.fine('ready in ${total.elapsedMilliseconds} ms');
}

final _log = AppLogger.of('Startup');

Future<T> _timed<T>(String step, Future<T> Function() run) async {
  final watch = Stopwatch()..start();
  try {
    return await run();
  } finally {
    _log.fine('$step took ${watch.elapsedMilliseconds} ms');
  }
}
