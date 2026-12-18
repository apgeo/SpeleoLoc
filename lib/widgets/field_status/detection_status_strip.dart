import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/field_status/trip_status_strip.dart';

/// The slim line shown while beacon detection is on and no trip is open,
/// so a caver can tell detection is scanning without opening the drawer.
/// Tapping it opens the detection settings.
///
/// Like [TripStatusStrip] it sits outside any [Overlay].
class DetectionStatusStrip extends StatelessWidget {
  const DetectionStatusStrip({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onSecondaryContainer;
    final label = LocServ.inst.t('detection_status_on');
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          ThemeData.estimateBrightnessForColor(scheme.secondaryContainer) ==
              Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Material(
        color: scheme.secondaryContainer,
        child: SafeArea(
          bottom: false,
          child: Semantics(
            button: true,
            hint: LocServ.inst.t('detection_status_open_hint'),
            child: InkWell(
              onTap: onOpen,
              // The same 48 dp floor as [TripStatusStrip]; the row grows past
              // it with larger text instead of being cut.
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.bluetooth_searching,
                        color: foreground,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: TripStatusStrip.fontSize,
                            color: foreground,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(Icons.chevron_right, color: foreground),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
