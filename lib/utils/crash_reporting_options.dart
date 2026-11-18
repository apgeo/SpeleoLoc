import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Configures the crash reporter for [dsn]; an empty one turns reporting off.
///
/// Printed lines are not kept as breadcrumbs. Every log line is printed, and
/// log lines embed user content — cave and place names, file paths — which
/// is why the logger forwards only structured errors and never the message.
/// The reporter replaces `debugPrint` even with no DSN, so its breadcrumbs
/// would carry those lines out with the next event once one is set.
void configureCrashReporting(
  SentryFlutterOptions options, {
  required String dsn,
}) {
  options.dsn = dsn;
  // Only capture events in release builds to avoid noise during development.
  options.environment = kReleaseMode ? 'production' : 'development';
  options.tracesSampleRate = kReleaseMode ? 0.2 : 0.0;
  options.enablePrintBreadcrumbs = false;
}
