import 'package:flutter/material.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/widgets/field_status/detection_status_strip.dart';
import 'package:speleoloc/widgets/field_status/trip_status_strip.dart';

import '../support/layout_harness.dart';

/// The strips are one line on every screen; a long count, a narrow phone or
/// a large font must cut the details, never overflow.
void main() {
  useLayoutHarness();

  testLaysOutEverywhere(
    'a recording strip with detection on',
    () => Scaffold(
      body: TripStatusStrip(
        paused: false,
        detectionOn: true,
        startedAt: DateTime(2026, 11, 17, 9),
        pointCount: 1234,
        clock: FakeClock(DateTime(2026, 11, 17, 21, 59)),
        onOpen: () {},
        onTogglePause: () {},
      ),
    ),
  );

  testLaysOutEverywhere(
    'a paused strip',
    () => Scaffold(
      body: TripStatusStrip(
        paused: true,
        detectionOn: false,
        pointCount: 7,
        onOpen: () {},
        onTogglePause: () {},
      ),
    ),
  );

  testLaysOutEverywhere(
    'the detection strip',
    () => Scaffold(body: DetectionStatusStrip(onOpen: () {})),
  );
}
