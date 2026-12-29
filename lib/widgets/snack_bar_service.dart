import 'dart:async';
import 'dart:math' as math;
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/toast_clearance.dart';

// ---------------------------------------------------------------------------
// Public types
// ---------------------------------------------------------------------------

/// Severity level of a toast notification.
enum ToastType { info, success, warning, error }

/// A button on a toast, for the one thing worth doing about its message.
class ToastAction {
  const ToastAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;
}

// ---------------------------------------------------------------------------
// Public API — all methods are context-free.
// ---------------------------------------------------------------------------

/// Centralised toast notification service.
///
/// Multiple toasts stack at the bottom of the screen and auto-dismiss
/// independently, so rapid messages are always visible without queuing.
///
/// Requires [AppToastHost] to be present in [MaterialApp.builder].  Call
/// [showError], [showSuccess], [showWarning], or [showInfo] from anywhere in
/// the app — no [BuildContext] required.
class SnackBarService {
  const SnackBarService._();

  static const _errorDuration = Duration(seconds: 5);
  static const _warningDuration = Duration(seconds: 4);
  static const _successDuration = Duration(seconds: 3);
  static const _infoDuration = Duration(seconds: 2);

  /// Show a red error toast. Accepts a message already worded for the screen,
  /// or a [SilexgisException], which carries the server's own sentence.
  ///
  /// Every other object is an unexpected failure and gets a fixed localised
  /// sentence. That includes the other [AppException]s: [DbException],
  /// [IoException] and the service-level [ValidationException]s are worded in
  /// English for the log and can name ids and paths, so showing them would
  /// put untranslated text and raw identifiers on the screen. The real text is
  /// logged here instead.
  static void showError(Object error, {Duration? duration}) {
    final msg = switch (error) {
      SilexgisException() => error.message,
      String() => error,
      _ => _hide(error),
    };
    _ToastManager.instance.show(
      msg,
      ToastType.error,
      duration: duration ?? _errorDuration,
    );
  }

  static String _hide(Object error) {
    AppLogger.of('SnackBarService').warning('error not shown as is', error);
    return LocServ.inst.t('error_unexpected');
  }

  /// Show a green success / confirmation toast. [action], when given, adds a
  /// button that runs it and closes the toast.
  static void showSuccess(
    String message, {
    Duration? duration,
    ToastAction? action,
  }) => _ToastManager.instance.show(
    message,
    ToastType.success,
    duration: duration ?? _successDuration,
    action: action,
  );

  /// Show an amber warning toast (validation failures, non-critical issues).
  /// [action], when given, adds a button that runs it and closes the toast.
  static void showWarning(
    String message, {
    Duration? duration,
    ToastAction? action,
  }) => _ToastManager.instance.show(
    message,
    ToastType.warning,
    duration: duration ?? _warningDuration,
    action: action,
  );

  /// Show a blue informational toast.
  static void showInfo(String message, {Duration? duration}) => _ToastManager
      .instance
      .show(message, ToastType.info, duration: duration ?? _infoDuration);
}

// ---------------------------------------------------------------------------
// Internal implementation
// ---------------------------------------------------------------------------

class _ToastData {
  final int id;
  final String message;
  final ToastType type;
  final Duration duration;
  final ToastAction? action;

  const _ToastData({
    required this.id,
    required this.message,
    required this.type,
    required this.duration,
    this.action,
  });
}

class _ToastManager {
  _ToastManager._();
  static final instance = _ToastManager._();

  final hostKey = GlobalKey<_ToastHostState>();

  void show(
    String message,
    ToastType type, {
    required Duration duration,
    ToastAction? action,
  }) {
    final data = _ToastData(
      id: DateTime.now().microsecondsSinceEpoch,
      message: message,
      type: type,
      duration: duration,
      action: action,
    );
    hostKey.currentState?.addToast(data);
  }
}

// ---------------------------------------------------------------------------
// Root-level toast host — place in MaterialApp.builder above the Navigator.
// ---------------------------------------------------------------------------

/// Hosts all overlay toast notifications above the entire widget tree.
///
/// Place this inside [MaterialApp.builder] so toasts remain visible above
/// pushed routes, dialogs, and bottom sheets:
///
/// ```dart
/// MaterialApp(
///   builder: (context, child) => Stack(
///     children: [SizedBox.expand(child: child!), const AppToastHost()],
///   ),
/// )
/// ```
class AppToastHost extends StatelessWidget {
  const AppToastHost({super.key});

  @override
  Widget build(BuildContext context) {
    return _ToastHost(hostKey: _ToastManager.instance.hostKey);
  }
}

