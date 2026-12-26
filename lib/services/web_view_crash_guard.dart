import 'dart:async';

import 'package:flutter/services.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Keeps the app alive when the process that draws a WebView dies — out of
/// memory, or through a fault of its own — and says which view was lost.
/// Without it Android ends the whole app.
abstract interface class WebViewCrashGuard {
  /// Guards the view with this identifier. To be called as soon as the view
  /// exists and again after every navigation delegate it is given, which
  /// drops the guard. Views share one process, so a single one left without
  /// the guard still ends the app. Never throws: a view that cannot be
  /// guarded works as it would without this.
  Future<void> install(int webViewIdentifier);

  /// The identifiers of guarded views as they are lost. Nothing may be asked
  /// of such a view again, and calls still waiting on it are never answered.
  Stream<int> get rendererGone;
}

class AndroidWebViewCrashGuard implements WebViewCrashGuard {
  AndroidWebViewCrashGuard() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'rendererGone') throw MissingPluginException();
      _gone.add(call.arguments as int);
    });
  }

  static const _channel = MethodChannel('speleoloc/webview_crash_guard');
  static final _log = AppLogger.of('AndroidWebViewCrashGuard');

  final _gone = StreamController<int>.broadcast();

  @override
  Stream<int> get rendererGone => _gone.stream;

  @override
  Future<void> install(int webViewIdentifier) async {
    try {
      final guarded = await _channel.invokeMethod<bool>(
        'install',
        webViewIdentifier,
      );
      if (guarded != true) _log.fine('a WebView is not guarded');
    } on PlatformException catch (e, st) {
      _log.warning('guarding a WebView failed', e, st);
    } on MissingPluginException catch (e, st) {
      _log.warning('guarding a WebView failed', e, st);
    }
  }
}

/// For platforms that need no guard: iOS keeps the app alive by itself and
/// reports the loss through the navigation delegate.
class NoWebViewCrashGuard implements WebViewCrashGuard {
  const NoWebViewCrashGuard();

  @override
  Future<void> install(int webViewIdentifier) async {}

  @override
  Stream<int> get rendererGone => const Stream.empty();
}
