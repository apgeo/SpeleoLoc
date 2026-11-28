import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/deep_link_parser.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/untrusted_text.dart';
import 'package:speleoloc/widgets/qr_code_lookup_handler.dart';

/// Handles deep links in the "sp://<dl_input>" format; [DeepLinkParser] says
/// what is accepted.
///
/// Matches dl_input against place_qr_code_identifier in all caves.
/// If multiple matches, uses the last open cave (stored in settings).
///
/// One instance per app, built by its provider: the platform channel has a
/// single handler, so a second instance would take the links from the first.
class DeepLinkHandler {
  /// [lookupHandler] is asked for on every link rather than once, because
  /// the handler it returns is rebuilt when the database is swapped.
  DeepLinkHandler(QrCodeLookupHandler Function() lookupHandler)
    : _resolve = ((context, code) =>
          _resolveAndNavigate(lookupHandler(), context, code));

  @visibleForTesting
  DeepLinkHandler.withResolver(Future<void> Function(BuildContext, String) r)
    : _resolve = r;

  final Future<void> Function(BuildContext, String) _resolve;

  GlobalKey<NavigatorState>? _navigatorKey;
  static const _channel = MethodChannel('speleoloc/deep_link');
  static final _log = AppLogger.of('DeepLinkHandler');
  StreamSubscription? _linkSub;

  void init(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey = navigatorKey;
    // Listen for incoming deep links via platform channel
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink') {
        await handleUri(call.arguments);
      }
    });
  }

  /// Handles the link that started the app, if any. The platform keeps it
  /// until asked because a message pushed while the app starts has no
  /// listener yet. Call once the navigator exists.
  Future<void> handleInitialLink() async {
    // Read untyped: a typed call casts the reply, and anything but a string
    // would throw outside the exceptions handled here.
    final Object? link;
    try {
      link = await _channel.invokeMethod<Object?>('getInitialLink');
    } on MissingPluginException {
      // Platforms without a native side for this channel have no launch link.
      return;
    } on PlatformException {
      return;
    }
    if (link == null) return;
    await handleUri(link);
  }

  void dispose() {
    _linkSub?.cancel();
  }

  /// Process a deep link as the platform handed it over.
  ///
  /// [uri] is whatever arrived on the channel, so it is not assumed to be a
  /// string. Nothing it holds throws out of here: a refused link is logged,
  /// and a lookup that fails is logged and shows nothing.
  Future<void> handleUri(Object? uri) async {
    final parsed = DeepLinkParser.parse(uri);
    final code = parsed.code;
    final context = _navigatorKey?.currentContext;
    if (code == null) {
      _refuse(context, uri, parsed.rejection!);
      return;
    }
    if (context == null) return;

    try {
      await _resolve(context, code);
    } catch (e, st) {
      _log.warning('Deep link lookup failed', e, st);
    }
  }

  // The payload stays out of the log: it can name a cave place, and warnings
  // leave the device. Info level keeps a fuzzing crawler from flooding crash
  // reporting.
  void _refuse(BuildContext? context, Object? uri, DeepLinkRejection reason) {
    final shape = uri is String ? '${uri.length} chars' : '${uri.runtimeType}';
    _log.info('Deep link ignored: ${reason.name} ($shape)');
    switch (reason) {
      case DeepLinkRejection.notText:
      case DeepLinkRejection.empty:
        return;
      case DeepLinkRejection.tooLong:
      case DeepLinkRejection.controlCharacter:
        if (context == null || !context.mounted) return;
        _showWarning(
          context,
          '${LocServ.inst.t('invalid_qr_code')}: '
          '"${UntrustedText.forDisplay(uri as String)}"',
        );
    }
  }

  /// Resolve [code] against place_code_identifier / qr_code_resource_identifier
  /// and navigate via the unified [QrCodeLookupHandler].
  ///
  /// Ambiguity policy is read from [deepLinkAmbiguityPolicyKey] settings.
  static Future<void> _resolveAndNavigate(
    QrCodeLookupHandler lookups,
    BuildContext context,
    String code,
  ) async {
    final policy = await loadQrAmbiguityPolicy(QrLookupSource.deepLink);
    if (!context.mounted) return;

    await lookups.handleScannedCode(
      context,
      code,
      ambiguityPolicy: policy,
      // Deep-link prefix has already been stripped in handleUri; skipping
      // the handler's own preprocessing avoids re-parsing the URL.
      preprocessPayload: false,
    );
  }

  /// Save the last opened cave ID to configurations.
  static Future<void> saveLastOpenCave(Uuid caveUuid) async {
    await configurationRepository.writeString(
      lastOpenCaveKey,
      caveUuid.toString(),
    );
  }

  void _showWarning(BuildContext context, String message) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(
          Icons.warning_amber_rounded,
          color: Colors.orange,
          size: 48,
        ),
        title: Text(LocServ.inst.t('deep_link_warning')),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(LocServ.inst.t('ok')),
          ),
        ],
      ),
    );
  }
}
