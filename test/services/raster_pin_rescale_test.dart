import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/raster_pin_rescale.dart';

/// When a replaced map picture lets its points follow it, and by how much.
void main() {
  test('a picture of the same shape scales each side on its own', () {
    expect(
      RasterPinRescale.factors(
        (width: 2000, height: 1000),
        (width: 4000, height: 2000),
      ),
      (x: 2.0, y: 2.0),
    );
    expect(
      RasterPinRescale.factors(
        (width: 1000, height: 500),
        (width: 2003, height: 1000),
      ),
      (x: 2.003, y: 2.0),
    );
  });

  test('a picture of another shape cannot carry the points', () {
    expect(
      RasterPinRescale.factors(
        (width: 2000, height: 1000),
        (width: 2000, height: 2000),
      ),
      isNull,
    );
    // Turned on its side.
    expect(
      RasterPinRescale.factors(
        (width: 2000, height: 1000),
        (width: 1000, height: 2000),
      ),
      isNull,
    );
    // Just past the tolerance.
    expect(
      RasterPinRescale.factors(
        (width: 1000, height: 1000),
        (width: 1011, height: 1000),
      ),
      isNull,
    );
  });

  test('a size unknown or empty cannot carry the points', () {
    expect(RasterPinRescale.factors(null, (width: 10, height: 10)), isNull);
    expect(RasterPinRescale.factors((width: 10, height: 10), null), isNull);
    expect(
      RasterPinRescale.factors((width: 0, height: 10), (width: 10, height: 10)),
      isNull,
    );
  });
}
