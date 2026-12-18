import 'package:speleoloc/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:speleoloc/screens/cave_map/cave_map_pending_pin.dart';

/// Dragging the pin follows the finger even when several moves arrive before
/// the map rebuilds with the point the pin reported.
void main() {
  testWidgets('moves that arrive before a rebuild are all applied', (
    tester,
  ) async {
    const start = LatLng(45.5, 22.5);
    final reported = <LatLng>[];
    late MapCamera camera;

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 400,
          child: FlutterMap(
            options: const MapOptions(
              initialCenter: start,
              initialZoom: 15,
              // Held still, so the drag reaches the pin alone.
              interactionOptions: InteractionOptions(
                flags: InteractiveFlag.none,
              ),
            ),
            children: [
              Builder(
                builder: (context) {
                  camera = MapCamera.of(context);
                  return const SizedBox.shrink();
                },
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: start,
                    width: 40,
                    height: 40,
                    // The parent only records: it never rebuilds the pin
                    // with the reported point, as a busy frame would not.
                    child: CaveMapPendingPin(
                      point: start,
                      onDragged: reported.add,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    await tester.pump();
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(CaveMapPendingPin)),
    );
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(20, 0));
    }
    await gesture.up();

    expect(reported, hasLength(greaterThanOrEqualTo(2)));
    final second = camera.latLngToScreenOffset(reported[reported.length - 2]);
    final last = camera.latLngToScreenOffset(reported.last);
    expect(last.dx - second.dx, closeTo(20, 0.5));
  });
}
