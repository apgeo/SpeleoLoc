import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_zoom_math.dart';

void main() {
  group('clampZoom', () {
    test('clamps below min', () {
      expect(clampZoom(0.0), kMinZoom);
    });
    test('clamps above max', () {
      expect(clampZoom(100.0), kMaxZoom);
    });
    test('passes through valid', () {
      expect(clampZoom(1.5), 1.5);
    });
  });

  group('clampZoomStep', () {
    test('clamps a step inside the range as clampZoom does', () {
      expect(clampZoomStep(4, 6), kMaxZoom);
      expect(clampZoomStep(0.02, 0.001), kMinZoom);
      expect(clampZoomStep(1, 1.2), 1.2);
    });
    test('never shrinks a picture already zoomed beyond the maximum', () {
      expect(clampZoomStep(8, 9.6), 8);
      expect(clampZoomStep(8, 8), 8);
      expect(clampZoomStep(8, 8 / 1.2), closeTo(8 / 1.2, 1e-12));
    });
    test('never enlarges a picture already zoomed below the minimum', () {
      expect(clampZoomStep(0.005, 0.004), 0.005);
      expect(clampZoomStep(0.005, 0.006), 0.006);
    });
  });

  group('containedScale', () {
    test('fits the side that runs out first', () {
      expect(containedScale(const Size(800, 400), const Size(400, 600)), 0.5);
      expect(containedScale(const Size(50, 50), const Size(400, 600)), 8);
    });
  });

  group('clampPointZoom', () {
    test('keeps a level between the contained scale and the maximum', () {
      expect(clampPointZoom(2.5, 0.5), 2.5);
      expect(clampPointZoom(0.8, 0.5), 0.8);
    });
    test('never shrinks a picture below its contained scale', () {
      expect(clampPointZoom(1.2, 1.5), 1.5);
      expect(clampPointZoom(2.5, 8), 8);
      expect(clampPointZoom(0.8, 8), 8);
    });
    test('caps at the maximum, or at a contained scale above it', () {
      expect(clampPointZoom(9, 0.5), kMaxZoom);
      expect(clampPointZoom(12, 8), 8);
    });
    test('falls back to the plain range when the picture is not laid out', () {
      expect(clampPointZoom(2.5, null), 2.5);
      expect(clampPointZoom(9, null), kMaxZoom);
    });
  });

  group('offsetForPoint', () {
    const viewport = Size(800, 600);

    test('centers a point at scale=1', () {
      expect(offsetForPoint(400, 300, 1.0, viewport), Offset.zero);
    });

    test('offsets for non-center point at scale=1', () {
      expect(offsetForPoint(0, 0, 1.0, viewport), const Offset(400, 300));
    });

    test('applies scale', () {
      expect(
        offsetForPoint(200, 100, 2.0, viewport),
        const Offset(800 / 2 - 200 * 2, 600 / 2 - 100 * 2),
      );
    });
  });

  group('fitPointsTransform', () {
    const viewport = Size(800, 600);

    test('empty list returns null', () {
      expect(fitPointsTransform(const [], viewport), isNull);
    });

    test('single point: chooses max scale, centers point', () {
      final t = fitPointsTransform([const Offset(100, 100)], viewport)!;
      expect(t.scale, kMaxZoom);
      // Centered: offset = viewport/2 - point * scale
      expect(
        t.offset,
        const Offset(400 - 100 * kMaxZoom, 300 - 100 * kMaxZoom),
      );
    });

    test('spread points: scale fits bounding box with padding', () {
      final t = fitPointsTransform(
        [const Offset(0, 0), const Offset(1000, 500)],
        viewport,
        padding: 40.0,
      )!;
      // imageW=1000, imageH=500; scaleX=(800-80)/1000=0.72, scaleY=(600-80)/500=1.04
      // -> scale=min=0.72
      expect(t.scale, closeTo(0.72, 1e-6));
    });

    test('clamps scale to kMaxZoom when points are tiny', () {
      final t = fitPointsTransform([
        const Offset(0, 0),
        const Offset(0.001, 0.001),
      ], viewport)!;
      expect(t.scale, kMaxZoom);
    });

    test('keeps a picture contained beyond the maximum at its scale', () {
      final t = fitPointsTransform(
        [const Offset(10, 10), const Offset(12, 12)],
        viewport,
        contained: 8,
      )!;
      expect(t.scale, 8);
      expect(t.offset, offsetForPoint(11, 11, 8, viewport));
    });

    test('still fits points with padding below a contained scale', () {
      final t = fitPointsTransform(
        [const Offset(0, 0), const Offset(1000, 500)],
        viewport,
        contained: 0.8,
      )!;
      expect(t.scale, closeTo(0.72, 1e-6));
    });
  });
}
