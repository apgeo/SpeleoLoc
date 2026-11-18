import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/localization.dart';

/// One line naming what the open trip is doing: recording or paused, for
/// how long, how many points, whether detection is on — with Log points and
/// Pause/Resume at the end.
///
/// Read underground with a headlamp and gloves: the text is 14 sp or more,
/// the state is an icon and a word (never colour alone), and the buttons
/// are full 48 dp targets. When the line runs short of room the details
/// give way; the buttons never do.
///
/// Log points shows while paused too, as on the trip page: the scanner
/// then says the trip is paused and offers Resume.
///
/// It sits above the app's navigator, outside any [Overlay], so nothing in
/// it may need one: no tooltips; buttons are labelled through [Semantics].
class TripStatusStrip extends StatefulWidget {
  const TripStatusStrip({
    super.key,
    required this.paused,
    required this.detectionOn,
    required this.onOpen,
    required this.onTogglePause,
    required this.onLogPoints,
    this.startedAt,
    this.pointCount,
    this.clock = const SystemClock(),
  });

  final bool paused;
  final bool detectionOn;

  /// Unknown until the trip row has loaded; the parts that need it are
  /// left out until then.
  final DateTime? startedAt;
  final int? pointCount;

  final VoidCallback onOpen;
  final VoidCallback onTogglePause;
  final VoidCallback onLogPoints;
  final Clock clock;

  /// Shared with the detection-only strip so both read the same.
  static const double fontSize = 15;

  static const Color recordingBackground = Color(0xFF2E7D32);
  static const Color recordingForeground = Colors.white;
  static const Color pausedBackground = Color(0xFFFFB300);
  static const Color pausedForeground = Colors.black;

  @override
  State<TripStatusStrip> createState() => _TripStatusStripState();
}

class _TripStatusStripState extends State<TripStatusStrip> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // The duration is shown in whole minutes; a coarse tick keeps it right
    // without rebuilding every second.
    _ticker = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  String? _duration() {
    final start = widget.startedAt;
    if (start == null) return null;
    var d = widget.clock.now().difference(start);
    if (d.isNegative) d = Duration.zero;
    final m = d.inMinutes.remainder(60).toString();
    if (d.inHours == 0) {
      return LocServ.inst.t('trip_status_duration_minutes', {'m': m});
    }
    return LocServ.inst.t('trip_status_duration_hours', {
      'h': d.inHours.toString(),
      'm': m,
    });
  }

  String? _points() {
    final count = widget.pointCount;
    if (count == null) return null;
    if (count == 1) return LocServ.inst.t('trip_status_points_one');
    return LocServ.inst.t('trip_status_points', {'count': count.toString()});
  }

  @override
  Widget build(BuildContext context) {
    final paused = widget.paused;
    final background = paused
        ? TripStatusStrip.pausedBackground
        : TripStatusStrip.recordingBackground;
    final foreground = paused
        ? TripStatusStrip.pausedForeground
        : TripStatusStrip.recordingForeground;
    final state = LocServ.inst.t(
      paused ? 'trip_status_paused' : 'trip_status_recording',
    );
    final details = [
      if (!paused) _duration(),
      _points(),
    ].whereType<String>().map((s) => ' · $s').join();
    final textStyle = TextStyle(
      fontSize: TripStatusStrip.fontSize,
      color: foreground,
    );
    final toggleLabel = LocServ.inst.t(paused ? 'trip_resume' : 'trip_pause');

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // The strip lies under the status bar; its icons must stay readable
      // on the strip's colour rather than on the app bar's.
      value: paused ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      child: Material(
        color: background,
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    button: true,
                    label: LocServ.inst.t('trip_view'),
                    child: InkWell(
                      onTap: widget.onOpen,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            Icon(
                              paused
                                  ? Icons.pause_circle
                                  : Icons.fiber_manual_record,
                              color: foreground,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            // One text, so a long translation or a large
                            // font cuts the details first and the state
                            // word last.
                            Flexible(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: state,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    TextSpan(text: details),
                                  ],
                                ),
                                style: textStyle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                softWrap: false,
                              ),
                            ),
                            if (widget.detectionOn) ...[
                              const SizedBox(width: 8),
                              Semantics(
                                label: LocServ.inst.t('detection_status_on'),
                                child: Icon(
                                  Icons.bluetooth_searching,
                                  color: foreground,
                                  size: 20,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: LocServ.inst.t('log_points'),
                  excludeSemantics: true,
                  child: IconButton(
                    key: const ValueKey('trip_status_log_points'),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    color: foreground,
                    iconSize: 28,
                    icon: const Icon(Icons.qr_code_scanner),
                    onPressed: widget.onLogPoints,
                  ),
                ),
                Semantics(
                  button: true,
                  label: toggleLabel,
                  excludeSemantics: true,
                  child: IconButton(
                    key: const ValueKey('trip_status_toggle_pause'),
                    constraints: const BoxConstraints(
                      minWidth: 56,
                      minHeight: 48,
                    ),
                    color: foreground,
                    iconSize: 30,
                    icon: Icon(
                      paused
                          ? Icons.play_circle_fill
                          : Icons.pause_circle_filled,
                    ),
                    onPressed: widget.onTogglePause,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
