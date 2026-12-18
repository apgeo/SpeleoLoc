import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/cave_place/cave_place_form_controller.dart';
import 'package:speleoloc/screens/cave_place/cave_place_form_utils.dart';
import 'package:speleoloc/screens/cave_place/coordinate_entry_dialog.dart';
import 'package:speleoloc/utils/coordinate_formats.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/app_colors.dart';

/// Lat / long / altitude row plus the "record GPS", "pick on map" and
/// "type coordinates" icon buttons.
///
/// Visible only when [visible] is true. Reads + writes the form's
/// `lat`, `long`, `alt` text controllers directly; the parent owns
/// the GPS-recorder flow via [onOpenGpsRecorder] and the map-picker
/// flow via [onOpenMapPicker]. Typed entry (decimal / DMS / UTM) is
/// handled here since it only fills the form fields.
class CavePlaceCoordinatesSection extends StatelessWidget {
  const CavePlaceCoordinatesSection({
    super.key,
    required this.visible,
    required this.form,
    required this.onOpenGpsRecorder,
    required this.onOpenMapPicker,
    this.coordinateFormat = CoordinateDisplayFormat.decimal,
  });

  final bool visible;
  final CavePlaceFormController form;
  final VoidCallback onOpenGpsRecorder;
  final VoidCallback onOpenMapPicker;

  /// The app-wide display preference; a non-decimal choice adds a live
  /// formatted line under the decimal fields.
  final CoordinateDisplayFormat coordinateFormat;

  Future<void> _enterCoordinates(BuildContext context) async {
    final point = await showCoordinateEntryDialog(context);
    // The page (and the form's controllers) may have been torn down while
    // the dialog was up — writing to disposed controllers throws.
    if (point == null || !context.mounted) return;
    form.lat.text = point.latitude.toStringAsFixed(7);
    form.long.text = point.longitude.toStringAsFixed(7);
  }

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    return Column(
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: form.lat,
                decoration: InputDecoration(
                  labelText: LocServ.inst.t('latitude'),
                  filled: form.latModified,
                  fillColor: form.latModified
                      ? Colors.green.withValues(alpha: 0.06)
                      : null,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: const TextStyle(fontSize: 14),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                controller: form.long,
                decoration: InputDecoration(
                  labelText: LocServ.inst.t('longitude'),
                  filled: form.longModified,
                  fillColor: form.longModified
                      ? Colors.green.withValues(alpha: 0.06)
                      : null,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: const TextStyle(fontSize: 14),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextFormField(
                controller: form.alt,
                decoration: InputDecoration(
                  labelText: LocServ.inst.t('altitude'),
                  suffixText: 'm',
                  filled: form.altModified,
                  fillColor: form.altModified
                      ? Colors.green.withValues(alpha: 0.06)
                      : null,
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                style: const TextStyle(fontSize: 14),
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              tooltip: LocServ.inst.t('record_gps_point'),
              onPressed: onOpenGpsRecorder,
              icon: const Icon(Icons.gps_fixed),
            ),
            IconButton(
              tooltip: LocServ.inst.t('map_pick_coordinates'),
              onPressed: onOpenMapPicker,
              icon: const Icon(Icons.travel_explore),
            ),
            IconButton(
              tooltip: LocServ.inst.t('coord_enter_title'),
              onPressed: () => _enterCoordinates(context),
              icon: const Icon(Icons.keyboard_alt_outlined),
            ),
          ],
        ),
        if (coordinateFormat != CoordinateDisplayFormat.decimal)
          ListenableBuilder(
            listenable: Listenable.merge([form.lat, form.long]),
            builder: (context, _) {
              final lat = parseCoordinateValue(form.lat.text);
              final lng = parseCoordinateValue(form.long.text);
              if (lat == null || lng == null) return const SizedBox.shrink();
              return Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    formatCoordinates(lat, lng, coordinateFormat),
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.of(context).secondaryText,
                    ),
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}
