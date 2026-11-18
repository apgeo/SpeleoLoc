import 'dart:async';

import 'package:flutter/widgets.dart';

/// Decides, while the scanner is still open, what a code that was read or
/// typed means. [scannerContext] lies under the scanner's route, so a
/// question asked from here appears over the camera instead of after it.
typedef ScanCodeHandler =
    Future<ScanVerdict> Function(BuildContext scannerContext, String code);

/// What the scanner does with a code once its handler has looked at it.
sealed class ScanVerdict {
  const ScanVerdict();

  /// The code is the caller's to act on: the scanner closes and hands it
  /// over.
  const factory ScanVerdict.done() = ScanDone;

  /// The code led nowhere. The scanner stays open with the camera running
  /// and shows [message] until the caver asks to try again, so a muddy label
  /// costs one tap instead of reopening the scanner.
  const factory ScanVerdict.retry(String message, {ScanVerdictAction? action}) =
      ScanRetry;

  /// The code was used and the scanner waits for the next one, showing
  /// [message] briefly over the camera.
  const factory ScanVerdict.logged(String message) = ScanLogged;
}

class ScanDone extends ScanVerdict {
  const ScanDone();
}

class ScanRetry extends ScanVerdict {
  const ScanRetry(this.message, {this.action});

  final String message;

  /// A fix offered next to Retry, such as resuming a paused trip; reading
  /// starts again once it has run.
  final ScanVerdictAction? action;
}

class ScanLogged extends ScanVerdict {
  const ScanLogged(this.message);

  final String message;
}

class ScanVerdictAction {
  const ScanVerdictAction({required this.label, required this.onPressed});

  final String label;
  final FutureOr<void> Function() onPressed;
}
