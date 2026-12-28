import 'package:flutter/foundation.dart';
import 'package:speleoloc/material.dart';

/// How far above the bottom of the screen toasts have to start, so that they
/// leave the bars wrapped in a [ToastClearance] uncovered.
final ValueListenable<double> toastClearance = _heights;

final _heights = _ClearanceHeights();

class _ClearanceHeights extends ChangeNotifier
    implements ValueListenable<double> {
  final _byBar = <Object, double>{};

  @override
  double get value => _byBar.values.fold(0, (a, b) => a > b ? a : b);

  void set(Object bar, double? height) {
    final before = value;
    if (height == null) {
      _byBar.remove(bar);
    } else {
      _byBar[bar] = height;
    }
    if (value != before) notifyListeners();
  }
}

/// Wraps a bar at the bottom of a screen whose buttons have to stay within
/// reach while a toast is up: toasts then stack above it. Counts only while
/// its page is the one on top.
class ToastClearance extends StatefulWidget {
  const ToastClearance({required this.child, super.key});

  final Widget child;

  @override
  State<ToastClearance> createState() => _ToastClearanceState();
}

class _ToastClearanceState extends State<ToastClearance> {
  bool _onTop = true;

  void _measureAfterLayout() =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _heights.set(this, _onTop ? _heightFromBottom() : null);
      });

  /// From the bottom of the screen to the top of the bar. The bar is placed
  /// within its page and the page within the screen, so that a page still
  /// sliding or growing into place measures as it will once it is there.
  double? _heightFromBottom() {
    final bar = context.findRenderObject();
    final page = ModalRoute.of(context)?.subtreeContext?.findRenderObject();
    final navigator = Navigator.maybeOf(context)?.context.findRenderObject();
    if (bar is! RenderBox || page is! RenderBox || navigator is! RenderBox) {
      return null;
    }
    final inPage =
        page.size.height - bar.localToGlobal(Offset.zero, ancestor: page).dy;
    final underPage =
        MediaQuery.sizeOf(context).height -
        navigator.localToGlobal(Offset(0, navigator.size.height)).dy;
    return inPage + underPage;
  }

  @override
  void dispose() {
    // The toast host cannot rebuild while this tree is being taken down.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _heights.set(this, null),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _onTop = ModalRoute.of(context)?.isCurrent ?? true;
    MediaQuery.sizeOf(context);
    _measureAfterLayout();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _measureAfterLayout();
        return true;
      },
      child: SizeChangedLayoutNotifier(child: widget.child),
    );
  }
}
