import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:speleoloc/utils/crash_reporting_options.dart';

/// What the crash reporter is allowed to collect.
void main() {
  test('printed log lines do not travel as breadcrumbs', () {
    // Log lines embed cave and place names and file paths; the logger sends
    // only structured errors for that reason, and printing a line must not
    // send it after all.
    final options = SentryFlutterOptions();

    configureCrashReporting(options, dsn: 'https://invented@example.test/1');

    expect(options.enablePrintBreadcrumbs, isFalse);
    expect(options.dsn, 'https://invented@example.test/1');
  });
}
