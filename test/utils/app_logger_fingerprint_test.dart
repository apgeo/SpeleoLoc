import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// How a logged warning or error is grouped once it reaches the crash
/// reporter.
void main() {
  test('a warning with no error is grouped by where it was logged', () {
    final record = LogRecord(Level.WARNING, 'invented message', 'Invented');

    expect(AppLogger.sentryFingerprintOf(record), ['Invented', 'WARNING']);
  });

  test('a real error keeps its own grouping', () {
    // Grouped by logger and level, every distinct failure one class reports
    // would fold into a single issue.
    final record = LogRecord(
      Level.SEVERE,
      'invented message',
      'Invented',
      StateError('invented'),
    );

    expect(AppLogger.sentryFingerprintOf(record), isNull);
  });
}
