import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:speleoloc/screens/scanner/scan_logged_banner.dart';
import 'package:speleoloc/screens/scanner/scan_retry_panel.dart';
import 'package:speleoloc/screens/scanner/scan_verdict.dart';
import 'package:speleoloc/screens/scanner/scanner_camera_failure.dart';
import 'package:speleoloc/screens/scanner/scanner_torch_toggle.dart';
import 'package:speleoloc/services/qr_scan_service.dart';
import 'package:speleoloc/services/scanner_torch_memory.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/untrusted_text.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/manual_qr_code_dialog.dart';
import 'package:speleoloc/widgets/product_tour.dart';

class ScannerPage extends StatefulWidget {
  const ScannerPage({
    super.key,
    required this.onScan,
    this.onCode,
    this.title,
    this.hint,
    this.torchMemory,
    this.clock = const SystemClock(),
  });

  /// Called with the processed payload (deep link prefix stripped, etc.)
  /// of the code the page closes on.
  final void Function(String) onScan;

  /// Looks at each code before the page closes. Without it the first code
  /// read closes the page; with it the page stays open for as long as the
  /// verdicts say so, and offers Type code, which goes through the same
  /// handler.
  final ScanCodeHandler? onCode;

  /// App bar title; "Scan QR" when null.
  final String? title;

  /// A line shown over the camera for as long as the page is open.
  final String? hint;

  /// Where the torch's last state is kept. Without it the torch starts off.
  final ScannerTorchMemory? torchMemory;