// ---------------------------------------------------------------------------
// Toast host widget — manages the toast stack and animations.
// ---------------------------------------------------------------------------

class _ToastHost extends StatefulWidget {
  final GlobalKey<_ToastHostState> hostKey;
  const _ToastHost({required this.hostKey}) : super(key: hostKey);

  @override
  State<_ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<_ToastHost> with TickerProviderStateMixin {
  final _toasts = <_LiveToast>[];

  /// How long a toast with a button stays at least when a screen reader or
  /// a switch is in use: the button has to be found before it can be pressed.
  static const _accessibleActionDuration = Duration(minutes: 1);

  void addToast(_ToastData data) {
    if (!mounted) return;
    final accessible =
        data.action != null && MediaQuery.accessibleNavigationOf(context);
    final duration = accessible && data.duration < _accessibleActionDuration
        ? _accessibleActionDuration
        : data.duration;
    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    final toast = _LiveToast(data: data, controller: ctrl);
    setState(() => _toasts.insert(0, toast)); // newest at top
    ctrl.forward();
    Future.delayed(duration, () => _dismiss(toast));
  }

  // A tap, the close icon, the action button and the timer can all ask for
  // the same toast while it slides out; only the first one closes it.
  Future<void> _dismiss(_LiveToast toast) async {
    if (!mounted || toast.dismissing || !_toasts.contains(toast)) return;
    toast.dismissing = true;
    await toast.controller.reverse();
    if (!mounted || !_toasts.contains(toast)) return;
    setState(() => _toasts.remove(toast));
    toast.controller.dispose();
  }

  // Once per toast: a second press while it slides out would run the action
  // again.
  void _act(_LiveToast toast, ToastAction action) {
    if (toast.dismissing) return;
    unawaited(_dismiss(toast));
    action.onPressed();
  }

  // A toast still on screen when the host goes away — the app starting
  // again after an import, say — owns a running animation that nothing else
  // would ever dispose.
  @override
  void dispose() {
    for (final toast in _toasts) {
      toast.controller.dispose();
    }
    _toasts.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final systemBar = MediaQuery.of(context).viewPadding.bottom;
    return ValueListenableBuilder<double>(
      valueListenable: toastClearance,
      builder: (context, clearance, toasts) => Positioned(
        bottom: math.max(systemBar, clearance) + 8.0,
        left: 16,
        right: 16,
        child: toasts!,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: _toasts.reversed.map(_buildToast).toList(),
      ),
    );
  }

  Widget _buildToast(_LiveToast t) {
    return SlideTransition(
      key: ValueKey(t.data.id),
      position: Tween<Offset>(begin: const Offset(0, 0.6), end: Offset.zero)
          .animate(
            CurvedAnimation(parent: t.controller, curve: Curves.easeOutCubic),
          ),
      child: FadeTransition(
        opacity: CurvedAnimation(parent: t.controller, curve: Curves.easeIn),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _ToastCard(
            data: t.data,
            onDismiss: () => _dismiss(t),
            onAction: (action) => _act(t, action),
          ),
        ),
      ),
    );
  }
}

class _LiveToast {
  final _ToastData data;
  final AnimationController controller;
  bool dismissing = false;
  _LiveToast({required this.data, required this.controller});
}

// ---------------------------------------------------------------------------
// Individual toast card
// ---------------------------------------------------------------------------

class _ToastCard extends StatelessWidget {
  final _ToastData data;
  final VoidCallback onDismiss;
  final ValueChanged<ToastAction> onAction;

  const _ToastCard({
    required this.data,
    required this.onDismiss,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    // Fixed in both themes: each fill carries its own white foreground, and
    // a saturated card stands out from a light page and a dark one alike.
    final (color, icon) = switch (data.type) {
      ToastType.info => (const Color(0xFF1565C0), Icons.info_outline),
      ToastType.success => (
        const Color(0xFF2E7D32),
        Icons.check_circle_outline,
      ),
      ToastType.warning => (
        const Color(0xFFE65100),
        Icons.warning_amber_rounded,
      ),
      ToastType.error => (const Color(0xFFC62828), Icons.error_outline),
    };

    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      color: color,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onDismiss,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    data.message,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      height: 1.35,
                    ),
                  ),
                ),
              ),
              if (data.action case final action?)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size(48, 36),
                  ),
                  onPressed: () => onAction(action),
                  child: Text(
                    action.label,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onDismiss,
                child: Icon(
                  Icons.close,
                  color: Colors.white70,
                  size: 16,
                  semanticLabel: LocServ.inst.t('close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