  /// Times how long a logged label has been out of view.
  final Clock clock;

  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage>
    with AppBarMenuMixin<ScannerPage>, ProductTourMixin<ScannerPage> {
  static final _log = AppLogger.of('ScannerPage');

  /// How long a logged point's confirmation stays over the camera.
  static const _loggedBannerTime = Duration(seconds: 2);

  /// How long a logged label must be out of view before it can log again.
  static const _relogAfter = Duration(seconds: 8);

  @override
  String get tourId => 'scanner';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'camera',
      titleLocKey: 'tour_scanner_camera_title',
      bodyLocKey: 'tour_scanner_camera_body',
    ),
    const TourStepDef(
      keyId: 'torch',
      titleLocKey: 'tour_scanner_torch_title',
      bodyLocKey: 'tour_scanner_torch_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_scanner_menu_title',
      bodyLocKey: 'tour_scanner_menu_body',
    ),
  ];

  /// Created once the torch's remembered state is known, because the
  /// library takes it only at start.
  MobileScannerController? _controller;
  QrScanConfig _scanConfig = const QrScanConfig();

  /// Frames already being analysed when the camera is stopped still report a
  /// detection; only the first one may hand over a code and close the page.
  bool _handled = false;

  /// A code is with [ScannerPage.onCode]; the camera keeps running but
  /// reads nothing meanwhile.
  bool _busy = false;

  /// The Type code dialog is open, and the camera reads nothing either.
  bool _typing = false;

  /// The verdict on screen until Retry; reading is paused while it shows.
  ScanRetry? _retry;

  String? _loggedMessage;
  Timer? _loggedTimer;

  /// When each logged label was last seen. Labels still in view after
  /// they were logged — two side by side among them, which the camera reads
  /// in turn — must not log more points; coming back to the same place
  /// later must.
  final Map<String, DateTime> _loggedLastSeen = {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadScanConfig());
    final memory = widget.torchMemory;
    if (memory == null) {
      _controller = MobileScannerController();
    } else {
      unawaited(_startWithRememberedTorch(memory));
    }
  }

  Future<void> _loadScanConfig() async {
    final QrScanConfig cfg;
    try {
      cfg = await QrScanConfig.load();
    } catch (e, st) {
      // Scanning must work in the field regardless: the default reading of
      // a code is kept.
      log.warning('reading the QR scan settings failed', e, st);
      return;
    }
    if (mounted) setState(() => _scanConfig = cfg);
  }

  Future<void> _startWithRememberedTorch(ScannerTorchMemory memory) async {
    var on = false;
    try {
      on = await memory.load();
    } catch (e, st) {
      _log.warning(
        'Torch state could not be read; starting with it off',
        e,
        st,
      );
    }
    if (!mounted) return;
    setState(() => _controller = MobileScannerController(torchEnabled: on));
  }

  @override
  void dispose() {
    _loggedTimer?.cancel();
    unawaited(_controller?.dispose());
    super.dispose();
  }

  bool get _reading => !_handled && !_busy && !_typing && _retry == null;

  void _onDetect(BarcodeCapture capture) {
    if (!_reading) return;
    // Once the page is leaving (back gesture, menu navigation) a late frame
    // must neither report a code nor pop, which would close the page beneath.
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final raw = capture.barcodes.firstOrNull?.rawValue ?? '';
    if (raw.isEmpty) return;
    final code = qrScanService.process(raw, config: _scanConfig).qcri;
    if (_seenSinceLogged(code)) return;
    unawaited(_submit(raw, code));
  }

  /// The wait runs from the last sighting rather than from the logging, so
  /// a label held in view never logs twice however long it stays there.
  /// Typed codes do not come through here: typing one is deliberate.
  bool _seenSinceLogged(String code) {
    final lastSeen = _loggedLastSeen[code];
    if (lastSeen == null) return false;
    final now = widget.clock.now();
    if (now.difference(lastSeen) >= _relogAfter) {
      _loggedLastSeen.remove(code);
      return false;
    }
    _loggedLastSeen[code] = now;
    return true;
  }

  Future<void> _submit(String raw, String code) async {
    if (code.isEmpty) {
      setState(
        () => _retry = ScanRetry(
          '${LocServ.inst.t('invalid_qr_code_detail')}: '
          '\'${UntrustedText.forDisplay(raw)}\'',
        ),
      );
      return;
    }
    final check = widget.onCode;
    if (check == null) {
      _finish(code);
      return;
    }
    setState(() => _busy = true);
    ScanVerdict verdict;
    try {
      verdict = await check(context, code);
    } catch (e, st) {
      // The scanner must stay usable whatever went wrong with one code.
      _log.warning('Handling a scanned code failed', e, st);
      verdict = ScanRetry(LocServ.inst.t('error'));
    }
    if (!mounted || _handled) return;
    setState(() => _busy = false);
    switch (verdict) {
      case ScanDone():
        _finish(code);
      case final ScanRetry retry:
        setState(() => _retry = retry);
      case ScanLogged(:final message):
        _loggedLastSeen[code] = widget.clock.now();
        _loggedTimer?.cancel();
        _loggedTimer = Timer(_loggedBannerTime, () {
          if (mounted) setState(() => _loggedMessage = null);
        });
        setState(() => _loggedMessage = message);
    }
  }

  void _finish(String code) {
    _handled = true;
    unawaited(_controller?.stop());
    widget.onScan(code);
    if (!mounted) return;
    final route = ModalRoute.of(context);
    // A verdict can arrive after the handler opened something over the
    // scanner; a pop would close that instead.
    if (route == null || route.isCurrent) {
      Navigator.pop(context);
    } else if (route.isActive) {
      Navigator.removeRoute(context, route);
    }
  }

  void _onRetry() => setState(() => _retry = null);

  Future<void> _onRetryAction() async {
    final action = _retry?.action;
    if (action == null) return;
    await action.onPressed();
    if (mounted) setState(() => _retry = null);
  }

  Future<void> _typeCode() async {
    if (_handled || _busy || _typing) return;
    setState(() {
      _typing = true;
      _retry = null;
    });
    final typed = await showManualQrCodeDialog(context);
    if (!mounted) return;
    setState(() => _typing = false);
    if (typed == null) return;
    await _submit(
      typed,
      qrScanService.process(typed, config: _scanConfig).qcri,
    );
  }

  /// A second start can fail as the first did; the error view then stays.
  Future<void> _retryCamera() async {
    try {
      await _controller?.start();
    } on MobileScannerException catch (e, st) {
      _log.warning('the camera did not start again', e, st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop || _handled) return;
        _handled = true;
        unawaited(_controller?.stop());
      },
      child: Scaffold(
        key: appMenuScaffoldKey,
        endDrawer: buildAppMenuEndDrawer(),
        appBar: AppBar(
          title: Text(widget.title ?? LocServ.inst.t('scan_qr')),
          actions: [
            KeyedSubtree(
              key: tourKeys['torch'],
              child: _TorchButton(
                controller: controller,
                onPressed: controller == null
                    ? null
                    : () => unawaited(
                        toggleScannerTorch(controller, widget.torchMemory),
                      ),
              ),
            ),
            KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
          ],
        ),
        body: KeyedSubtree(
          key: tourKeys['camera'],
          child: controller == null
              ? const ColoredBox(color: Colors.black, child: SizedBox.expand())
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: controller,
                      onDetect: _onDetect,
                      errorBuilder: (context, error) => ScannerCameraFailure(
                        error: error,
                        onRetry: () => unawaited(_retryCamera()),
                        onTypeCode: widget.onCode == null
                            ? null
                            : () => unawaited(_typeCode()),
                      ),
                    ),
                    _buildOverlay(controller),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _buildOverlay(MobileScannerController controller) {
    final retry = _retry;
    final logged = _loggedMessage;
    final hint = widget.hint;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            if (hint != null) _ScanHint(text: hint),
            if (logged != null) ...[
              const SizedBox(height: 8),
              ScanLoggedBanner(message: logged),
            ],
            const Spacer(),
            if (_busy && retry == null)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: CircularProgressIndicator(),
              ),
            if (retry != null) ...[
              ScanRetryPanel(
                retry: retry,
                onRetry: _onRetry,
                onAction: () => unawaited(_onRetryAction()),
              ),
              const SizedBox(height: 12),
            ],
            if (widget.onCode != null)
              // The failure screen carries its own Type code in the middle.
              ValueListenableBuilder<MobileScannerState>(
                valueListenable: controller,
                builder: (context, state, _) => state.error != null
                    ? const SizedBox.shrink()
                    : FilledButton.tonalIcon(
                        key: const ValueKey('scanner_type_code'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(200, 56),
                        ),
                        onPressed: () => unawaited(_typeCode()),
                        icon: const Icon(Icons.keyboard),
                        label: Text(LocServ.inst.t('scanner_type_code')),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ScanHint extends StatelessWidget {
  const _ScanHint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
      ),
    );
  }
}

/// Shows whether the torch is on, since underground the caver may not see
/// the difference on the screen itself.
class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.controller, required this.onPressed});

  final MobileScannerController? controller;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final controller = this.controller;
    if (controller == null) {
      return const IconButton(onPressed: null, icon: Icon(Icons.flash_off));
    }
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: controller,
      builder: (context, state, _) {
        final on = state.torchState == TorchState.on;
        return IconButton(
          tooltip: LocServ.inst.t(
            on ? 'scanner_torch_off' : 'scanner_torch_on',
          ),
          icon: Icon(on ? Icons.flash_on : Icons.flash_off),
          onPressed: onPressed,
        );
      },
    );
  }
}
